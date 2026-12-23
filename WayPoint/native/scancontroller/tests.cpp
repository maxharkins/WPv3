#include "simulation.hpp"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <sstream>
#include <stdexcept>
#include <thread>

namespace {

using namespace waypoint;
namespace fs = std::filesystem;

void check(bool condition, const char* message) {
    if (!condition) throw std::runtime_error(message);
}

template<class Function>
void rejects(Function function, const char* expected) {
    try {
        function();
    } catch (const std::runtime_error& error) {
        check(std::string(error.what()).find(expected) != std::string::npos, error.what());
        return;
    }
    throw std::runtime_error(std::string("Expected input rejection: ") + expected);
}

struct TemporaryDirectory {
    fs::path path;
    TemporaryDirectory() {
        const auto stamp = std::chrono::steady_clock::now().time_since_epoch().count();
        path = fs::temp_directory_path() / ("wp_scan_test_" + std::to_string(stamp));
        check(fs::create_directory(path), "Cannot create test directory");
    }
    ~TemporaryDirectory() {
        std::error_code ignored;
        fs::remove_all(path, ignored);
    }
};

struct Run {
    Summary summary;
    std::vector<Event> events;
};

Run run(Job& job, const Options& options) {
    Run result;
    result.summary = simulate(job, options, [&](const Event& event) { result.events.push_back(event); });
    check(result.summary.accepted == result.summary.clocked &&
          result.summary.clocked == result.summary.ticks, "A sample was missing or left in the FIFO");
    std::vector<Event> writes;
    for (const auto& event : result.events) {
        if (event.type == EventType::Accepted) {
            check(event.index == writes.size(), "Discontinuous accepted indices");
            writes.push_back(event);
        } else if (event.type == EventType::Clocked) {
            check(event.index == event.tick && event.index < writes.size(), "Clock discontinuity");
            const auto& written = writes[event.index];
            check(event.sample == written.sample && event.frame.beam == written.frame.beam &&
                      event.frame.galvo.x == written.frame.galvo.x &&
                      event.frame.galvo.y == written.frame.galvo.y &&
                      event.layer == written.layer && event.attempt == written.attempt,
                  "Accepted and clocked frames differ");
            if (event.sample != SampleType::Layer && event.sample != SampleType::LayerEnd)
                check(!event.frame.exposure, "Power increased during a blank output block");
        }
    }
    return result;
}

const Event& event(const Run& run, EventType type, std::uint64_t layer, unsigned attempt = 1) {
    for (const auto& entry : run.events)
        if (entry.type == type && entry.layer == layer && entry.attempt == attempt) return entry;
    throw std::runtime_error(std::string("Missing event ") + eventName(type));
}

// Independent materialized reference using the MATLAB midpoint grid and
// floor/ceil blanking policy. This small test deliberately stores full arrays.
std::vector<Frame> reference(const Job& job, const std::vector<Point>& points, const std::vector<bool>& on) {
    std::vector<double> edges{0};
    for (std::size_t i = 1; i < points.size(); ++i)
        edges.push_back(edges.back() + std::hypot(points[i].x - points[i - 1].x, points[i].y - points[i - 1].y));
    const auto& settings = job.settings();
    const auto samples = static_cast<std::size_t>(std::max(2.0, std::ceil(edges.back() / settings.spacing)));
    const auto step = edges.back() / samples;
    const std::size_t lead = settings.lead, settle = settings.settle, head = lead + settle;
    std::vector<Frame> output(head + samples + settle, job.machine().output(points.front(), false));
    for (std::size_t j = 0; j < samples; ++j) {
        const auto s = (j + .5) * step;
        const auto i = std::upper_bound(edges.begin(), edges.end(), s) - edges.begin() - 1;
        const auto fraction = (s - edges[i]) / (edges[i + 1] - edges[i]);
        output[head + j].galvo = job.machine().output({
            points[i].x + fraction * (points[i + 1].x - points[i].x),
            points[i].y + fraction * (points[i + 1].y - points[i].y)}, false).galvo;
        bool enabled = on[i];
        for (std::size_t k = 0; k < on.size(); ++k)
            if (!on[k] && edges[k] < edges[k + 1] && std::floor(edges[k] / step) <= j &&
                std::ceil(edges[k + 1] / step) > j) enabled = false;
        auto& beam = output[settle + j];
        beam.exposure = enabled;
        beam.beam = enabled ? job.machine().beamExposure : job.machine().beamMinimum;
    }
    for (std::size_t j = head + samples; j < output.size(); ++j)
        output[j].galvo = job.machine().output(points.back(), false).galvo;
    return output;
}

void compare(const Frame& left, const Frame& right) {
    check(std::abs(left.galvo.x - right.galvo.x) < 1e-10 &&
              std::abs(left.galvo.y - right.galvo.y) < 1e-10 &&
              left.beam == right.beam && left.exposure == right.exposure,
          "Streamed XY or beam commands diverge from the reference");
}

void waveformChecks(const fs::path& fixtures) {
    auto profile = Machine::load(fixtures / "synthetic.machine");
    Job job(fixtures / "two_layers.wpjob", profile);
    const auto expected = reference(job, {{0, 0}, {1, 0}, {1.1, 0}, {1.1, 0}, {2.3, 0}, {2.3, 1}},
                                    {true, false, false, true, true});
    std::vector<Point> memory;
    Waveform sampler(job, job.layer(0), memory);
    Frame frame;
    for (const auto& desired : expected) {
        check(sampler.next(frame), "Waveform ended early");
        compare(frame, desired);
    }
    check(!sampler.next(frame), "Waveform emitted an extra frame");
    for (auto blockSize : {1u, 4u, 5u, 11u}) {
        Options options;
        options.blockFrames = blockSize;
        options.poolBlocks = 2;
        options.fifoFrames = 3;
        options.blocksPerTick = 4;
        const auto result = run(job, options);
        check(result.summary.result == Result::Completed, "Small-block run did not complete");
        std::size_t i = job.settings().settle;
        for (const auto& entry : result.events) {
            if (entry.layer != 0 || entry.type != EventType::Clocked ||
                (entry.sample != SampleType::Layer && entry.sample != SampleType::LayerEnd)) continue;
            check(i < expected.size(), "Playback wrote an extra path frame");
            compare(entry.frame, expected[i++]);
        }
        check(i == expected.size(), "Playback lost frames at a short final block");
        const auto& move = event(result, EventType::MoveXYZ, 0);
        check(move.stageTarget == std::array<double, 3>{110, -80, -292}, "Stage transform mismatch");
    }
}

void zeroPowerChecks(const fs::path& fixtures, const fs::path& temporary) {
    std::ifstream input(fixtures / "synthetic.machine");
    std::ostringstream contents;
    contents << input.rdbuf();
    auto profile = contents.str();
    const auto first = profile.find("beam_voltages=");
    check(first != std::string::npos, "Missing beam fixture calibration");
    profile.replace(first, profile.find('\n', first) - first, "beam_voltages=0 0 0 1.15");
    const auto path = temporary / "zero-power.machine";
    { std::ofstream output(path); output << profile; }
    Job job(fixtures / "two_layers.wpjob", Machine::load(path));
    const auto result = run(job, Options{});
    check(result.summary.result == Result::Completed && result.summary.completedLayers == 2,
          "Zero-power job did not complete");
    bool maskedExposure = false;
    for (const auto& e : result.events) {
        if (e.type != EventType::Clocked) continue;
        check(e.frame.beam == 0, "Zero-power job raised the beam command");
        maskedExposure = maskedExposure || e.frame.exposure;
    }
    check(maskedExposure, "Zero-power job lost its planned exposure mask");
}

void transitionChecks(const fs::path& fixtures) {
    Job job(fixtures / "two_layers.wpjob", Machine::simulated());
    for (const auto zTicks : {2u, 25u}) {
        Options config;
        config.zTicks = zTicks;
        config.galvoTicks = 6;
        config.fifoFrames = 3;
        config.blockFrames = 4;
        config.poolBlocks = 3;
        const auto result = run(job, config);
        check(result.summary.completedLayers == 2 && result.summary.warnings == 0, "Expected two clean layers");
        const auto zMove = event(result, EventType::MoveZ, 1).tick;
        const auto zDone = event(result, EventType::ZConfirmed, 1).tick;
        const auto galvos = event(result, EventType::GalvosSettled, 1).tick;
        const auto release = event(result, EventType::Released, 1).tick;
        check(zMove == event(result, EventType::LayerCompleted, 0).tick, "Move before layer completion");
        check((zDone < galvos) == (zTicks == 2), "Both motion completion orders were not exercised");
        check(release == std::max(zDone, galvos), "Late or premature layer release");
        std::array<int, 2> releases{};
        bool overlap = false;
        for (const auto& entry : result.events) {
            if (entry.type == EventType::Released) ++releases.at(entry.layer);
            if (entry.layer != 1) continue;
            check(entry.type != EventType::XYConfirmed && entry.type != EventType::MoveXYZ, "XY ran during a Z step");
            if (entry.type == EventType::Accepted && entry.frame.exposure)
                check(entry.tick >= release, "Power-increasing sample accepted before release");
            if (entry.type == EventType::Clocked && entry.sample == SampleType::GalvoMove &&
                entry.tick < zDone) overlap = true;
        }
        check(releases == std::array<int, 2>{1, 1}, "Layer released more than once");
        if (zTicks == 25) check(overlap, "Galvo travel did not overlap Z");
    }

    Options delayed;
    delayed.poolBlocks = 1;
    delayed.fifoFrames = 3;
    delayed.blockFrames = job.layer(0).samples + job.settings().lead + job.settings().settle;
    const auto baseline = run(job, delayed);
    const auto lastWrite = std::find_if(baseline.events.begin(), baseline.events.end(), [](const Event& entry) {
        return entry.type == EventType::Accepted && entry.layer == 0 && entry.sample == SampleType::LayerEnd;
    });
    check(lastWrite != baseline.events.end(), "Missing first layer's last write");
    delayed.stalls = {{lastWrite->tick + 1, lastWrite->tick + 51}};
    const auto late = run(job, delayed);
    check(late.summary.completedLayers == 2 && !late.summary.retries && !late.summary.warnings &&
              event(late, EventType::ZConfirmed, 1).tick < delayed.stalls.front().afterLastTick &&
              event(late, EventType::Released, 1).tick == delayed.stalls.front().afterLastTick,
          "The next layer failed to wait blank for its data");
}

void inputChecks(const fs::path& fixtures, const fs::path& temporary) {
    const auto path = temporary / "bad.wpjob";
    auto write = [&](const std::string& text) { std::ofstream(path) << text; };
    const std::string prefix = "WP_SCAN_JOB 1\nSETTINGS simulation 250000 0.4 0 1\n";
    write(prefix + "LAYER 1 1 10 20 30 0 0\nEDGE 1 0\nEND_LAYER\nEND_JOB\n");
    rejects([&] { Job job(path, Machine::simulated()); }, "invalid field");
    write(prefix + "LAYER 1 1 10 20 30 0 0\nEDGE 1 0 1\nEND_LAYER\n");
    rejects([&] { Job job(path, Machine::simulated()); }, "Incomplete");
    write(prefix + "LAYER 1 1 10 20 30 0 0\nEDGE 10 0 1\nEND_LAYER\nEND_JOB\n");
    rejects([&] { Job job(path, Machine::load(fixtures / "synthetic.machine")); }, "axis limits");
    auto wrongFrame = Machine::simulated();
    wrongFrame.frame = "different";
    rejects([&] { Job job(path, wrongFrame); }, "frames differ");
    write("version=1\nframe=simulation\n");
    rejects([&] { Machine::load(path); }, "missing profile_source");
}

void storageChecks(const fs::path& temporary) {
    const auto path = temporary / "large.wpjob";
    {
        std::ofstream file(path);
        file << "WP_SCAN_JOB 1\nSETTINGS simulation 250000 0.4 2 3\n"
                "LAYER 1 1 10 20 30 0 0\nEDGE 64 0 1\nEND_LAYER\n"
                "LAYER 2 1 11 20 31 0 0\n";
        for (int edge = 1; edge <= 100'000; ++edge)
            file << "EDGE " << (edge % 2) << " 0 1\n";
        file << "END_LAYER\nEND_JOB\n";
    }
    Job job(path, Machine::simulated());
    check(job.layer(1).edges == 100'000 && job.layer(0).edges == 1, "Index could not seek out of order");
    Options config;
    config.blockFrames = 8;
    config.poolBlocks = 2;
    config.fifoFrames = 3;
    const auto normal = simulate(job, config);
    check(normal.completedLayers == 2 && normal.clocked == normal.accepted, "Large job failed");
    check(normal.maxReadyBlocks <= 2 && normal.maxCommitted <= 3 && normal.poolBytes < 1'024 &&
              fs::file_size(path) > 1'000 * normal.poolBytes,
          "Memory reserve grew with job or layer size");

    const auto retryPath = temporary / "retry.wpjob";
    {
        std::ofstream file(retryPath);
        file << "WP_SCAN_JOB 1\nSETTINGS simulation 250000 0.4 2 3\n"
                "LAYER 1 1 10 20 30 0 0\nEDGE 64 0 1\nEND_LAYER\nEND_JOB\n";
    }
    Job retryJob(retryPath, Machine::simulated());
    Run lastRun = run(retryJob, config);
    for (unsigned attempt = 1; attempt <= 4; ++attempt) {
        const auto released = event(lastRun, EventType::Released, 0, attempt).tick;
        config.stalls.push_back({released + 5, released + 45});
        lastRun = run(retryJob, config);
        const auto& warning = event(lastRun, EventType::Shortage, 0, attempt);
        check(warning.detail && std::string(warning.detail).find("read-ahead") != std::string::npos,
              "Warning fails to identify failed operation");
        check(lastRun.summary.warnings == attempt, "Incorrect warning count");
        if (attempt < 4) {
            check(lastRun.summary.result == Result::Completed && lastRun.summary.retries == attempt,
                  "Recoverable shortage failed to replay");
            const auto& replay = event(lastRun, EventType::Released, 0, attempt + 1);
            check(replay.tick >= config.stalls.back().afterLastTick, "Released before data returned");
            const auto firstPowered = [&](unsigned id) -> Frame {
                for (const auto& record : lastRun.events)
                    if (record.type == EventType::Clocked && record.attempt == id && record.frame.exposure)
                        return record.frame;
                throw std::runtime_error("Missing first powered frame");
            };
            compare(firstPowered(1), firstPowered(attempt + 1));
        }
    }
    check(lastRun.summary.result == Result::Paused && lastRun.summary.retries == 3 &&
              lastRun.summary.resumeLayer == 0 && lastRun.summary.completedLayers == 0,
          "Expected pause after three automatic replays");
    config.stalls.resize(1);
    config.stopTick = event(lastRun, EventType::Shortage, 0).tick + 1;
    for (const auto cancel : {false, true}) {
        config.cancel = cancel;
        const auto stopped = run(retryJob, config);
        check(stopped.summary.result == (cancel ? Result::Cancelled : Result::Paused) &&
              stopped.summary.retries == 0, "Stop request lost to a queued replay");
    }
    config = Options{};
    config.stopTick = 1;
    const auto stopped = run(retryJob, config);
    check(event(stopped, EventType::StageStopped, 0).tick <= event(stopped, EventType::Paused, 0).tick,
          "Pause reported before the fake stage stopped");
    config = Options{};
    config.stalls = {{0, 50}};
    const auto initialWait = run(retryJob, config);
    check(initialWait.summary.warnings == 0 && initialWait.summary.retries == 0 &&
          event(initialWait, EventType::Released, 0).tick >= 50, "Waiting for initial data consumed a retry");
}

void supervisionChecks(const fs::path& fixtures) {
    Job job(fixtures / "two_layers.wpjob", Machine::simulated());
    Options options;
    options.xyTicks = 100;
    options.stopTick = 1;
    const auto stopped = run(job, options);
    check(event(stopped, EventType::StageStopped, 0).tick >= 100,
          "Pause claimed XY standstill before its active move finished");
    for (const auto& e : stopped.events)
        check(e.type != EventType::Released && !e.frame.exposure,
              "Pause during movement allowed exposure");

    options = Options{};
    bool released = false;
    options.control = [&](std::uint64_t) { return released ? Control::FinishLayer : Control::Continue; };
    Run disconnected;
    disconnected.summary = simulate(job, options, [&](const Event& e) {
        disconnected.events.push_back(e);
        if (e.type == EventType::Released) released = true;
    });
    check(disconnected.summary.result == Result::Paused && disconnected.summary.completedLayers == 1 &&
          disconnected.summary.resumeLayer == 1, "UI loss did not finish exactly the active layer");
    for (const auto& e : disconnected.events)
        check(e.type != EventType::MoveZ, "UI loss dispatched the next layer's Z move");

    options = Options{};
    options.threadedPreparation = true;
    options.firstAttempt = 7;
    options.blockFrames = 3;
    options.poolBlocks = 2;
    // Pace the fake clock to let the real producer be scheduled independently.
    options.control = [](std::uint64_t) {
        std::this_thread::sleep_for(std::chrono::microseconds(100));
        return Control::Continue;
    };
    const auto threaded = run(job, options);
    check(threaded.summary.result == Result::Completed && threaded.summary.warnings == 0 &&
          threaded.summary.maxReadyBlocks <= 2, "Threaded bounded preparation failed");
    event(threaded, EventType::Released, 0, 7);
    check(threaded.summary.poolBytes < 1024, "Threaded preparation exceeded its fixed pool");
#ifdef _WIN32
    // Windows denies replacement/writes for the lifetime of the validated job.
    std::ofstream overwrite(fixtures / "two_layers.wpjob", std::ios::app);
    check(!overwrite, "Validated job was writable during playback");
#endif
}

} // namespace

int main(int argc, char** argv) {
    try {
        check(argc == 2, "Supply fixtures directory");
        const TemporaryDirectory temporary;
        const fs::path fixtures = argv[1];
        inputChecks(fixtures, temporary.path);
        waveformChecks(fixtures);
        zeroPowerChecks(fixtures, temporary.path);
        transitionChecks(fixtures);
        storageChecks(temporary.path);
        supervisionChecks(fixtures);
        std::cout << "Inputs, sample grid, Z transitions, large job, and starvation checks passed\n";
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
