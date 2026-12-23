#pragma once

#include <cstdint>
#include <string>
#ifdef _WIN32
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <winsock2.h>
#include <ws2tcpip.h>
#else
#include <arpa/inet.h>
#include <sys/socket.h>
#include <unistd.h>
#endif

namespace waypoint::net {
#ifdef _WIN32
using Handle = SOCKET;
constexpr Handle invalid = INVALID_SOCKET;
#else
using Handle = int;
constexpr Handle invalid = -1;
#endif
void initialize();
void close(Handle socket);
void timeout(Handle socket, unsigned milliseconds);
Handle listen(unsigned port);
Handle connect(unsigned port);
void sendLine(Handle socket, std::string line);
std::string readLine(Handle socket, std::size_t maximum = 4096);
struct Socket {
    Handle fd = invalid;
    explicit Socket(Handle value);
    Socket(const Socket&) = delete;
    ~Socket() { close(fd); }
};
}
