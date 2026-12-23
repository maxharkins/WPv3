#pragma once
#include <cstdint>
#include <map>
#include <string>

namespace waypoint {
// Deliberately small control schema: strings, unsigned integers and booleans.
// Geometry and waveform data never travel over this channel.
struct JsonValue { enum Kind { String, Number, Boolean } kind; std::string text; };
using ControlMessage = std::map<std::string, JsonValue>;
ControlMessage parseControl(const std::string& json);
std::string jsonString(const std::string& text);
std::string stringField(const ControlMessage& message, const std::string& key);
std::uint64_t numberField(const ControlMessage& message, const std::string& key);
double realField(const ControlMessage& message, const std::string& key);
bool boolField(const ControlMessage& message, const std::string& key);
}
