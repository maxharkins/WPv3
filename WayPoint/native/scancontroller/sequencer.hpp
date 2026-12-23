#pragma once
#include "daq.hpp"
#include "simulation.hpp"

namespace waypoint {
// Runs against explicitly supplied adapters. Callers own stage authority and
// retain the validated job until this returns. This is not a hardware launch
// API: calibration/reference validation belongs to the caller.
struct ExecutionOptions {
    std::uint64_t run = 1, firstLayer = 0;
    unsigned firstAttempt = 1;
    std::size_t rampFrames = 100;
    std::function<Control()> control;
    // Injectable source-delay hook for simulator fault tests; leave empty in production.
    std::function<void(std::uint64_t,unsigned,std::uint64_t)> beforeBlock;
    Trace trace;
};
Summary execute(Job& job, Options::Stage& stage, DaqWriter& writer, const ExecutionOptions& options);
}
