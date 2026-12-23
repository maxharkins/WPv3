#pragma once

#include "inputs.hpp"

#include <functional>
#include <limits>
#include <memory>

namespace waypoint {

enum class EventType {
    MoveXYZ, MoveZ, XYConfirmed, ZConfirmed, StageStopped, GalvosSettled, Released,
    Accepted, Clocked, LayerCompleted, Shortage, Pausing, Stopping, Paused, Cancelled, Completed
};
enum class SampleType { Hold, GalvoMove, Layer, LayerEnd, RecoveryMarker, StopMarker };
enum class Result { Completed, Paused, Cancelled };
enum class Control { Continue, Pause, Cancel, FinishLayer };

struct Event {
    EventType type{};
    std::uint64_t tick{}, index{}, layer{};
    unsigned attempt{};
    SampleType sample{};
    Frame frame{};
    const char* detail{};
    std::array<double, 3> stageTarget{};
    std::size_t readyBlocks{}, committedFrames{};
};

struct Stall {
    std::uint64_t firstTick{}, afterLastTick{};
};

struct Options {
    std::size_t blockFrames = 256, poolBlocks = 8, fifoFrames = 8, blocksPerTick = 1;
    std::uint64_t xyTicks = 12, zTicks = 8, galvoTicks = 5;
    std::uint64_t maximumTicks = 100'000'000;
    std::vector<Stall> stalls;
    std::uint64_t stopTick = std::numeric_limits<std::uint64_t>::max();
    bool cancel = false;
    std::uint64_t firstLayer = 0;
    unsigned firstAttempt = 1;
    bool threadedPreparation = false;
    std::function<Control(std::uint64_t)> control;
    struct Stage {
        virtual ~Stage() = default;
        virtual void release() {}
        virtual void setAttempt(std::uint64_t, unsigned) {}
        virtual void move(bool xy, const std::array<double, 3>& target,
                          std::uint64_t tick, std::uint64_t xyTicks, std::uint64_t zTicks) = 0;
        virtual std::pair<bool, bool> confirmation(std::uint64_t tick) = 0;
        virtual void stop() = 0;
    };
    std::shared_ptr<Stage> stage;
};

struct Summary {
    Result result{};
    std::uint64_t ticks{}, accepted{}, clocked{}, completedLayers{}, warnings{};
    unsigned retries{};
    std::size_t maxReadyBlocks{}, maxCommitted{}, poolBytes{};
    std::uint64_t resumeLayer{};
};

using Trace = std::function<void(const Event&)>;
Summary simulate(Job& job, const Options& options, Trace trace = {});
const char* eventName(EventType type);
const char* sampleName(SampleType type);

} // namespace waypoint
