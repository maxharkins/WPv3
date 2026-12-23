#pragma once
#include "inputs.hpp"
#include <cstdint>
#include <chrono>
#include <functional>
#include <memory>
#include <string>
#include <thread>
#include <utility>
#include <vector>

namespace waypoint {
struct DaqConfiguration {
    Machine machine;
    double rate{};
    std::size_t maximumWriteFrames = 1024, bufferFrames = 4096;
    std::size_t blankGuardFrames = 1;
    unsigned clockTimeoutMilliseconds = 500;
    std::string xySerial, beamSerial, xyModel, beamModel;
    std::string witnessCounter, witnessTerminal;
    std::uint64_t measuredOutputLagFrames{};
    bool clockRouteVerified = false, outputTimingVerified = false, minimumVerified = false;
    bool crashBehaviorVerified = false;
};

// All methods are called by exactly one output thread. The backend must report
// physical clock progress using a commissioned witness, never accepted writes
// or a host-to-device transfer callback.
class DaqBackend {
public:
    virtual ~DaqBackend() = default;
    virtual void arm(const DaqConfiguration&) = 0;
    virtual std::pair<std::size_t, std::size_t> write(const Frame*, std::size_t) = 0;
    virtual void start() = 0;
    virtual std::uint64_t clockEdges() = 0;
    virtual void checkHealthy() = 0;
    virtual void stop() = 0;
    virtual void emergencyMinimum() noexcept = 0;
};

struct AttemptID {
    std::uint64_t run{}, layer{}, attempt{};
    bool operator==(const AttemptID& other) const {
        return run == other.run && layer == other.layer && attempt == other.attempt;
    }
};

// The output-thread ledger is independent of DAQmx and exercised with an
// injected backend. It accounts separately for XY and beam writes, enforces
// attempt permission, and qualifies boundaries using measured output progress.
class DaqOutput {
public:
    explicit DaqOutput(std::unique_ptr<DaqBackend> backend);
    ~DaqOutput();
    void arm(const DaqConfiguration& config);
    void release(AttemptID attempt);
    void revoke();
    std::uint64_t write(const Frame* frames, std::size_t count, AttemptID attempt);
    void start();
    std::uint64_t played();
    bool reached(std::uint64_t boundary);
    bool minimumReached(std::uint64_t boundary);
    void stopAfterBlank(std::uint64_t blankBoundary);
    std::uint64_t committed() const { return xyCommitted_; }
    bool faulted() const { return faulted_; }
private:
    std::unique_ptr<DaqBackend> backend_;
    DaqConfiguration config_;
    std::thread::id owner_;
    AttemptID permission_{};
    bool armed_ = false, running_ = false, permitted_ = false, faulted_ = false;
    std::uint64_t xyCommitted_{}, beamCommitted_{}, lastEdges_{}, lastPlayed_{}, lastExposureEnd_{};
    std::chrono::steady_clock::time_point lastClockAt_;
    void owner() const;
    [[noreturn]] void fault(const std::string& message);
};

// Available only when built with WP_ENABLE_NIDAQMX. Constructing the backend
// loads the driver; arm is the first operation that reserves output resources.
std::unique_ptr<DaqBackend> makeNidaqBackend();

struct DaqBlock {
    AttemptID attempt;
    std::uint64_t firstSample{};
    bool last = false;
    std::vector<Frame> frames;
};
struct DaqNotice {
    enum Type { Armed, LayerCompleted, BlankReached, GalvosSettled, Shortage, Stopped, Fault } type;
    AttemptID attempt{};
    std::uint64_t boundary{};
    std::string detail;
};
// Backend and all output calls belong to a dedicated thread. Bounded queues
// move immutable shared references, never copies of waveform payloads.
class DaqWriter {
public:
    using Factory = std::function<std::unique_ptr<DaqBackend>()>;
    DaqWriter(DaqConfiguration config, Factory factory, std::size_t queuedBlocks = 64);
    ~DaqWriter();
    DaqWriter(const DaqWriter&) = delete;
    bool enqueue(std::shared_ptr<const DaqBlock> block);
    void discardPrepared();
    void release(AttemptID attempt);
    void position(Point target, std::size_t rampFrames, std::size_t settleFrames);
    void blank();
    void stop();
    bool notice(DaqNotice& result);
    std::size_t maximumBlockFrames() const;
private:
    struct Impl;
    std::unique_ptr<Impl> impl_;
};
}
