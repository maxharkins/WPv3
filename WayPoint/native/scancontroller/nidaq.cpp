#include "daq.hpp"
#define NOMINMAX
#include <windows.h>
#include <NIDAQmx.h>
#include <chrono>
#include <cmath>
#include <stdexcept>
#include <vector>

namespace waypoint {
namespace {
// Resolve DAQmx dynamically so the simulator has no driver/runtime dependency.
class NI final : public DaqBackend {
    HMODULE library_{};
#define NI_FUNCTION(name) decltype(&name) name##_{};
    NI_FUNCTION(DAQmxCreateTask) NI_FUNCTION(DAQmxClearTask)
    NI_FUNCTION(DAQmxCreateAOVoltageChan) NI_FUNCTION(DAQmxCfgSampClkTiming)
    NI_FUNCTION(DAQmxCfgOutputBuffer) NI_FUNCTION(DAQmxSetWriteRegenMode)
    NI_FUNCTION(DAQmxGetSampClkRate) NI_FUNCTION(DAQmxTaskControl)
    NI_FUNCTION(DAQmxWriteAnalogF64) NI_FUNCTION(DAQmxStartTask) NI_FUNCTION(DAQmxStopTask)
    NI_FUNCTION(DAQmxCreateCICountEdgesChan) NI_FUNCTION(DAQmxSetCICountEdgesTerm)
    NI_FUNCTION(DAQmxReadCounterScalarU32) NI_FUNCTION(DAQmxIsTaskDone)
    NI_FUNCTION(DAQmxGetDevSerialNum) NI_FUNCTION(DAQmxGetDevProductType)
    NI_FUNCTION(DAQmxGetDevIsSimulated) NI_FUNCTION(DAQmxGetExtendedErrorInfo)
#undef NI_FUNCTION
    TaskHandle xy_{}, beam_{}, witness_{};
    DaqConfiguration config_;
    std::vector<double> xyData_, beamData_;
    std::uint32_t previous_{};
    std::uint64_t turns_{};
    bool started_{};
    bool identityVerified_{};
    std::chrono::steady_clock::time_point lastWitness_;

    void check(int32 code, const char* operation) {
        if (code >= 0) return;
        char description[2048]{};
        DAQmxGetExtendedErrorInfo_(description, sizeof(description));
        throw std::runtime_error(std::string(operation) + ": " + std::to_string(code) + " " + description);
    }
    void clear(TaskHandle& task) noexcept {
        if (task) { DAQmxClearTask_(task); task = nullptr; }
    }
    void identity(const std::string& device, const std::string& serial, const std::string& model) {
        if (device.empty() || serial.empty() || model.empty()) throw std::runtime_error("DAQ identity is incomplete");
        std::size_t end = 0;
        const auto expected = std::stoul(serial, &end, 16);
        if (end != serial.size()) throw std::runtime_error("Invalid DAQ serial");
        uInt32 observed{};
        bool32 simulated{};
        char product[256]{};
        check(DAQmxGetDevSerialNum_(device.c_str(), &observed), "Device serial");
        check(DAQmxGetDevProductType_(device.c_str(), product, sizeof(product)), "Device model");
        check(DAQmxGetDevIsSimulated_(device.c_str(), &simulated), "Device simulation flag");
        if (observed != expected || model != product || simulated) throw std::runtime_error("DAQ identity mismatch");
    }
    void minimum() {
        TaskHandle task{};
        check(DAQmxCreateTask_("WP_minimum", &task), "Create minimum task");
        try {
            const auto& m=config_.machine;
            check(DAQmxCreateAOVoltageChan_(task,m.beamChannel.c_str(),"",m.beamLow,m.beamHigh,DAQmx_Val_Volts,nullptr),"Minimum channel");
            int32 count{};
            check(DAQmxWriteAnalogF64_(task,1,true,1,DAQmx_Val_GroupByChannel,&m.beamMinimum,&count,nullptr),"Command minimum");
            if (count != 1) throw std::runtime_error("Minimum write was incomplete");
        } catch (...) { clear(task); throw; }
        clear(task);
    }
public:
    NI() {
        // System32 prevents a workspace DLL from impersonating the NI driver.
        library_ = LoadLibraryExW(L"nicaiu.dll",nullptr,LOAD_LIBRARY_SEARCH_SYSTEM32);
        if (!library_) throw std::runtime_error("Installed NI-DAQmx driver could not be loaded");
        try {
#define NI_LOAD(name) name##_ = reinterpret_cast<decltype(name##_)>(GetProcAddress(library_,#name)); if (!name##_) throw std::runtime_error("Missing DAQmx function " #name)
            NI_LOAD(DAQmxCreateTask); NI_LOAD(DAQmxClearTask); NI_LOAD(DAQmxCreateAOVoltageChan);
            NI_LOAD(DAQmxCfgSampClkTiming); NI_LOAD(DAQmxCfgOutputBuffer); NI_LOAD(DAQmxSetWriteRegenMode);
            NI_LOAD(DAQmxGetSampClkRate); NI_LOAD(DAQmxTaskControl); NI_LOAD(DAQmxWriteAnalogF64);
            NI_LOAD(DAQmxStartTask); NI_LOAD(DAQmxStopTask); NI_LOAD(DAQmxCreateCICountEdgesChan);
            NI_LOAD(DAQmxSetCICountEdgesTerm); NI_LOAD(DAQmxReadCounterScalarU32); NI_LOAD(DAQmxIsTaskDone);
            NI_LOAD(DAQmxGetDevSerialNum); NI_LOAD(DAQmxGetDevProductType); NI_LOAD(DAQmxGetDevIsSimulated);
            NI_LOAD(DAQmxGetExtendedErrorInfo);
#undef NI_LOAD
        } catch (...) { FreeLibrary(library_); library_=nullptr; throw; }
    }
    ~NI() override { clear(xy_); clear(beam_); clear(witness_); if (library_) FreeLibrary(library_); }
    void arm(const DaqConfiguration& c) override {
        if (!c.clockRouteVerified || !c.outputTimingVerified || !c.minimumVerified || !c.crashBehaviorVerified ||
            c.witnessCounter.empty() || c.witnessTerminal.empty())
            throw std::runtime_error("NI output requires commissioned clock route, timing, minimum, crash behavior and witness");
        if (xy_ || beam_ || witness_) throw std::runtime_error("NI tasks already reserved");
        config_=c;
        identityVerified_=false;
        const auto& m=c.machine;
        identity(m.galvoDevice,c.xySerial,c.xyModel);
        identity(m.beamDevice,c.beamSerial,c.beamModel);
        if (m.galvoDevice==m.beamDevice) throw std::runtime_error("This adapter requires separate XY and beam boards");
        identityVerified_=true;
        minimum();
        xyData_.resize(2*c.maximumWriteFrames); beamData_.resize(c.maximumWriteFrames);
        check(DAQmxCreateTask_("WP_XY",&xy_),"Create XY task");
        check(DAQmxCreateTask_("WP_beam",&beam_),"Create beam task");
        check(DAQmxCreateTask_("WP_clock_witness",&witness_),"Create witness task");
        check(DAQmxCreateAOVoltageChan_(xy_,m.xChannel.c_str(),"",m.galvo[0].minimum,m.galvo[0].maximum,DAQmx_Val_Volts,nullptr),"Create X channel");
        check(DAQmxCreateAOVoltageChan_(xy_,m.yChannel.c_str(),"",m.galvo[1].minimum,m.galvo[1].maximum,DAQmx_Val_Volts,nullptr),"Create Y channel");
        check(DAQmxCreateAOVoltageChan_(beam_,m.beamChannel.c_str(),"",m.beamLow,m.beamHigh,DAQmx_Val_Volts,nullptr),"Create beam channel");
        check(DAQmxCfgSampClkTiming_(beam_,"",c.rate,DAQmx_Val_Rising,DAQmx_Val_ContSamps,c.bufferFrames),"Beam clock");
        check(DAQmxCfgSampClkTiming_(xy_,m.clockSink.c_str(),c.rate,DAQmx_Val_Rising,DAQmx_Val_ContSamps,c.bufferFrames),"XY clock route");
        for (auto task : {xy_,beam_}) {
            check(DAQmxCfgOutputBuffer_(task,static_cast<uInt32>(c.bufferFrames)),"Output buffer");
            check(DAQmxSetWriteRegenMode_(task,DAQmx_Val_DoNotAllowRegen),"Disable regeneration");
        }
        check(DAQmxCreateCICountEdgesChan_(witness_,c.witnessCounter.c_str(),"",DAQmx_Val_Rising,0,DAQmx_Val_CountUp),"Clock witness");
        check(DAQmxSetCICountEdgesTerm_(witness_,"",c.witnessTerminal.c_str()),"Clock witness route");
        for (auto task : {witness_,xy_,beam_}) check(DAQmxTaskControl_(task,DAQmx_Val_Task_Commit),"Commit output configuration");
        float64 actual{};
        check(DAQmxGetSampClkRate_(beam_,&actual),"Resolved sample rate");
        if (std::abs(actual-c.rate)>1e-9*c.rate) throw std::runtime_error("NI coerced the requested sample rate");
        previous_=0; turns_=0; started_=false;
    }
    std::pair<std::size_t,std::size_t> write(const Frame* data, std::size_t count) override {
        if (count>config_.maximumWriteFrames) throw std::runtime_error("NI write exceeds reserved working buffer");
        for (std::size_t i=0;i<count;++i) { xyData_[2*i]=data[i].galvo.x; xyData_[2*i+1]=data[i].galvo.y; beamData_[i]=data[i].beam; }
        int32 xyCount{},beamCount{};
        check(DAQmxWriteAnalogF64_(xy_,static_cast<int32>(count),false,0,DAQmx_Val_GroupByScanNumber,xyData_.data(),&xyCount,nullptr),"Write XY");
        check(DAQmxWriteAnalogF64_(beam_,static_cast<int32>(count),false,0,DAQmx_Val_GroupByScanNumber,beamData_.data(),&beamCount,nullptr),"Write beam");
        return {static_cast<std::size_t>(xyCount),static_cast<std::size_t>(beamCount)};
    }
    void start() override {
        check(DAQmxStartTask_(witness_),"Start clock witness");
        check(DAQmxStartTask_(xy_),"Arm XY clock receiver");
        check(DAQmxStartTask_(beam_),"Start beam clock master");
        started_=true; lastWitness_=std::chrono::steady_clock::now();
    }
    void checkHealthy() override {
        if (!started_) return;
        for (auto task : {xy_,beam_}) {
            bool32 done{};
            check(DAQmxIsTaskDone_(task,&done),"Output task health");
            if (done) throw std::runtime_error("Continuous NI output stopped unexpectedly");
        }
    }
    std::uint64_t clockEdges() override {
        const auto now=std::chrono::steady_clock::now();
        if (std::chrono::duration<double>(now-lastWitness_).count()*config_.rate >= 4294967296.0)
            throw std::runtime_error("Clock witness wrap is ambiguous");
        uInt32 count{};
        check(DAQmxReadCounterScalarU32_(witness_,0,&count,nullptr),"Read actual clock witness");
        if (count<previous_) turns_+=1ULL<<32;
        previous_=count; lastWitness_=now;
        return turns_+count;
    }
    void stop() override {
        check(DAQmxStopTask_(beam_),"Stop shared output clock");
        check(DAQmxStopTask_(xy_),"Stop XY output");
        check(DAQmxStopTask_(witness_),"Stop clock witness");
        started_=false;
        clear(xy_); clear(beam_); clear(witness_);
    }
    void emergencyMinimum() noexcept override {
        // Best effort electrical minimum is not a verified optical stop.
        clear(beam_); clear(xy_); clear(witness_); started_=false;
        try { if (identityVerified_) minimum(); } catch (...) {}
    }
};
}
std::unique_ptr<DaqBackend> makeNidaqBackend() { return std::make_unique<NI>(); }
}
