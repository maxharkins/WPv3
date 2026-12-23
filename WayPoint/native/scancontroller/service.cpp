#include "service.hpp"
#include "control_json.hpp"
#include "net.hpp"
#include "stage_link.hpp"

#include <atomic>
#include <chrono>
#include <condition_variable>
#include <deque>
#include <iostream>
#include <mutex>
#include <sstream>
#include <thread>

namespace waypoint {
namespace {
using Clock = std::chrono::steady_clock;
struct Warning { std::uint64_t sequence, layer; unsigned attempt; std::string detail; };
class Service {
    unsigned stagePort_, clockHz_;
    std::mutex mutex_;
    std::condition_variable wake_;
    std::thread worker_;
    bool shutdown_ = false, pending_ = false, resume_ = false, lost_ = false;
    Control control_ = Control::Continue;
    std::uint64_t owner_ = 0, run_ = 0, sequence_ = 0, layer_ = 0, total_ = 0, completed_ = 0, warning_ = 0;
    unsigned attempt_ = 0;
    std::string state_ = "Idle", path_, error_;
    const std::string session_ = std::to_string(Clock::now().time_since_epoch().count());
    std::deque<Warning> warnings_;
    struct Receipt { std::uint64_t sequence; std::string request, reply; };
    std::deque<Receipt> receipts_;
    bool active() const {
        return state_ != "Idle" && state_ != "Completed" && state_ != "Cancelled" && state_ != "Faulted";
    }
    std::string snapshot() const {
        std::ostringstream out;
        out << "\"mode\":\"simulation\",\"session\":" << jsonString(session_)
            << ",\"state\":" << jsonString(state_) << ",\"run\":" << run_
            << ",\"job\":" << jsonString(path_) << ",\"layer\":" << layer_
            << ",\"layers\":" << total_ << ",\"completed\":" << completed_
            << ",\"attempt\":" << attempt_ << ",\"lastCommand\":" << sequence_
            << ",\"supervisionLost\":" << (lost_ ? "true" : "false")
            << ",\"error\":" << jsonString(error_) << ",\"warningSequence\":" << warning_
            << ",\"warnings\":[";
        bool first = true;
        for (const auto& w : warnings_) {
            if (!first) out << ',';
            first = false;
            out << "{\"sequence\":" << w.sequence << ",\"layer\":" << w.layer
                << ",\"attempt\":" << w.attempt << ",\"detail\":" << jsonString(w.detail) << '}';
        }
        out << ']';
        return out.str();
    }
    void work() {
        for (;;) {
            std::string path;
            {
                std::unique_lock<std::mutex> lock(mutex_);
                wake_.wait(lock, [&] { return shutdown_ || pending_; });
                if (shutdown_) return;
                pending_ = false;
                path = path_;
            }
            try {
                Job job(std::filesystem::u8path(path), Machine::simulated());
                Options options;
                options.blockFrames = 4096;
                options.poolBlocks = 64;
                options.fifoFrames = 8;
                options.threadedPreparation = true;
                options.maximumTicks = 1ULL << 48;
                {
                    std::lock_guard<std::mutex> lock(mutex_);
                    total_ = job.layers();
                }
                for (;;) {
                    {
                        std::unique_lock<std::mutex> lock(mutex_);
                        if (shutdown_) return;
                        if (control_ == Control::Cancel) { job.close(); state_ = "Cancelled"; break; }
                        if (lost_ || control_ == Control::Pause) {
                            state_ = "Paused";
                            wake_.wait(lock, [&] { return shutdown_ || resume_ || control_ == Control::Cancel; });
                            if (shutdown_) return;
                            if (control_ == Control::Cancel) { job.close(); state_ = "Cancelled"; break; }
                            resume_ = false;
                        }
                        state_ = "Positioning";
                    }
                    options.stage = connectStage(stagePort_);
                    const auto began = Clock::now();
                    options.control = [&](std::uint64_t tick) {
                        // Only the fake clock is paced; production DAQ must use measured hardware progress.
                        if (tick % 8 == 0)
                            std::this_thread::sleep_until(began + std::chrono::microseconds(tick * 1'000'000 / clockHz_));
                        std::lock_guard<std::mutex> lock(mutex_);
                        if (shutdown_) return Control::Cancel;
                        if (control_ != Control::Continue) return control_;
                        return lost_ ? Control::FinishLayer : Control::Continue;
                    };
                    const auto result = simulate(job, options, [&](const Event& event) {
                        std::lock_guard<std::mutex> lock(mutex_);
                        layer_ = event.layer;
                        attempt_ = event.attempt;
                        switch (event.type) {
                        case EventType::MoveXYZ: case EventType::MoveZ: state_ = "Positioning"; break;
                        case EventType::Released: state_ = "Running"; break;
                        case EventType::Pausing: case EventType::Stopping: state_ = "Pausing"; break;
                        case EventType::LayerCompleted: ++completed_; break;
                        case EventType::Shortage:
                            state_ = "Recovering";
                            warnings_.push_back({++warning_, event.layer, event.attempt, event.detail ? event.detail : "Unknown read-ahead delay"});
                            if (warnings_.size() > 64) warnings_.pop_front();
                            break;
                        default: break;
                        }
                    });
                    // A paused service stays alive; the stage process retains its device session.
                    options.stage->release();
                    options.stage.reset();
                    std::unique_lock<std::mutex> lock(mutex_);
                    completed_ = result.completedLayers;
                    if (result.result == Result::Completed || result.resumeLayer == job.layers()) {
                        job.close(); state_ = "Completed"; break;
                    }
                    if (result.result == Result::Cancelled || control_ == Control::Cancel) {
                        job.close(); state_ = "Cancelled"; break;
                    }
                    layer_ = result.resumeLayer;
                    options.firstLayer = result.resumeLayer;
                    options.firstAttempt = attempt_ + 1;
                    state_ = "Paused";
                    resume_ = false;
                    wake_.wait(lock, [&] { return shutdown_ || resume_ || control_ == Control::Cancel; });
                    if (shutdown_) return;
                    if (control_ == Control::Cancel) { job.close(); state_ = "Cancelled"; break; }
                    resume_ = false;
                }
            } catch (const std::exception& error) {
                std::lock_guard<std::mutex> lock(mutex_);
                state_ = "Faulted";
                error_ = error.what();
            }
        }
    }
public:
    std::atomic<unsigned> clients{0};
    Service(unsigned stagePort, unsigned clockHz) : stagePort_(stagePort), clockHz_(clockHz) {
        worker_ = std::thread([this] { work(); });
    }
    ~Service() {
        { std::lock_guard<std::mutex> lock(mutex_); shutdown_ = true; wake_.notify_all(); }
        worker_.join();
    }
    std::string request(std::uint64_t client, const std::string& line) {
        std::lock_guard<std::mutex> lock(mutex_);
        try {
            const auto m = parseControl(line);
            if (numberField(m, "v") != 1) throw std::runtime_error("Unsupported protocol version");
            const auto op = stringField(m, "op");
            for (const auto& item : m) {
                const auto& key = item.first;
                if (key != "v" && key != "op" && key != "session" && key != "seq" && key != "run" && key != "job")
                    throw std::runtime_error("Unknown control field: " + key);
            }
            if (op == "snapshot") return "{\"v\":1,\"ok\":true," + snapshot() + '}';
            if (op == "attach") {
                if (owner_ && owner_ != client) throw std::runtime_error("Another supervisor is attached");
                owner_ = client;
                return "{\"v\":1,\"ok\":true," + snapshot() + '}';
            }
            if (owner_ != client) throw std::runtime_error("Attach before sending commands");
            if (stringField(m, "session") != session_) throw std::runtime_error("Stale controller session");
            const auto seq = numberField(m, "seq");
            if (seq <= sequence_) {
                for (const auto& r : receipts_) if (r.sequence == seq) {
                    if (r.request != line) throw std::runtime_error("Command sequence reused with different content");
                    return r.reply;
                }
                throw std::runtime_error("Stale command sequence");
            }
            if (seq != sequence_ + 1) throw std::runtime_error("Command sequence gap");
            if (op == "start") {
                if (active()) throw std::runtime_error("A job is already active");
                const auto path = stringField(m, "job");
                if (path.empty() || path.size() > 2048) throw std::runtime_error("Invalid job path");
                path_ = path;
                ++run_;
                total_ = completed_ = layer_ = 0;
                attempt_ = 0;
                error_.clear(); warnings_.clear();
                control_ = Control::Continue;
                lost_ = resume_ = false;
                state_ = "Loading";
                pending_ = true;
                wake_.notify_all();
            } else {
                if (numberField(m, "run") != run_ || !active()) throw std::runtime_error("No matching active run");
                if (op == "pause") {
                    if (control_ != Control::Cancel) control_ = Control::Pause;
                    if (state_ != "Paused") state_ = "Pausing";
                } else if (op == "cancel") {
                    control_ = Control::Cancel;
                    if (state_ != "Paused") state_ = "Cancelling";
                    wake_.notify_all();
                } else if (op == "resume") {
                    if (state_ != "Paused" || control_ == Control::Cancel) throw std::runtime_error("Resume requires a paused run");
                    lost_ = false;
                    control_ = Control::Continue;
                    resume_ = true;
                    state_ = "Resuming";
                    wake_.notify_all();
                } else throw std::runtime_error("Unknown operation");
            }
            sequence_ = seq;
            const auto reply = "{\"v\":1,\"ok\":true,\"seq\":" + std::to_string(seq) + ',' + snapshot() + '}';
            receipts_.push_back({seq,line,reply});
            if (receipts_.size() > 256) receipts_.pop_front();
            return reply;
        } catch (const std::exception& error) {
            return "{\"v\":1,\"ok\":false,\"error\":" + jsonString(error.what()) + '}';
        }
    }
    void disconnect(std::uint64_t client) {
        std::lock_guard<std::mutex> lock(mutex_);
        if (owner_ == client) {
            owner_ = 0;
            if (active()) lost_ = true;
        }
    }
};
}
int serveScan(unsigned port, unsigned stagePort, unsigned clockHz) {
    if (!clockHz || clockHz > 100000) throw std::runtime_error("Invalid simulation clock rate");
    net::Socket listener(net::listen(port));
    auto service = std::make_shared<Service>(stagePort, clockHz);
    std::uint64_t nextClient = 0;
    std::cout << "SIMULATION scan control listening on 127.0.0.1:" << port << std::endl;
    for (;;) {
        const auto client = accept(listener.fd, nullptr, nullptr);
        if (client == net::invalid) throw std::runtime_error("Scan accept failed");
        if (service->clients.fetch_add(1) >= 8) { --service->clients; net::close(client); continue; }
        const auto id = ++nextClient;
        std::thread([service, client, id] {
            net::Socket connection(client);
            try {
                net::timeout(client, 5000);
                for (;;) net::sendLine(client, service->request(id, net::readLine(client)));
            } catch (const std::exception&) { service->disconnect(id); }
            --service->clients;
        }).detach();
    }
}
}
