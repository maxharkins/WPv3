#pragma once
#include <cmath>
#include <cstdint>
#include <iomanip>
#include <sstream>
#include <stdexcept>
#include <string>
#include <vector>

namespace wp {
inline std::string jsonQuote(const std::string& s) {
    std::ostringstream o; o << '"';
    for (unsigned char c : s) {
        switch (c) {
        case '"': o << "\\\""; break;
        case '\\': o << "\\\\"; break;
        case '\n': o << "\\n"; break;
        case '\r': o << "\\r"; break;
        case '\t': o << "\\t"; break;
        default:
            if (c < 32 || c >= 127) o << "\\u00" << std::hex << std::setw(2) << std::setfill('0') << int(c) << std::dec;
            else o << c;
        }
    }
    o << '"'; return o.str();
}
inline std::string number(double n) {
    if (!std::isfinite(n)) return "null";
    std::ostringstream o; o << std::setprecision(15) << n; return o.str();
}
inline double numeric(const std::string& s) {
    size_t used = 0; double n = std::stod(s, &used);
    if (used != s.size() || !std::isfinite(n)) throw std::runtime_error("Invalid finite number");
    return n;
}
inline std::vector<std::string> words(const std::string& s) {
    std::istringstream in(s); std::vector<std::string> result; std::string word;
    while (in >> word) result.push_back(word);
    return result;
}
inline std::vector<std::string> split(const std::string& s, char delim) {
    std::vector<std::string> r; std::istringstream in(s); std::string item;
    while (std::getline(in, item, delim)) r.push_back(item);
    return r;
}
// Both serial and TCP can split/coalesce frames at arbitrary byte boundaries.
class Framer {
    std::string buffer_; char delimiter_; size_t maximum_;
public:
    Framer(char delimiter, size_t maximum) : delimiter_(delimiter), maximum_(maximum) {}
    void clear() { buffer_.clear(); }
    std::vector<std::string> feed(const std::string& bytes) {
        std::vector<std::string> lines;
        for (char c : bytes) {
            if (c == delimiter_) {
                if (!buffer_.empty() && buffer_.back() == '\r') buffer_.pop_back();
                if (!buffer_.empty()) lines.push_back(buffer_);
                buffer_.clear();
            } else {
                if (c == '\n' && delimiter_ == '\r' && buffer_.empty()) continue;
                if (static_cast<unsigned char>(c) < 32 && c != '\t') throw std::runtime_error("Unexpected control byte");
                buffer_ += c;
                if (buffer_.size() > maximum_) throw std::runtime_error("Frame too long");
            }
        }
        return lines;
    }
};
struct Command {
    std::string session, id, op, mode;
    double x = 0, y = 0, settle = 100;
};
inline Command parseCommand(const std::string& line) {
    auto w = words(line);
    if (w.size() < 4 || w[0] != "WP1") throw std::runtime_error("Expected WP1 session request_id operation");
    Command c; c.session = w[1]; c.id = w[2]; c.op = w[3];
    if (c.session.size() > 80 || c.id.size() > 15 || c.id.empty()) throw std::runtime_error("Invalid session or request ID");
    for (char b : c.id) if (b < '0' || b > '9') throw std::runtime_error("Request ID must be a positive decimal integer");
    if (numeric(c.id) < 1) throw std::runtime_error("Request ID must be positive");
    if (c.op == "MOVE") {
        if (w.size() != 8 || (w[4] != "ABS" && w[4] != "REL")) throw std::runtime_error("MOVE requires ABS|REL x_um y_um settle_ms");
        c.mode = w[4]; c.x = numeric(w[5]); c.y = numeric(w[6]); c.settle = numeric(w[7]);
        if (std::abs(c.x) > 1e8 || std::abs(c.y) > 1e8 || c.settle < 0 || c.settle > 10000) throw std::runtime_error("Move arguments out of range");
    } else if (c.op == "ACK" && w.size() == 5) {
        c.x = numeric(w[4]);
        if (c.x < 1 || c.x != std::floor(c.x)) throw std::runtime_error("Invalid state sequence acknowledgment");
    } else if ((c.op == "STOP" || c.op == "PING" || c.op == "SNAPSHOT") && w.size() == 4) {
    } else throw std::runtime_error("Unknown operation or unexpected arguments");
    return c;
}
}
