#include "simulation.hpp"

#include <algorithm>
#include <atomic>
#include <condition_variable>
#include <mutex>
#include <optional>
#include <stdexcept>
#include <thread>
#include <tuple>
#include <utility>

namespace waypoint {
namespace {

struct Block {
    std::uint64_t layer{};
    std::size_t frames{};
    bool last{};
};

class ReadyPool {
public:
    ReadyPool(Job& job, const Options& options)
        : job_(job), blockFrames_(options.blockFrames), blocks_(options.poolBlocks),
          frames_(options.blockFrames * options.poolBlocks), lead_(job.settings().lead),
          threaded_(options.threadedPreparation) {
        if (threaded_) worker_ = std::thread([this] { produce(); });
    }
    ~ReadyPool() {
        stopping_ = true;
        wake_.notify_all();
        if (worker_.joinable()) worker_.join();
    }

    std::size_t bytes() const {
        return frames_.capacity() * sizeof(Frame) + blocks_.capacity() * sizeof(Block) +
               lead_.capacity() * sizeof(Point);
    }
    std::size_t count() const { std::lock_guard<std::mutex> lock(mutex_); rethrow(); return used_; }
    bool ready(std::uint64_t layer) const {
        std::lock_guard<std::mutex> lock(mutex_);
        rethrow();
        return used_ > 0 && blocks_[first_].layer == layer;
    }
    void reset(std::uint64_t ordinal) {
        std::lock_guard<std::mutex> lock(mutex_);
        rethrow();
        if (threaded_) {
            requestedLayer_ = ordinal;
            ++generation_;
            used_ = first_ = cursor_ = 0;
            wake_.notify_all();
            return;
        }
        nextLayer_ = ordinal;
        used_ = first_ = cursor_ = 0;
        waveform_.reset();
    }
    void fill(std::size_t blockBudget) {
        if (threaded_) { wake_.notify_all(); return; }
        while (used_ < blocks_.size() && blockBudget-- > 0 && nextLayer_ < job_.layers()) {
            if (!waveform_) waveform_.emplace(job_, job_.layer(nextLayer_), lead_, true);
            const auto slot = (first_ + used_) % blocks_.size();
            auto& block = blocks_[slot];
            block = {nextLayer_, 0, false};
            while (block.frames < blockFrames_ && !waveform_->finished()) {
                waveform_->next(frames_[slot * blockFrames_ + block.frames]);
                ++block.frames;
            }
            block.last = waveform_->finished();
            if (block.last) {
                waveform_.reset();
                ++nextLayer_;
            }
            ++used_;
        }
    }
    Frame pop(bool& last) {
        std::lock_guard<std::mutex> lock(mutex_);
        rethrow();
        const auto& block = blocks_[first_];
        const Frame result = frames_[first_ * blockFrames_ + cursor_++];
        last = block.last && cursor_ == block.frames;
        if (cursor_ == block.frames) {
            cursor_ = 0;
            first_ = (first_ + 1) % blocks_.size();
            --used_;
            wake_.notify_all();
        }
        return result;
    }

private:
    Job& job_;
    std::size_t blockFrames_;
    std::vector<Block> blocks_;
    std::vector<Frame> frames_;
    std::vector<Point> lead_;
    std::optional<Waveform> waveform_;
    std::uint64_t nextLayer_{};
    std::size_t first_{}, used_{}, cursor_{};
    const bool threaded_;
    mutable std::mutex mutex_;
    std::condition_variable wake_;
    std::atomic<bool> stopping_{false};
    std::atomic<std::uint64_t> generation_{0};
    std::uint64_t requestedLayer_{};
    std::exception_ptr error_;
    std::thread worker_;

    void rethrow() const { if (error_) std::rethrow_exception(error_); }
    void produce() {
        try {
            std::uint64_t epoch = 0;
            for (;;) {
                std::size_t slot;
                {
                    std::unique_lock<std::mutex> lock(mutex_);
                    wake_.wait(lock, [&] {
                        return stopping_ || epoch != generation_ ||
                            (epoch && used_ < blocks_.size() && nextLayer_ < job_.layers());
                    });
                    if (stopping_) return;
                    if (epoch != generation_) {
                        epoch = generation_;
                        nextLayer_ = requestedLayer_;
                        waveform_.reset();
                    }
                    if (nextLayer_ == job_.layers()) continue;
                    slot = (first_ + used_) % blocks_.size();
                }
                // Only this producer touches the input stream or unpublished
                // slot. Disk access and waveform expansion never hold the
                // writer's mutex. A reset invalidates this slot before publish.
                if (!waveform_) waveform_.emplace(job_, job_.layer(nextLayer_), lead_, true);
                Block block{nextLayer_, 0, false};
                while (block.frames < blockFrames_ && !waveform_->finished() && !stopping_ && epoch == generation_) {
                    waveform_->next(frames_[slot * blockFrames_ + block.frames]);
                    ++block.frames;
                }
                if (stopping_) return;
                std::lock_guard<std::mutex> lock(mutex_);
                if (epoch != generation_) continue;
                block.last = waveform_->finished();
                blocks_[slot] = block;
                if (block.last) { waveform_.reset(); ++nextLayer_; }
                ++used_;
            }
        } catch (...) {
            std::lock_guard<std::mutex> lock(mutex_);
            error_ = std::current_exception();
        }
    }
};

enum class State { Positioning, Playing, Draining, Recovering, Stopping, Done };

class Scan {
public:
    Scan(Job& job, const Options& options, Trace trace)
        : job_(job), options_(options), trace_(std::move(trace)), ready_(job, options),
          fifo_(options.fifoFrames), target_(job.layer(options.firstLayer)),
          queued_(job.machine().output(target_.start, false)), layer_(options.firstLayer) {
        summary_.poolBytes = ready_.bytes();
        attempt_ = options.firstAttempt;
        summary_.completedLayers = layer_;
        ready_.reset(layer_);
        beginMove(true);
    }

    Summary run() {
        for (; tick_ < options_.maximumTicks; ++tick_) {
            if (options_.control) {
                switch (options_.control(tick_)) {
                case Control::Cancel:
                    if (state_ == State::Stopping) summary_.result = Result::Cancelled;
                    else stop(Result::Cancelled);
                    break;
                case Control::Pause:
                    if (state_ != State::Stopping) stop(Result::Paused);
                    break;
                case Control::FinishLayer:
                    finishLayer_ = true;
                    if (state_ == State::Positioning || state_ == State::Recovering) stop(Result::Paused);
                    break;
                case Control::Continue: break;
                }
            }
            if (tick_ == options_.stopTick && state_ != State::Stopping)
                stop(options_.cancel ? Result::Cancelled : Result::Paused);
            if (state_ != State::Stopping && state_ != State::Recovering && !stalled())
                ready_.fill(options_.blocksPerTick);
            summary_.maxReadyBlocks = std::max(summary_.maxReadyBlocks, ready_.count());
            confirmPositioning();
            while (used_ < fifo_.size() && writeNext()) {}
            if (!used_) throw std::runtime_error("Simulated DAQ underrun");
            clock();
            if (state_ == State::Done) return summary_;
        }
        throw std::runtime_error("Simulation exceeded its tick limit");
    }

private:
    Job& job_;
    const Options& options_;
    Trace trace_;
    ReadyPool ready_;
    std::vector<Event> fifo_;
    Layer target_;
    Frame queued_;
    State state_{State::Positioning};
    Summary summary_;
    std::uint64_t tick_{}, layer_{}, zAt_{}, xyAt_{}, settleAt_{}, galvoWritten_{}, stoppedAt_{};
    unsigned attempt_{1};
    unsigned layerRetries_{};
    std::size_t head_{}, used_{}, blankGuardWritten_{};
    Point galvoFrom_, galvoTo_;
    bool needsXY_{}, xyConfirmed_{}, zConfirmed_{}, galvoRampClocked_{}, galvosSettled_{};
    bool markerWritten_{}, exposureQueued_{}, stageStopping_{}, finishLayer_{};

    void emit(EventType type, const char* detail = nullptr) const {
        if (!trace_) return;
        Event event{type, tick_, summary_.clocked, layer_, attempt_, SampleType::Hold, {}, detail};
        event.readyBlocks = ready_.count();
        event.committedFrames = used_;
        if (type == EventType::MoveXYZ || type == EventType::MoveZ) {
            for (std::size_t axis = type == EventType::MoveZ ? 2 : 0; axis < 3; ++axis)
                event.stageTarget[axis] = job_.machine().stage[axis].convert(target_.target[axis]);
        }
        trace_(event);
    }

    bool stalled() const {
        return std::any_of(options_.stalls.begin(), options_.stalls.end(), [this](const Stall& stall) {
            return tick_ >= stall.firstTick && tick_ < stall.afterLastTick;
        });
    }

    void beginMove(bool xy) {
        state_ = State::Positioning;
        needsXY_ = xy;
        xyConfirmed_ = !xy;
        zConfirmed_ = galvoRampClocked_ = galvosSettled_ = false;
        zAt_ = tick_ + options_.zTicks;
        xyAt_ = tick_ + options_.xyTicks;
        galvoWritten_ = 0;
        galvoFrom_ = queued_.galvo;
        galvoTo_ = job_.machine().output(target_.start, false).galvo;
        if (options_.stage) {
            options_.stage->setAttempt(layer_, attempt_);
            std::array<double, 3> target{};
            for (std::size_t axis = xy ? 0 : 2; axis < 3; ++axis)
                target[axis] = job_.machine().stage[axis].convert(target_.target[axis]);
            options_.stage->move(xy, target, tick_, options_.xyTicks, options_.zTicks);
        }
        emit(xy ? EventType::MoveXYZ : EventType::MoveZ);
    }

    void confirmPositioning() {
        if (state_ != State::Positioning) return;
        auto [xyReady, zReady] = std::pair{tick_ >= xyAt_, tick_ >= zAt_};
        if (options_.stage && (!xyConfirmed_ || !zConfirmed_))
            std::tie(xyReady, zReady) = options_.stage->confirmation(tick_);
        if (needsXY_ && !xyConfirmed_ && xyReady) {
            xyConfirmed_ = true;
            emit(EventType::XYConfirmed);
        }
        if (!zConfirmed_ && zReady) {
            zConfirmed_ = true;
            emit(EventType::ZConfirmed);
        }
        if (!galvosSettled_ && galvoRampClocked_ && tick_ >= settleAt_) {
            galvosSettled_ = true;
            emit(EventType::GalvosSettled);
        }
        if (xyConfirmed_ && zConfirmed_ && galvosSettled_ && ready_.ready(layer_)) {
            state_ = State::Playing;
            exposureQueued_ = false;
            emit(EventType::Released);
        }
    }

    Frame minimum(Point galvo) const { return {galvo, job_.machine().beamMinimum, false}; }

    void accept(SampleType type, Frame frame, const char* detail = nullptr) {
        queued_ = frame;
        Event event{EventType::Accepted, tick_, summary_.accepted++, layer_, attempt_, type, frame, detail};
        fifo_[(head_ + used_) % fifo_.size()] = event;
        ++used_;
        summary_.maxCommitted = std::max(summary_.maxCommitted, used_);
        if (trace_) trace_(event);
    }

    void appendBlankGuard(SampleType marker) {
        const bool last = ++blankGuardWritten_ == job_.settings().settle;
        accept(last ? marker : SampleType::Hold, minimum(queued_.galvo));
        markerWritten_ = last;
    }

    bool writeNext() {
        switch (state_) {
        case State::Positioning:
            if (galvoWritten_ < options_.galvoTicks) {
                const auto progress = static_cast<double>(++galvoWritten_) / options_.galvoTicks;
                const bool last = galvoWritten_ == options_.galvoTicks;
                const Point point = last ? galvoTo_ : Point{
                    (1 - progress) * galvoFrom_.x + progress * galvoTo_.x,
                    (1 - progress) * galvoFrom_.y + progress * galvoTo_.y};
                accept(SampleType::GalvoMove, minimum(point), last ? "last ramp sample" : nullptr);
                return true;
            }
            break;
        case State::Playing:
            if (ready_.ready(layer_)) {
                bool last;
                const Frame frame = ready_.pop(last);
                exposureQueued_ = exposureQueued_ || frame.exposure;
                accept(last ? SampleType::LayerEnd : SampleType::Layer, frame);
                if (last) state_ = State::Draining;
                return true;
            }
            state_ = State::Recovering;
            markerWritten_ = false;
            blankGuardWritten_ = 0;
            if (exposureQueued_) {
                ++summary_.warnings;
                emit(EventType::Shortage, stalled()
                    ? "Waveform read-ahead: simulated storage stall missed refill deadline"
                    : "Waveform read-ahead: next block missed refill deadline");
            }
            return writeNext();
        case State::Recovering:
            if (!markerWritten_) {
                appendBlankGuard(SampleType::RecoveryMarker);
                return true;
            }
            break;
        case State::Stopping:
            if (markerWritten_) return false;
            if (stageStopping_) {
                if (tick_ < stoppedAt_) break;
                if (options_.stage) {
                    const auto settled = options_.stage->confirmation(tick_);
                    if (!settled.first || !settled.second) break;
                }
                stageStopping_ = false;
                emit(EventType::StageStopped);
            }
            appendBlankGuard(SampleType::StopMarker);
            return true;
        case State::Draining:
            break;
        case State::Done:
            return false;
        }
        accept(SampleType::Hold, minimum(queued_.galvo));
        return true;
    }

    void stop(Result result) {
        stageStopping_ = state_ == State::Positioning && (!zConfirmed_ || !xyConfirmed_);
        if (stageStopping_ && options_.stage) options_.stage->stop();
        // The installed XY controller finishes an active move. Z stops
        // independently. A stop acknowledgement never proves XY standstill.
        stoppedAt_ = needsXY_ && !xyConfirmed_ ? std::max(tick_ + 1, xyAt_) : tick_ + 1;
        state_ = State::Stopping;
        summary_.result = result;
        markerWritten_ = false;
        blankGuardWritten_ = 0;
        emit(result == Result::Paused ? EventType::Pausing : EventType::Stopping);
    }

    void clock() {
        auto event = fifo_[head_];
        head_ = (head_ + 1) % fifo_.size();
        --used_;
        event.type = EventType::Clocked;
        event.tick = tick_;
        ++summary_.clocked;
        summary_.ticks = tick_ + 1;
        if (trace_) trace_(event);
        switch (event.sample) {
        case SampleType::GalvoMove:
            if (event.detail && state_ == State::Positioning) {
                galvoRampClocked_ = true;
                settleAt_ = tick_ + job_.settings().settle;
            }
            break;
        case SampleType::LayerEnd:
            ++summary_.completedLayers;
            emit(EventType::LayerCompleted);
            if (state_ == State::Stopping) break;
            if (layer_ + 1 == job_.layers()) {
                stop(Result::Completed);
            } else if (finishLayer_) {
                stop(Result::Paused);
            } else {
                const Layer next = job_.layer(++layer_);
                const bool xy = next.tile != target_.tile;
                target_ = next;
                attempt_ = 1;
                layerRetries_ = 0;
                beginMove(xy);
            }
            break;
        case SampleType::RecoveryMarker:
            if (state_ != State::Recovering) break;
            if (exposureQueued_ && layerRetries_ >= 3) {
                stop(Result::Paused);
                break;
            }
            if (exposureQueued_) {
                ++summary_.retries;
                ++layerRetries_;
            }
            // Even an abandoned attempt that was entirely blank gets a new ID.
            ++attempt_;
            ready_.reset(layer_);
            beginMove(true);
            break;
        case SampleType::StopMarker:
            state_ = State::Done;
            if (summary_.result == Result::Paused) summary_.resumeLayer = summary_.completedLayers;
            emit(summary_.result == Result::Cancelled ? EventType::Cancelled :
                 summary_.result == Result::Paused ? EventType::Paused : EventType::Completed);
            break;
        default:
            break;
        }
    }
};

} // namespace

Summary simulate(Job& job, const Options& options, Trace trace) {
    if (!options.blockFrames || !options.poolBlocks || !options.fifoFrames ||
        !options.firstAttempt || !options.blocksPerTick || !options.galvoTicks || !options.maximumTicks ||
        options.maximumTicks > std::numeric_limits<std::uint64_t>::max() / 2 ||
        options.zTicks > options.maximumTicks || options.xyTicks > options.maximumTicks ||
        options.galvoTicks > options.maximumTicks ||
        options.fifoFrames > std::vector<Event>().max_size() ||
        options.blockFrames > std::vector<Frame>().max_size() / options.poolBlocks)
        throw std::invalid_argument("Invalid simulator limits");
    for (const auto& stall : options.stalls) {
        if (stall.firstTick >= stall.afterLastTick)
            throw std::invalid_argument("Invalid source stall interval");
    }
    return Scan(job, options, std::move(trace)).run();
}

const char* eventName(EventType type) {
    switch (type) {
#define WP_EVENT(name) case EventType::name: return #name
    WP_EVENT(MoveXYZ); WP_EVENT(MoveZ); WP_EVENT(XYConfirmed); WP_EVENT(ZConfirmed); WP_EVENT(StageStopped);
    WP_EVENT(GalvosSettled); WP_EVENT(Released); WP_EVENT(Accepted); WP_EVENT(Clocked);
    WP_EVENT(LayerCompleted); WP_EVENT(Shortage); WP_EVENT(Pausing); WP_EVENT(Stopping); WP_EVENT(Paused);
    WP_EVENT(Cancelled); WP_EVENT(Completed);
#undef WP_EVENT
    }
    return "Unknown";
}

const char* sampleName(SampleType type) {
    switch (type) {
    case SampleType::Hold: return "Hold";
    case SampleType::GalvoMove: return "GalvoMove";
    case SampleType::Layer: return "Layer";
    case SampleType::LayerEnd: return "LayerEnd";
    case SampleType::RecoveryMarker: return "RecoveryMarker";
    case SampleType::StopMarker: return "StopMarker";
    }
    return "Unknown";
}

} // namespace waypoint
