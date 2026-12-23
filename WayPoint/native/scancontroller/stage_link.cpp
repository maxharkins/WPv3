#include "stage_link.hpp"

#include "net.hpp"
#include "control_json.hpp"
#include <chrono>

#include <atomic>
#include <cerrno>
#include <cmath>
#include <csignal>
#include <iomanip>
#include <iostream>
#include <limits>
#include <mutex>
#include <sstream>
#include <stdexcept>
#include <thread>

namespace waypoint {
namespace {

using net::Socket;
using net::sendLine;
using net::readLine;

bool finished(std::istringstream& input) {
    return (input >> std::ws).eof();
}

class RemoteStage final : public Options::Stage {
public:
    RemoteStage(unsigned port, const std::string& requiredMode, const std::string& expectedReference = "") : socket_(net::connect(port)) {
        const auto hello = exchange("{\"v\":1,\"op\":\"hello\"}");
        if (requiredMode != "simulation" && requiredMode != "device-simulation" && requiredMode != "hardware")
            throw std::invalid_argument("Unknown expected stage mode");
        if (stringField(hello,"mode") != requiredMode) throw std::runtime_error("Stage mode mismatch");
        if (requiredMode != "simulation" && !boolField(hello,"ready"))
            throw std::runtime_error("Stage is not ready with fresh position references");
        session_ = stringField(hello,"session");
        reference_ = stringField(hello,"reference");
        if (!expectedReference.empty() && reference_ != expectedReference)
            throw std::runtime_error("Stage coordinate reference differs from commissioned profile");
        exchange(command("claim"));
    }
    void setAttempt(std::uint64_t layer, unsigned attempt) override { layer_=layer; attempt_=attempt; }
    void move(bool xy, const std::array<double, 3>& target, std::uint64_t tick,
              std::uint64_t xyTicks, std::uint64_t zTicks) override {
        axes_ = xy ? "xyz" : "z";
        ++move_;
        std::ostringstream fields;
        fields << std::setprecision(17) << ",\"tick\":" << tick << ",\"xyTicks\":" << xyTicks
               << ",\"zTicks\":" << zTicks;
        const char* names[] = {"x","y","z"};
        for (unsigned i=0;i<3;++i) fields << "," << jsonString(names[i]) << ':' << target[i];
        exchange(command("move", fields.str()));
    }
    std::pair<bool, bool> confirmation(std::uint64_t tick) override {
        const auto reply = exchange(command("check", ",\"tick\":" + std::to_string(tick)));
        if (stringField(reply,"session") != session_ || stringField(reply,"reference") != reference_ ||
            stringField(reply,"run") != run_ || numberField(reply,"move") != move_ ||
            numberField(reply,"layer") != layer_ || numberField(reply,"attempt") != attempt_ ||
            stringField(reply,"axes") != axes_)
            throw std::runtime_error("Stale stage confirmation");
        return {boolField(reply,"xy"), boolField(reply,"z")};
    }
    void stop() override { exchange(command("stop")); }
    void release() override { exchange(command("release")); }
private:
    Socket socket_;
    std::uint64_t move_{}, layer_{};
    unsigned attempt_{};
    std::string session_, reference_, axes_;
    const std::string run_ = std::to_string(std::chrono::steady_clock::now().time_since_epoch().count());
    std::string command(const std::string& op, const std::string& fields = "") const {
        return "{\"v\":1,\"op\":" + jsonString(op) + ",\"session\":" + jsonString(session_) +
            ",\"reference\":" + jsonString(reference_) + ",\"run\":" + jsonString(run_) +
            ",\"layer\":" + std::to_string(layer_) + ",\"attempt\":" + std::to_string(attempt_) +
            ",\"move\":" + std::to_string(move_) + ",\"axes\":" + jsonString(axes_) + fields + '}';
    }
    ControlMessage exchange(const std::string& command) {
        sendLine(socket_.fd, command);
        const auto reply = parseControl(readLine(socket_.fd));
        if (numberField(reply,"v") != 1 || !boolField(reply,"ok"))
            throw std::runtime_error("Stage rejected request");
        return reply;
    }
};

class StageState {
public:
    std::atomic<unsigned> clients{};
    std::string request(std::uint64_t client, const std::string& line) {
        std::lock_guard<std::mutex> lock(mutex_);
        if (!line.empty() && line.front() == '{') return jsonRequest(client,line);
        std::istringstream input(line);
        std::string command;
        input >> command;
        if (command == "POSITION" && finished(input)) {
            std::ostringstream reply;
            reply << std::setprecision(17) << "POSITION";
            for (const auto value : position_) reply << ' ' << value;
            reply << ' ' << moving();
            return reply.str();
        }
        if (command == "JOG") {
            std::array<double, 3> target;
            if (owner_ != 0 || moving() || !readTarget(input, target)) return "ERROR jog unavailable";
            position_ = target;
            return "OK";
        }
        return "ERROR stale or invalid request";
    }

    void disconnect(std::uint64_t client) {
        std::lock_guard<std::mutex> lock(mutex_);
        if (owner_ == client) {
            owner_ = 0;
            // Losing a connection does not establish physical standstill.
        }
    }

private:
    std::mutex mutex_;
    std::uint64_t owner_ = 0;
    std::uint64_t tick_{}, move_{}, xyAt_{}, zAt_{};
    bool xyDone_ = true, zDone_ = true;
    std::array<double, 3> target_{}, position_{};
    std::string run_, axes_, lastMove_;
    std::uint64_t layer_{};
    unsigned attempt_{};
    const std::string session_ = std::to_string(std::chrono::steady_clock::now().time_since_epoch().count());
    const std::string reference_ = session_ + "-sim-origin";
    std::string base() const {
        return "{\"v\":1,\"ok\":true,\"mode\":\"simulation\",\"session\":" + jsonString(session_) +
            ",\"reference\":" + jsonString(reference_);
    }
    std::string jsonRequest(std::uint64_t client, const std::string& line) {
        try {
            const auto m = parseControl(line);
            if (numberField(m,"v") != 1) throw std::runtime_error("Unsupported stage protocol");
            const auto op = stringField(m,"op");
            for (const auto& [key, value] : m) {
                if (key!="v" && key!="op" && key!="session" && key!="reference" && key!="run" &&
                    key!="layer" && key!="attempt" && key!="move" && key!="axes" && key!="tick" &&
                    key!="xyTicks" && key!="zTicks" && key!="x" && key!="y" && key!="z")
                    throw std::runtime_error("Unknown stage field");
            }
            if (op=="hello") return base() + '}';
            if (op=="position") {
                std::ostringstream out;
                out << std::setprecision(17) << base() << ",\"x\":" << position_[0] << ",\"y\":" << position_[1]
                    << ",\"z\":" << position_[2] << ",\"moving\":" << (moving()?"true":"false")
                    << ",\"valid\":true,\"measurementTick\":" << tick_ << '}';
                return out.str();
            }
            if (stringField(m,"session")!=session_ || stringField(m,"reference")!=reference_)
                throw std::runtime_error("Stage session or reference changed");
            if (op=="claim") {
                if (owner_ || moving()) throw std::runtime_error("Scan authority unavailable");
                owner_=client; move_=tick_=0; run_=stringField(m,"run");
                return base() + '}';
            }
            if (owner_!=client || stringField(m,"run")!=run_) throw std::runtime_error("Scan authority required");
            if (op=="release") {
                if (moving()) throw std::runtime_error("Standstill not established");
                owner_=0;
                return base() + '}';
            }
            const auto move=numberField(m,"move");
            const auto layer=numberField(m,"layer");
            const auto attempt=numberField(m,"attempt");
            const auto axes=stringField(m,"axes");
            if (op=="move") {
                if (move==move_ && line==lastMove_) return base() + '}';
                if (!move || move<=move_ || moving() || !attempt || attempt>1000000 || (axes!="xyz" && axes!="z"))
                    throw std::runtime_error("Invalid move identity or axes");
                const auto tick=numberField(m,"tick"), xy=numberField(m,"xyTicks"), z=numberField(m,"zTicks");
                std::array<double,3> target{realField(m,"x"),realField(m,"y"),realField(m,"z")};
                for (auto value:target) if (std::abs(value)>1e12) throw std::runtime_error("Invalid target");
                if (tick<tick_ || tick>std::numeric_limits<std::uint64_t>::max()/2 || xy>100000000 || z>100000000)
                    throw std::runtime_error("Invalid motion timing");
                target_=target; move_=move; tick_=tick; layer_=layer; attempt_=static_cast<unsigned>(attempt); axes_=axes;
                xyAt_=tick+xy; zAt_=tick+z; xyDone_=axes=="z"; zDone_=false; lastMove_=line;
                return base() + '}';
            }
            if (move!=move_ || layer!=layer_ || attempt!=attempt_ || axes!=axes_)
                throw std::runtime_error("Stale move result request");
            if (op=="stop") { zDone_=true; return base() + '}'; }
            if (op!="check") throw std::runtime_error("Unknown stage request");
            const auto tick=numberField(m,"tick");
            if (tick<tick_ || tick>std::numeric_limits<std::uint64_t>::max()/2) throw std::runtime_error("Stale clock");
            tick_=tick;
            if (!xyDone_ && tick>=xyAt_) { position_[0]=target_[0]; position_[1]=target_[1]; xyDone_=true; }
            if (!zDone_ && tick>=zAt_) { position_[2]=target_[2]; zDone_=true; }
            return base() + ",\"run\":" + jsonString(run_) + ",\"layer\":" + std::to_string(layer_) +
                ",\"attempt\":" + std::to_string(attempt_) + ",\"move\":" + std::to_string(move_) +
                ",\"axes\":" + jsonString(axes_) + ",\"xy\":" + (xyDone_?"true":"false") + ",\"z\":" + (zDone_?"true":"false") + '}';
        } catch (const std::exception& error) {
            return "{\"v\":1,\"ok\":false,\"error\":" + jsonString(error.what()) + '}';
        }
    }
    bool moving() const { return !xyDone_ || !zDone_; }

    static bool readTarget(std::istringstream& input, std::array<double, 3>& target) {
        for (auto& value : target)
            if (!(input >> value) || !std::isfinite(value) || std::abs(value) > 1e12) return false;
        return finished(input);
    }
};

} // namespace

std::shared_ptr<Options::Stage> connectStage(unsigned port) {
    return connectStage(port, "simulation");
}
std::shared_ptr<Options::Stage> connectStage(unsigned port, const std::string& requiredMode) {
    net::initialize();
    return std::make_shared<RemoteStage>(port, requiredMode);
}

std::shared_ptr<Options::Stage> connectStage(unsigned port, const std::string& mode, const std::string& reference) {
    return std::make_shared<RemoteStage>(port,mode,reference);
}

int serveStage(unsigned port) {
    net::initialize();
    Socket server(net::listen(port));
    std::uint64_t nextClient = 0;
    auto stage = std::make_shared<StageState>();
    std::cout << "SIMULATION stage listening on 127.0.0.1:" << port << std::endl;
    for (;;) {
        const auto client = accept(server.fd, nullptr, nullptr);
        if (client == net::invalid) throw std::runtime_error("Stage accept failed");
        if (stage->clients.fetch_add(1) >= 8) {
            --stage->clients;
            net::close(client);
            continue;
        }
        const auto clientID = ++nextClient;
        std::thread([stage, client, clientID] {
            Socket connection(client);
            try {
                for (;;) {
                    const auto line = readLine(client);
                    sendLine(client, stage->request(clientID, line));
                }
            } catch (const std::runtime_error&) {
                stage->disconnect(clientID);
            }
            --stage->clients;
        }).detach();
    }
}
} // namespace waypoint
