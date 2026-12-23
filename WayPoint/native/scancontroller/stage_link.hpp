#pragma once

#include "simulation.hpp"
#include <string>

namespace waypoint {
std::shared_ptr<Options::Stage> connectStage(unsigned port);
std::shared_ptr<Options::Stage> connectStage(unsigned port, const std::string& requiredMode);
std::shared_ptr<Options::Stage> connectStage(unsigned port, const std::string& requiredMode, const std::string& reference);
int serveStage(unsigned port);
}
