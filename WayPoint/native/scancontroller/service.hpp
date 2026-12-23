#pragma once
#include "daq.hpp"
namespace waypoint {
struct HardwareServiceConfiguration {
    DaqConfiguration daq;
    std::string stageReference;
    std::size_t rampFrames = 0, queuedBlocks = 0;
};
HardwareServiceConfiguration loadHardwareServiceConfiguration(const std::filesystem::path& path);
int serveScan(unsigned port, unsigned stagePort, unsigned clockHz, bool integrated = false,
              const HardwareServiceConfiguration* hardware = nullptr);
}
