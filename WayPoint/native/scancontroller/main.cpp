#include "simulation.hpp"
#ifdef WP_STAGE_LINK
#include "stage_link.hpp"
#include "service.hpp"
#include "daq.hpp"
#ifdef _WIN32
#define NOMINMAX
#include <windows.h>
#else
#include <poll.h>
#include <unistd.h>
#endif
#include <cerrno>
#include <chrono>
#include <thread>
#endif

#include <charconv>
#include <optional>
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

#ifdef WP_STAGE_LINK
class CommandPipe {
public:
    std::string next(int waitMilliseconds) {
        if (pending_.find('\n') == std::string::npos && !closed_) {
#ifdef _WIN32
            const auto input = GetStdHandle(STD_INPUT_HANDLE);
            DWORD available = 0;
            if (!PeekNamedPipe(input, nullptr, 0, nullptr, &available, nullptr)) {
                closed_ = true;
            } else if (available) {
                char bytes[256];
                DWORD count = 0;
                if (!ReadFile(input, bytes, static_cast<DWORD>(std::min<std::size_t>(sizeof(bytes), available)), &count, nullptr) || !count)
                    closed_ = true;
                else pending_.append(bytes, count);
            } else if (waitMilliseconds) std::this_thread::sleep_for(std::chrono::milliseconds(waitMilliseconds));
            if (pending_.size() > 4096) throw std::runtime_error("Scan command queue is too large");
#else
            pollfd input{STDIN_FILENO, POLLIN, 0};
            const int ready = poll(&input, 1, waitMilliseconds);
            if (ready < 0 && errno != EINTR) throw std::runtime_error("Cannot read scan commands");
            if (ready > 0) {
                char bytes[256];
                const auto count = read(STDIN_FILENO, bytes, sizeof(bytes));
                if (count == 0) closed_ = true;
                else if (count > 0) pending_.append(bytes, static_cast<std::size_t>(count));
                else if (errno != EINTR) throw std::runtime_error("Scan command pipe failed");
                if (pending_.size() > 4096) throw std::runtime_error("Scan command queue is too large");
            }
#endif
        }
        const auto end = pending_.find('\n');
        if (end == std::string::npos) return closed_ ? "DISCONNECT" : "";
        const auto command = pending_.substr(0, end);
        pending_.erase(0, end + 1);
        return command;
    }
private:
    std::string pending_;
    bool closed_{};
};

void interactive(waypoint::Job& job, waypoint::Options options, unsigned stagePort, unsigned clockHz) {
    using namespace waypoint;
    using Clock = std::chrono::steady_clock;
    CommandPipe commands;
    bool disconnected = false;
    for (;;) {
        options.stage = connectStage(stagePort);
        const auto began = Clock::now();
        options.control = [&](std::uint64_t tick) {
            // Fake output is paced so the UI can exercise pause and cancel.
            if (tick % 8 != 0) return disconnected ? Control::FinishLayer : Control::Continue;
            std::this_thread::sleep_until(began + std::chrono::microseconds(tick * 1'000'000 / clockHz));
            const auto command = commands.next(0);
            if (command == "CANCEL") return Control::Cancel;
            if (command == "PAUSE") return Control::Pause;
            if (command == "DISCONNECT") disconnected = true;
            return disconnected ? Control::FinishLayer : Control::Continue;
        };
        const auto result = simulate(job, options, [&](const Event& event) {
            switch (event.type) {
            case EventType::Released:
                std::cout << "STATUS Running layer " << event.layer + 1 << '/' << job.layers() << std::endl;
                break;
            case EventType::Shortage:
                std::cout << "STATUS Recovering layer " << event.layer + 1 << ": " << event.detail << std::endl;
                break;
            default:
                break;
            }
        });
        options.stage->release();
        options.stage.reset();
        if (result.result != Result::Paused) {
            std::cout << (result.result == Result::Completed ? "STATUS Completed" : "STATUS Cancelled") << std::endl;
            return;
        }
        if (result.resumeLayer == job.layers()) {
            std::cout << "STATUS Completed" << std::endl;
            return;
        }
        std::cout << "STATUS Paused at layer " << result.resumeLayer + 1 << std::endl;
        if (disconnected) return;
        for (;;) {
            const auto command = commands.next(50);
            if (command == "RESUME") break;
            if (command == "DISCONNECT") return;
            if (command == "CANCEL") {
                std::cout << "STATUS Cancelled" << std::endl;
                return;
            }
        }
        options.firstLayer = result.resumeLayer;
        std::cout << "STATUS Resuming" << std::endl;
    }
}
#endif

} // namespace

int main(int argc, char** argv) {
    using namespace waypoint;
    if (argc < 2 || std::string_view(argv[1]) == "--help") {
        std::cout << "Usage: wp_scan_sim JOB [--machine PROFILE] [--trace] [--validate-only]\n"
                     "  [--fifo FRAMES] [--block FRAMES] [--pool BLOCKS] [--z-ticks N]\n"
                     "  [--galvo-ticks N] [--stall FROM UNTIL] [--pause TICK | --cancel TICK]\n";
#ifdef WP_STAGE_LINK
        std::cout << "  [--stage-port PORT] [--interactive] [--clock-hz HZ]\n";
        std::cout << "  ScanController --serve PORT [--stage-port PORT] [--clock-hz HZ]\n"
                     "  ScanController --daq-driver-check (load bindings only; no tasks)\n"
                     "  Hardware service: --serve-hardware PORT --hardware-config FILE [--stage-port PORT].\n";
#endif
        return argc < 2 ? 1 : 0;
    }

    try {
#ifdef WP_STAGE_LINK
        if (argc == 3 && std::string_view(argv[1]) == "--validate-hardware-config") {
            loadHardwareServiceConfiguration(std::filesystem::u8path(argv[2]));
            std::cout << "Hardware configuration parsed. No devices contacted.\n";
            return 0;
        }
        if (argc == 2 && std::string_view(argv[1]) == "--daq-driver-check") {
            auto backend = makeNidaqBackend();
            std::cout << "NI-DAQmx bindings loaded. No tasks created or outputs commanded.\n";
            return 0;
        }
        if (std::string_view(argv[1]) == "--serve" || std::string_view(argv[1]) == "--serve-integrated" || std::string_view(argv[1]) == "--serve-hardware") {
            const bool integrated=std::string_view(argv[1])=="--serve-integrated";
            const bool hardware=std::string_view(argv[1])=="--serve-hardware";
            std::optional<HardwareServiceConfiguration> hardwareConfig;
            unsigned port = 48322, stage = 48321, rate = 1000;
            for (int i = 1; i < argc; i += 2) {
                if (i + 1 >= argc) throw std::invalid_argument("Missing service option value");
                const std::string_view key(argv[i]);
                if (key=="--hardware-config") {
                    if (!hardware || hardwareConfig) throw std::invalid_argument("Unexpected hardware configuration");
                    hardwareConfig=loadHardwareServiceConfiguration(std::filesystem::u8path(argv[i+1]));
                    continue;
                }
                if (hardware && key=="--clock-hz") throw std::invalid_argument("Hardware uses the measured DAQ clock");
                const auto value = number(argv[i + 1]);
                if (!value || value > (key == "--clock-hz" ? 100000 : 65535))
                    throw std::invalid_argument("Invalid service option value");
                if (key == "--serve" || key == "--serve-integrated" || key == "--serve-hardware") port = static_cast<unsigned>(value);
                else if (key == "--stage-port") stage = static_cast<unsigned>(value);
                else if (key == "--clock-hz") rate = static_cast<unsigned>(value);
                else throw std::invalid_argument("Unknown service option");
            }
            if (hardware && !hardwareConfig) throw std::invalid_argument("Hardware service requires --hardware-config");
            return serveScan(port, stage, rate, integrated, hardwareConfig ? &*hardwareConfig : nullptr);
        }
#endif
        Machine machine = Machine::simulated();
        Options options;
        bool trace = false, validate = false;
#ifdef WP_STAGE_LINK
        unsigned stagePort = 48321;
        unsigned clockHz = 1000;
        bool liveCommands = false;
#endif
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
#ifdef WP_STAGE_LINK
            else if (option == "--stage-port") {
                const auto port = number(next());
                if (!port || port > 65535) throw std::invalid_argument("Invalid stage port");
                stagePort = static_cast<unsigned>(port);
            } else if (option == "--interactive") liveCommands = true;
            else if (option == "--clock-hz") {
                const auto rate = number(next());
                if (!rate || rate > 100'000) throw std::invalid_argument("Invalid fake clock rate");
                clockHz = static_cast<unsigned>(rate);
            }
#endif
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
#ifdef WP_STAGE_LINK
        if (liveCommands) {
            interactive(job, options, stagePort, clockHz);
            return 0;
        }
        options.stage = connectStage(stagePort);
#endif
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
