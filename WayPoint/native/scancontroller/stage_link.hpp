#pragma once

#include "simulation.hpp"

namespace waypoint {
std::shared_ptr<Options::Stage> connectStage(unsigned port);
int serveStage(unsigned port);
}
