#include "sequencer.hpp"
#include <atomic>
#include <chrono>
#include <mutex>
#include <stdexcept>
#include <thread>

namespace waypoint {
namespace {
class Producer {
    std::atomic<bool> stopped_{false};
    std::atomic<unsigned> published_{0};
    std::mutex mutex_;
    std::exception_ptr error_;
    std::thread thread_;
public:
    Producer(Job& job, const Layer& layer, AttemptID id, DaqWriter& writer,
             std::function<void(std::uint64_t,unsigned,std::uint64_t)> hook)
        : thread_([&,layer,id,hook] {
            try {
                std::vector<Point> delay;
                Waveform waveform(job,layer,delay,true);
                std::uint64_t offset=0;
                while (!waveform.finished() && !stopped_) {
                    if (hook) hook(id.layer,static_cast<unsigned>(id.attempt),offset);
                    if (stopped_) break;
                    auto block=std::make_shared<DaqBlock>();
                    block->attempt=id; block->firstSample=offset;
                    block->frames.reserve(writer.maximumBlockFrames());
                    Frame frame;
                    while (block->frames.size()<writer.maximumBlockFrames() && waveform.next(frame))
                        block->frames.push_back(frame);
                    block->last=waveform.finished();
                    while (!stopped_ && !writer.enqueue(block))
                        std::this_thread::sleep_for(std::chrono::milliseconds(1));
                    if (stopped_) break;
                    offset+=block->frames.size(); ++published_;
                }
            } catch (...) { std::lock_guard<std::mutex> lock(mutex_); error_=std::current_exception(); }
        }) {}
    ~Producer() { stop(); }
    void stop() { stopped_=true; if (thread_.joinable()) thread_.join(); }
    unsigned ready() { std::lock_guard<std::mutex> lock(mutex_); if (error_) std::rethrow_exception(error_); return published_; }
};
}
Summary execute(Job& job, Options::Stage& stage, DaqWriter& writer, const ExecutionOptions& options) {
    using Clock=std::chrono::steady_clock;
    if (!options.run || !options.firstAttempt || options.firstLayer>=job.layers() || !options.rampFrames)
        throw std::invalid_argument("Invalid execution identity or layer");
    const auto began=Clock::now();
    auto tick=[&] { return static_cast<std::uint64_t>(std::chrono::duration_cast<std::chrono::milliseconds>(Clock::now()-began).count()); };
    Summary summary; summary.completedLayers=options.firstLayer;
    auto trace=[&](EventType type,std::uint64_t layer,unsigned attempt,const char* detail=nullptr) {
        if (options.trace) options.trace(Event{type,tick(),0,layer,attempt,SampleType::Hold,{},detail});
    };
    auto control=[&] { return options.control ? options.control() : Control::Continue; };
    auto notice=[&](DaqNotice& event) {
        if (!writer.notice(event)) return false;
        if (event.type==DaqNotice::Fault) throw std::runtime_error("DAQ fault: "+event.detail);
        return true;
    };
    auto await=[&](DaqNotice::Type type) {
        const auto deadline=Clock::now()+std::chrono::seconds(30);
        for (;;) {
            DaqNotice event;
            while (notice(event)) if (event.type==type) return;
            if (Clock::now()>deadline) throw std::runtime_error("DAQ event timeout");
            std::this_thread::sleep_for(std::chrono::milliseconds(1));
        }
    };
    // On failure revoke output before relinquishing stage authority. The writer
    // destructor handles uncertain output through its backend's emergency path.
    struct FailureStop {
        Options::Stage& stage;
        DaqWriter& writer;
        int exceptions=std::uncaught_exceptions();
        ~FailureStop() {
            if (std::uncaught_exceptions()>exceptions) {
                try { writer.stop(); } catch (...) {}
                try { stage.stop(); } catch (...) {}
            }
        }
    } failureStop{stage,writer};
    await(DaqNotice::Armed);
    bool forceXYZ=true, disconnected=false;
    unsigned attempt=options.firstAttempt;
    unsigned layerRetries=0;
    for (std::uint64_t ordinal=options.firstLayer;ordinal<job.layers();) {
        const Layer layer=job.layer(ordinal);
        const AttemptID id{options.run,ordinal,attempt};
        Producer producer(job,layer,id,writer,options.beforeBlock);
        const bool xy=forceXYZ || ordinal==0 || job.layer(ordinal-1).tile!=layer.tile;
        stage.setAttempt(ordinal,attempt);
        std::array<double,3> target{};
        for (std::size_t axis=xy?0:2;axis<3;++axis) target[axis]=job.machine().stage[axis].convert(layer.target[axis]);
        stage.move(xy,target,tick(),0,0);
        trace(xy?EventType::MoveXYZ:EventType::MoveZ,ordinal,attempt);
        writer.position(job.machine().output(layer.start,false).galvo,options.rampFrames,job.settings().settle);
        bool stageXY=!xy,stageZ=false,galvos=false;
        Control request=Control::Continue;
        const auto deadline=Clock::now()+std::chrono::seconds(30);
        while (!stageXY || !stageZ || !galvos || !producer.ready()) {
            request=control();
            if (request!=Control::Continue) break;
            const auto confirmed=stage.confirmation(tick());
            stageXY=stageXY || confirmed.first; stageZ=stageZ || confirmed.second;
            DaqNotice event;
            while (notice(event)) if (event.type==DaqNotice::GalvosSettled) galvos=true;
            if (Clock::now()>deadline) throw std::runtime_error("Stage or galvo positioning timeout");
            std::this_thread::sleep_for(std::chrono::milliseconds(2));
        }
        if (request!=Control::Continue) {
            producer.stop(); writer.discardPrepared();
            stage.stop(); writer.stop();
            const auto stopDeadline=Clock::now()+std::chrono::seconds(30);
            for (;;) {
                const auto stopped=stage.confirmation(tick());
                if (stopped.first && stopped.second) break;
                if (Clock::now()>stopDeadline) throw std::runtime_error("Stage stop unconfirmed");
                std::this_thread::sleep_for(std::chrono::milliseconds(2));
            }
            await(DaqNotice::Stopped);
            summary.result=request==Control::Cancel?Result::Cancelled:Result::Paused;
            summary.resumeLayer=ordinal;
            return summary;
        }
        writer.release(id);
        trace(EventType::Released,ordinal,attempt);
        bool complete=false,stopping=false;
        Control stopRequest=Control::Continue;
        bool shortage=false, blank=false;
        while (!complete) {
            request=control();
            if (request==Control::FinishLayer) disconnected=true;
            if (!stopping && (request==Control::Pause || request==Control::Cancel)) {
                producer.stop(); writer.discardPrepared();
                writer.stop(); stopping=true;
                trace(request==Control::Pause?EventType::Pausing:EventType::Stopping,ordinal,attempt);
                stopRequest=request;
            }
            DaqNotice event;
            while (notice(event)) {
                if (event.type==DaqNotice::Shortage) {
                    shortage=true; producer.stop(); writer.discardPrepared();
                    ++summary.warnings; trace(EventType::Shortage,ordinal,attempt,"Waveform read-ahead missed refill deadline");
                }
                if (event.type==DaqNotice::BlankReached && shortage) blank=true;
                if (event.type==DaqNotice::LayerCompleted && event.attempt==id) complete=true;
                if (event.type==DaqNotice::Stopped) {
                    summary.result=stopRequest==Control::Cancel?Result::Cancelled:Result::Paused;
                    summary.resumeLayer=ordinal+(complete?1:0);
                    summary.completedLayers=summary.resumeLayer;
                    return summary;
                }
            }
            if (shortage && blank && !stopping) {
                const auto latest=control();
                if (latest==Control::Cancel || latest==Control::Pause) continue;
                if (latest==Control::FinishLayer) disconnected=true;
                if (disconnected || layerRetries>=3) {
                    writer.stop(); await(DaqNotice::Stopped);
                    summary.result=Result::Paused; summary.resumeLayer=ordinal; return summary;
                }
                ++summary.retries; ++layerRetries; ++attempt; forceXYZ=true;
                break;
            }
            producer.ready();
            std::this_thread::sleep_for(std::chrono::milliseconds(1));
        }
        producer.stop();
        if (!complete) continue;
        ++ordinal; summary.completedLayers=ordinal;
        trace(EventType::LayerCompleted,ordinal-1,attempt);
        if (stopping || disconnected || ordinal==job.layers()) {
            if (!stopping) writer.stop();
            await(DaqNotice::Stopped);
            summary.result=stopRequest==Control::Cancel?Result::Cancelled:
                ordinal==job.layers()?Result::Completed:Result::Paused;
            summary.resumeLayer=ordinal;
            return summary;
        }
        forceXYZ=false; attempt=1; layerRetries=0;
    }
    throw std::runtime_error("Unexpected execution end");
}
}
