#include "daq.hpp"
#include "simulation.hpp"
#include "sequencer.hpp"
#include <algorithm>
#include <atomic>
#include <chrono>
#include <iostream>
#include <stdexcept>
#include <thread>

using namespace waypoint;
namespace {
struct Backend final : DaqBackend {
    std::uint64_t accepted{}, clock{};
    std::atomic<bool>& allowed;
    explicit Backend(std::atomic<bool>& value):allowed(value) {}
    void arm(const DaqConfiguration&) override {}
    std::pair<std::size_t,std::size_t> write(const Frame* frames,std::size_t count) override {
        for (std::size_t i=0;i<count;++i)
            if (frames[i].exposure && !allowed.load()) throw std::runtime_error("Exposure before both stage and galvo confirmation");
        accepted+=count; return {count,count};
    }
    void start() override {}
    std::uint64_t clockEdges() override { clock=std::min(accepted,clock+8); return clock; }
    void checkHealthy() override {}
    void stop() override {}
    void emergencyMinimum() noexcept override {}
};
struct Stage final : Options::Stage {
    std::uint64_t began{};
    unsigned xyz{},z{};
    std::atomic<bool>* allowed=nullptr;
    bool fail=false, stopped=false;
    void move(bool xy,const std::array<double,3>&,std::uint64_t tick,std::uint64_t,std::uint64_t) override {
        if (allowed) *allowed=false;
        began=tick; if (xy) ++xyz; else ++z;
    }
    std::pair<bool,bool> confirmation(std::uint64_t tick) override {
        if (fail) throw std::runtime_error("Injected stage fault");
        if (allowed && tick>=began+50) *allowed=true;
        return {tick>=began+30,tick>=began+50};
    }
    void stop() override { stopped=true; }
};
void check(bool ok,const char* message) { if (!ok) throw std::runtime_error(message); }
}
int main(int argc,char** argv) {
    try {
        check(argc==2,"Fixture path required");
        Job job(argv[1],Machine::simulated());
        DaqConfiguration config; config.machine=job.machine(); config.rate=job.settings().rate;
        config.maximumWriteFrames=256; config.bufferFrames=1024; config.blankGuardFrames=job.settings().settle;
        std::atomic<bool> allowed{false};
        DaqWriter writer(config,[&]{return std::make_unique<Backend>(allowed);},2);
        Stage stage;
        stage.allowed=&allowed;
        ExecutionOptions execution;
        execution.rampFrames=12;
        const auto result=execute(job,stage,writer,execution);
        check(result.result==Result::Completed && result.completedLayers==2,"Integrated run did not finish");
        check(stage.xyz==1 && stage.z==1,"Same-tile transition issued XY move");
        auto small=config; small.maximumWriteFrames=4; small.bufferFrames=64;
        DaqWriter limited(small,[&]{return std::make_unique<Backend>(allowed);},16);
        Stage smallStage;
        const auto streamed=execute(job,smallStage,limited,execution);
        check(streamed.result==Result::Completed && streamed.completedLayers==2,"Multi-block run failed");
        DaqWriter pausedWriter(config,[&]{return std::make_unique<Backend>(allowed);},8);
        Stage pausedStage;
        ExecutionOptions pauseOptions;
        pauseOptions.control=[] { return Control::Pause; };
        const auto paused=execute(job,pausedStage,pausedWriter,pauseOptions);
        check(paused.result==Result::Paused && paused.resumeLayer==0 && paused.completedLayers==0,
              "Pause during positioning lost its resume layer");
        DaqWriter retryWriter(small,[&]{return std::make_unique<Backend>(allowed);},8);
        Stage retryStage;
        ExecutionOptions retry;
        retry.rampFrames=12;
        retry.beforeBlock=[](std::uint64_t layer,unsigned attempt,std::uint64_t offset) {
            if (layer==0 && attempt==1 && offset==4)
                std::this_thread::sleep_for(std::chrono::milliseconds(150));
        };
        const auto recovered=execute(job,retryStage,retryWriter,retry);
        check(recovered.result==Result::Completed && recovered.warnings==1 && recovered.retries==1,
              "Controlled shortage did not restart the interrupted layer");
        DaqWriter exhaustedWriter(small,[&]{return std::make_unique<Backend>(allowed);},8);
        Stage exhaustedStage;
        retry.beforeBlock=[](std::uint64_t layer,unsigned,std::uint64_t offset) {
            if (layer==0 && offset==4) std::this_thread::sleep_for(std::chrono::milliseconds(150));
        };
        const auto exhausted=execute(job,exhaustedStage,exhaustedWriter,retry);
        check(exhausted.result==Result::Paused && exhausted.resumeLayer==0 &&
              exhausted.warnings==4 && exhausted.retries==3,
              "Repeated shortages did not stop after three retries");
        // Cancel during the recovery blank must take precedence over retry.
        DaqWriter cancelledWriter(small,[&]{return std::make_unique<Backend>(allowed);},8);
        Stage cancelledStage;
        bool cancel=false;
        retry.trace=[&](const Event& event) { if (event.type==EventType::Shortage) cancel=true; };
        retry.control=[&] { return cancel ? Control::Cancel : Control::Continue; };
        const auto cancelled=execute(job,cancelledStage,cancelledWriter,retry);
        check(cancelled.result==Result::Cancelled && cancelled.resumeLayer==0 && cancelled.retries==0,
              "Cancel during shortage recovery did not take precedence");
        DaqWriter interruptedWriter(small,[&]{return std::make_unique<Backend>(allowed);},8);
        Stage interruptedStage;
        bool released=false;
        ExecutionOptions interrupt;
        interrupt.trace=[&](const Event& event) { if (event.type==EventType::Released) released=true; };
        interrupt.control=[&] { return released ? Control::Pause : Control::Continue; };
        const auto interrupted=execute(job,interruptedStage,interruptedWriter,interrupt);
        check(interrupted.result==Result::Paused,"Pause after release failed");
        DaqWriter resumedWriter(small,[&]{return std::make_unique<Backend>(allowed);},8);
        Stage resumedStage;
        ExecutionOptions resume;
        resume.firstLayer=interrupted.resumeLayer; resume.firstAttempt=2;
        const auto resumed=execute(job,resumedStage,resumedWriter,resume);
        check(resumed.result==Result::Completed && resumedStage.xyz>=1,"Resume did not restore XYZ and complete");
        DaqWriter failedWriter(config,[&]{return std::make_unique<Backend>(allowed);},8);
        Stage failedStage; failedStage.fail=true;
        bool failed=false;
        try { execute(job,failedStage,failedWriter,execution); } catch (const std::exception&) { failed=true; }
        check(failed && failedStage.stopped,"Sequencer fault failed to stop stage");
        std::cout << "Integrated stage confirmation, blank galvo transition and output writer passed\n";
    } catch (const std::exception& error) { std::cerr << error.what() << '\n'; return 1; }
}
