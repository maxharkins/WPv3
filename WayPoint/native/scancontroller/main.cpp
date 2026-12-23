#include "simulation.hpp"

#include <charconv>
#include <iomanip>
#include <iostream>
#include <stdexcept>
#include <string_view>

namespace {

std::uint64_t number(std::string_view value) {
    std::uint64_t result{};
    const auto [end, error] = std::from_chars(value.data(), value.data() + value.size(), result);
    if (error != std::errc{} || end != value.data() + value.size())
        throw std::invalid_argument("Expected an unsigned integer");
    return result;
}

} // namespace

int main(int argc, char** argv) {
    using namespace waypoint;
    if (argc < 2 || std::string_view(argv[1]) == "--help") {
        std::cout << "Usage: wp_scan_sim JOB [--machine PROFILE] [--trace] [--validate-only]\n"
                     "  [--fifo FRAMES] [--block FRAMES] [--pool BLOCKS] [--z-ticks N]\n"
                     "  [--galvo-ticks N] [--stall FROM UNTIL] [--pause TICK | --cancel TICK]\n";
        return argc < 2 ? 1 : 0;
    }

    try {
        Machine machine = Machine::simulated();
        Options options;
        bool trace = false, validate = false;
        for (int i = 2; i < argc; ++i) {
            const std::string_view option(argv[i]);
            const auto next = [&]() -> const char* {
                if (++i >= argc) throw std::invalid_argument("Missing argument for " + std::string(option));
                return argv[i];
            };
            if (option == "--machine") machine = Machine::load(next());
            else if (option == "--trace") trace = true;
            else if (option == "--validate-only") validate = true;
            else if (option == "--fifo") options.fifoFrames = number(next());
            else if (option == "--block") options.blockFrames = number(next());
            else if (option == "--pool") options.poolBlocks = number(next());
            else if (option == "--z-ticks") options.zTicks = number(next());
            else if (option == "--galvo-ticks") options.galvoTicks = number(next());
            else if (option == "--stall") {
                const auto start = number(next());
                options.stalls.push_back({start, number(next())});
            } else if (option == "--pause" || option == "--cancel") {
                if (options.stopTick != std::numeric_limits<std::uint64_t>::max())
                    throw std::invalid_argument("Specify at most one pause or cancel");
                options.stopTick = number(next());
                options.cancel = option == "--cancel";
            } else throw std::invalid_argument("Unknown option " + std::string(option));
        }
        Job job(argv[1], machine);
        if (validate) {
            std::cout << "Validated " << job.layers() << " layers\n";
            return 0;
        }
        Trace report;
        if (trace) {
            std::cout << std::setprecision(17);
            report = [&](const Event& event) {
                std::cout << event.tick << ' ' << eventName(event.type) << " layer=" << event.layer + 1
                          << " attempt=" << event.attempt << " sample=" << event.index;
                if (event.type == EventType::Accepted || event.type == EventType::Clocked) {
                    std::cout << ' ' << sampleName(event.sample) << " x=" << event.frame.galvo.x
                              << " y=" << event.frame.galvo.y << " beam=" << event.frame.beam
                              << " exposed=" << event.frame.exposure;
                }
                if (event.type == EventType::MoveXYZ)
                    std::cout << " stage_x=" << event.stageTarget[0] << " stage_y=" << event.stageTarget[1];
                if (event.type == EventType::MoveXYZ || event.type == EventType::MoveZ)
                    std::cout << " stage_z=" << event.stageTarget[2];
                if (event.type == EventType::Shortage)
                    std::cout << " ready_blocks=" << event.readyBlocks
                              << " committed_frames=" << event.committedFrames;
                if (event.detail) std::cout << " [" << event.detail << ']';
                std::cout << '\n';
            };
        }
        const auto summary = simulate(job, options, report);
        const char* result = summary.result == Result::Completed ? "completed" :
                             summary.result == Result::Cancelled ? "cancelled" : "paused";
        std::cout << "Simulator " << result << " layers=" << summary.completedLayers << '/' << job.layers()
                  << " ticks=" << summary.ticks << " accepted=" << summary.accepted
                  << " clocked=" << summary.clocked << " retries=" << summary.retries
                  << " warnings=" << summary.warnings << " ready_blocks=" << summary.maxReadyBlocks
                  << " committed_frames=" << summary.maxCommitted << " pool_bytes=" << summary.poolBytes;
        if (summary.result == Result::Paused) std::cout << " resume_layer=" << summary.resumeLayer + 1;
        std::cout << '\n';
    } catch (const std::exception& error) {
        std::cerr << "Simulation failed: " << error.what() << '\n';
        return 1;
    }
}
