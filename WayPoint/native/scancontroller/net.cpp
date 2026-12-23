#include "net.hpp"
#include <cerrno>
#include <csignal>
#include <mutex>
#include <stdexcept>

namespace waypoint::net {
void initialize() {
    static std::once_flag once;
    std::call_once(once, [] {
#ifdef _WIN32
        WSADATA data{};
        if (WSAStartup(MAKEWORD(2, 2), &data)) throw std::runtime_error("WSAStartup failed");
#else
        std::signal(SIGPIPE, SIG_IGN);
#endif
    });
}
void close(Handle fd) {
    if (fd == invalid) return;
#ifdef _WIN32
    closesocket(fd);
#else
    ::close(fd);
#endif
}
Socket::Socket(Handle value) : fd(value) {
    if (fd == invalid) throw std::runtime_error("Socket creation failed");
}
sockaddr_in address(unsigned port) {
    if (!port || port > 65535) throw std::invalid_argument("Invalid loopback port");
    sockaddr_in result{};
    result.sin_family = AF_INET;
    result.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    result.sin_port = htons(static_cast<std::uint16_t>(port));
    return result;
}
void timeout(Handle fd, unsigned milliseconds) {
#ifdef _WIN32
    const DWORD value = milliseconds;
#else
    const timeval value{static_cast<long>(milliseconds / 1000), static_cast<long>(milliseconds % 1000 * 1000)};
#endif
    for (int option : {SO_RCVTIMEO, SO_SNDTIMEO})
        if (setsockopt(fd, SOL_SOCKET, option, reinterpret_cast<const char*>(&value), sizeof(value)))
            throw std::runtime_error("Cannot set socket timeout");
}
Handle listen(unsigned port) {
    initialize();
    const auto endpoint = address(port);
    const auto fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd == invalid) throw std::runtime_error("Socket creation failed");
    int exclusive = 1;
#ifdef _WIN32
    const int option = SO_EXCLUSIVEADDRUSE;
#else
    const int option = SO_REUSEADDR;
#endif
    if (setsockopt(fd, SOL_SOCKET, option, reinterpret_cast<const char*>(&exclusive), sizeof(exclusive)) ||
        bind(fd, reinterpret_cast<const sockaddr*>(&endpoint), sizeof(endpoint)) || ::listen(fd, 8)) {
        close(fd);
        throw std::runtime_error("Cannot listen on loopback port");
    }
    return fd;
}
Handle connect(unsigned port) {
    initialize();
    const auto endpoint = address(port);
    const auto fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd == invalid) throw std::runtime_error("Socket creation failed");
    try {
        timeout(fd, 2000);
        if (::connect(fd, reinterpret_cast<const sockaddr*>(&endpoint), sizeof(endpoint)))
            throw std::runtime_error("Cannot connect to stage controller");
    } catch (...) { close(fd); throw; }
    return fd;
}
bool interrupted() {
#ifdef _WIN32
    return WSAGetLastError() == WSAEINTR;
#else
    return errno == EINTR;
#endif
}
void sendLine(Handle fd, std::string line) {
    line += '\n';
    std::size_t sent = 0;
    while (sent < line.size()) {
        const auto count = send(fd, line.data() + sent, static_cast<int>(line.size() - sent), 0);
        if (count < 0 && interrupted()) continue;
        if (count <= 0) throw std::runtime_error("Socket write failed");
        sent += static_cast<std::size_t>(count);
    }
}
std::string readLine(Handle fd, std::size_t maximum) {
    std::string line;
    while (line.size() < maximum) {
        char ch;
        const auto count = recv(fd, &ch, 1, 0);
        if (count < 0 && interrupted()) continue;
        if (count <= 0) throw std::runtime_error("Connection closed or timed out");
        if (ch == '\n') return line;
        line += ch;
    }
    throw std::runtime_error("Control message is too long");
}
}
