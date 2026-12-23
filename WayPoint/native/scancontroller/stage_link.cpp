#include "stage_link.hpp"

#include <arpa/inet.h>
#include <sys/socket.h>
#include <unistd.h>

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

struct Socket {
    int fd;
    explicit Socket(int value) : fd(value) {
        if (fd < 0) throw std::runtime_error("Stage socket failed");
    }
    Socket(const Socket&) = delete;
    ~Socket() { close(fd); }
};

sockaddr_in address(unsigned port) {
    if (!port || port > 65535) throw std::invalid_argument("Invalid stage port");
    sockaddr_in result{};
    result.sin_family = AF_INET;
    result.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    result.sin_port = htons(static_cast<std::uint16_t>(port));
    return result;
}

void sendLine(int fd, std::string line) {
    line += '\n';
    std::size_t sent = 0;
    while (sent < line.size()) {
        const auto count = send(fd, line.data() + sent, line.size() - sent, 0);
        if (count < 0 && errno == EINTR) continue;
        if (count <= 0) throw std::runtime_error("Stage socket write failed");
        sent += static_cast<std::size_t>(count);
    }
}

std::string readLine(int fd) {
    std::string line;
    while (line.size() < 512) {
        char ch;
        const auto count = recv(fd, &ch, 1, 0);
        if (count < 0 && errno == EINTR) continue;
        if (count <= 0) throw std::runtime_error("Stage connection closed or timed out");
        if (ch == '\n') return line;
        line += ch;
    }
    throw std::runtime_error("Stage message is too long");
}

bool finished(std::istringstream& input) {
    return (input >> std::ws).eof();
}

class RemoteStage final : public Options::Stage {
public:
    explicit RemoteStage(unsigned port) : socket_(socket(AF_INET, SOCK_STREAM, 0)) {
        const auto endpoint = address(port);
        const timeval timeout{2, 0};
        if (setsockopt(socket_.fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout)) ||
            setsockopt(socket_.fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof(timeout)) ||
            connect(socket_.fd, reinterpret_cast<const sockaddr*>(&endpoint), sizeof(endpoint)))
            throw std::runtime_error("Cannot connect to stage controller");
        expectOk("CLAIM");
    }

    void move(bool xy, const std::array<double, 3>& target, std::uint64_t tick,
              std::uint64_t xyTicks, std::uint64_t zTicks) override {
        std::ostringstream command;
        command << std::setprecision(17) << "MOVE " << ++move_ << ' ' << tick << ' '
                << xy << ' ' << xyTicks << ' ' << zTicks;
        for (double value : target) command << ' ' << value;
        expectOk(command.str());
    }

    std::pair<bool, bool> confirmation(std::uint64_t tick) override {
        std::istringstream reply(exchange("CHECK " + std::to_string(move_) + ' ' + std::to_string(tick)));
        std::string tag;
        std::uint64_t id;
        bool xy, z;
        if (!(reply >> tag >> id >> xy >> z) || tag != "CONFIRMED" || id != move_ || !finished(reply))
            throw std::runtime_error("Stage returned an invalid move confirmation");
        return {xy, z};
    }

    void stop() override { expectOk("STOP"); }

private:
    Socket socket_;
    std::uint64_t move_{};
    std::string exchange(const std::string& command) {
        sendLine(socket_.fd, command);
        return readLine(socket_.fd);
    }
    void expectOk(const std::string& command) {
        const auto reply = exchange(command);
        if (reply != "OK") throw std::runtime_error("Stage rejected " + command + ": " + reply);
    }
};

class StageState {
public:
    std::atomic<unsigned> clients{};
    std::string request(int client, const std::string& line) {
        std::istringstream input(line);
        std::string command;
        input >> command;
        std::lock_guard<std::mutex> lock(mutex_);
        if (command == "POSITION" && finished(input)) {
            std::ostringstream reply;
            reply << std::setprecision(17) << "POSITION";
            for (const auto value : position_) reply << ' ' << value;
            reply << ' ' << moving();
            return reply.str();
        }
        if (command == "JOG") {
            std::array<double, 3> target;
            if (owner_ >= 0 || !readTarget(input, target)) return "ERROR jog unavailable";
            position_ = target;
            return "OK";
        }
        if (command == "CLAIM" && finished(input) && owner_ < 0) {
            owner_ = client;
            move_ = tick_ = 0;
            return "OK";
        }
        if (owner_ != client) return "ERROR scan ownership required";
        if (command == "STOP" && finished(input)) {
            xyDone_ = zDone_ = true;
            return "OK";
        }
        std::uint64_t id, tick;
        if (!(input >> id >> tick) || !id || tick < tick_ ||
            tick > std::numeric_limits<std::uint64_t>::max() / 2) return "ERROR invalid move or tick";
        if (command == "CHECK" && id == move_ && finished(input)) {
            tick_ = tick;
            if (!xyDone_ && tick >= xyAt_) {
                position_[0] = target_[0];
                position_[1] = target_[1];
                xyDone_ = true;
            }
            if (!zDone_ && tick >= zAt_) {
                position_[2] = target_[2];
                zDone_ = true;
            }
            return "CONFIRMED " + std::to_string(id) + ' ' + std::to_string(xyDone_) +
                   ' ' + std::to_string(zDone_);
        }
        if (command == "MOVE" && id > move_ && !moving()) {
            bool xy;
            std::uint64_t xyTicks, zTicks;
            std::array<double, 3> target;
            if (!(input >> xy >> xyTicks >> zTicks) ||
                xyTicks > 100'000'000 || zTicks > 100'000'000 ||
                !readTarget(input, target)) return "ERROR invalid target";
            target_ = target;
            move_ = id;
            tick_ = tick;
            xyAt_ = tick + xyTicks;
            zAt_ = tick + zTicks;
            xyDone_ = !xy;
            zDone_ = false;
            return "OK";
        }
        return "ERROR stale or invalid request";
    }

    void disconnect(int client) {
        std::lock_guard<std::mutex> lock(mutex_);
        if (owner_ == client) {
            owner_ = -1;
            xyDone_ = zDone_ = true;
        }
    }

private:
    std::mutex mutex_;
    int owner_ = -1;
    std::uint64_t tick_{}, move_{}, xyAt_{}, zAt_{};
    bool xyDone_ = true, zDone_ = true;
    std::array<double, 3> target_{}, position_{};
    bool moving() const { return !xyDone_ || !zDone_; }

    static bool readTarget(std::istringstream& input, std::array<double, 3>& target) {
        for (auto& value : target)
            if (!(input >> value) || !std::isfinite(value) || std::abs(value) > 1e12) return false;
        return finished(input);
    }
};

} // namespace

std::shared_ptr<Options::Stage> connectStage(unsigned port) {
    std::signal(SIGPIPE, SIG_IGN);
    return std::make_shared<RemoteStage>(port);
}

int serveStage(unsigned port) {
    std::signal(SIGPIPE, SIG_IGN);
    Socket server(socket(AF_INET, SOCK_STREAM, 0));
    const auto endpoint = address(port);
    int enabled = 1;
    if (setsockopt(server.fd, SOL_SOCKET, SO_REUSEADDR, &enabled, sizeof(enabled)) ||
        bind(server.fd, reinterpret_cast<const sockaddr*>(&endpoint), sizeof(endpoint)) ||
        listen(server.fd, 8))
        throw std::runtime_error("Cannot listen on the stage controller port");
    auto stage = std::make_shared<StageState>();
    std::cout << "SIMULATION stage listening on 127.0.0.1:" << port << std::endl;
    for (;;) {
        const auto client = accept(server.fd, nullptr, nullptr);
        if (client < 0 && errno == EINTR) continue;
        if (client < 0) throw std::runtime_error("Stage accept failed");
        if (stage->clients.fetch_add(1) >= 8) {
            --stage->clients;
            close(client);
            continue;
        }
        std::thread([stage, client] {
            Socket connection(client);
            try {
                for (;;) {
                    const auto line = readLine(client);
                    sendLine(client, stage->request(client, line));
                }
            } catch (const std::runtime_error&) {
                stage->disconnect(client);
            }
            --stage->clients;
        }).detach();
    }
}
} // namespace waypoint
