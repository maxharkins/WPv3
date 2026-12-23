#include "control_json.hpp"
#include <charconv>
#include <cstdint>
#include <cmath>
#include <stdexcept>

namespace waypoint {
namespace {
class Parser {
    const std::string& s;
    std::size_t i = 0;
    [[noreturn]] void fail() const { throw std::runtime_error("Invalid control JSON"); }
    void space() { while (i < s.size() && (s[i]==' ' || s[i]=='\t' || s[i]=='\r' || s[i]=='\n')) ++i; }
    bool take(char ch) { space(); if (i < s.size() && s[i] == ch) { ++i; return true; } return false; }
    unsigned hex() {
        unsigned value = 0;
        for (int n=0; n<4; ++n) {
            if (i == s.size()) fail();
            const auto c = s[i++];
            const int d = c >= '0' && c <= '9' ? c-'0' : c >= 'a' && c <= 'f' ? c-'a'+10 : c >= 'A' && c <= 'F' ? c-'A'+10 : -1;
            if (d < 0) fail();
            value = value * 16 + d;
        }
        return value;
    }
    void utf8(std::string& out, unsigned cp) {
        if (cp < 0x80) out += static_cast<char>(cp);
        else if (cp < 0x800) { out += static_cast<char>(0xc0 | cp>>6); out += static_cast<char>(0x80 | (cp&63)); }
        else if (cp < 0x10000) { out += static_cast<char>(0xe0 | cp>>12); out += static_cast<char>(0x80 | ((cp>>6)&63)); out += static_cast<char>(0x80 | (cp&63)); }
        else { out += static_cast<char>(0xf0 | cp>>18); out += static_cast<char>(0x80 | ((cp>>12)&63)); out += static_cast<char>(0x80 | ((cp>>6)&63)); out += static_cast<char>(0x80 | (cp&63)); }
    }
    std::string string() {
        if (!take('"')) fail();
        std::string out;
        while (i < s.size()) {
            auto c = s[i++];
            if (c == '"') return out;
            if (static_cast<unsigned char>(c) < 32) fail();
            if (c != '\\') { out += c; continue; }
            if (i == s.size()) fail();
            c = s[i++];
            switch (c) {
            case '"': case '\\': case '/': out += c; break;
            case 'b': out += '\b'; break; case 'f': out += '\f'; break;
            case 'n': out += '\n'; break; case 'r': out += '\r'; break; case 't': out += '\t'; break;
            case 'u': {
                unsigned cp = hex();
                if (cp >= 0xd800 && cp <= 0xdbff) {
                    if (i+2 > s.size() || s[i++] != '\\' || s[i++] != 'u') fail();
                    const unsigned low = hex();
                    if (low < 0xdc00 || low > 0xdfff) fail();
                    cp = 0x10000 + ((cp-0xd800)<<10) + low-0xdc00;
                } else if (cp >= 0xdc00 && cp <= 0xdfff) fail();
                if (!cp) fail();
                utf8(out, cp); break;
            }
            default: fail();
            }
        }
        fail();
    }
    JsonValue value() {
        space();
        if (i == s.size()) fail();
        if (s[i] == '"') return {JsonValue::String, string()};
        const auto begin = i;
        if (s.compare(i,4,"true")==0) { i+=4; return {JsonValue::Boolean,"true"}; }
        if (s.compare(i,5,"false")==0) { i+=5; return {JsonValue::Boolean,"false"}; }
        if (s[i] == '-') ++i;
        const auto integer = i;
        while (i < s.size() && s[i] >= '0' && s[i] <= '9') ++i;
        if (i == integer || (i-integer > 1 && s[integer]=='0')) fail();
        if (i < s.size() && s[i] == '.') {
            const auto decimal = ++i;
            while (i < s.size() && s[i] >= '0' && s[i] <= '9') ++i;
            if (i == decimal) fail();
        }
        if (i < s.size() && (s[i]=='e' || s[i]=='E')) {
            ++i;
            if (i < s.size() && (s[i]=='+' || s[i]=='-')) ++i;
            const auto exponent = i;
            while (i < s.size() && s[i] >= '0' && s[i] <= '9') ++i;
            if (i == exponent) fail();
        }
        auto text = s.substr(begin,i-begin);
        double n;
        if (std::from_chars(text.data(),text.data()+text.size(),n).ec != std::errc{} || !std::isfinite(n)) fail();
        return {JsonValue::Number,text};
    }
public:
    explicit Parser(const std::string& input) : s(input) {}
    ControlMessage parse() {
        if (s.size() > 4096 || !take('{')) fail();
        ControlMessage out;
        if (!take('}')) {
            do {
                auto key = string();
                if (key.empty() || key.size() > 64 || !take(':')) fail();
                if (!out.emplace(key,value()).second || out.size() > 20) fail();
            } while (take(','));
            if (!take('}')) fail();
        }
        space();
        if (i != s.size()) fail();
        return out;
    }
};
}
ControlMessage parseControl(const std::string& text) { return Parser(text).parse(); }
std::string jsonString(const std::string& text) {
    const char* hex = "0123456789abcdef";
    std::string result = "\"";
    for (unsigned char c : text) {
        if (c == '"' || c == '\\') { result += '\\'; result += c; }
        else if (c < 32) { result += "\\u00"; result += hex[c>>4]; result += hex[c&15]; }
        else result += c;
    }
    return result + '"';
}
std::string stringField(const ControlMessage& m, const std::string& key) {
    const auto it=m.find(key);
    if (it==m.end() || it->second.kind!=JsonValue::String) throw std::runtime_error("Missing string field: " + key);
    return it->second.text;
}
std::uint64_t numberField(const ControlMessage& m, const std::string& key) {
    const auto it=m.find(key);
    if (it==m.end() || it->second.kind!=JsonValue::Number) throw std::runtime_error("Missing integer field: " + key);
    std::uint64_t n{};
    const auto& text=it->second.text;
    const auto parsed=std::from_chars(text.data(),text.data()+text.size(),n);
    if (parsed.ec != std::errc{} || parsed.ptr != text.data()+text.size()) throw std::runtime_error("Expected unsigned integer: " + key);
    return n;
}
double realField(const ControlMessage& m, const std::string& key) {
    const auto it=m.find(key);
    if (it==m.end() || it->second.kind!=JsonValue::Number) throw std::runtime_error("Missing numeric field: " + key);
    double n{};
    const auto& text=it->second.text;
    const auto parsed=std::from_chars(text.data(),text.data()+text.size(),n);
    if (parsed.ec != std::errc{} || parsed.ptr != text.data()+text.size() || !std::isfinite(n)) throw std::runtime_error("Invalid number: " + key);
    return n;
}
bool boolField(const ControlMessage& m, const std::string& key) {
    const auto it=m.find(key);
    if (it==m.end() || it->second.kind!=JsonValue::Boolean) throw std::runtime_error("Missing boolean: " + key);
    return it->second.text=="true";
}
}
