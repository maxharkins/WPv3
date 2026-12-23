#include "daq.hpp"
#include <cmath>
#include <stdexcept>

namespace waypoint {
DaqOutput::DaqOutput(std::unique_ptr<DaqBackend> backend) : backend_(std::move(backend)), owner_(std::this_thread::get_id()) {
    if (!backend_) throw std::invalid_argument("Missing DAQ backend");
}
DaqOutput::~DaqOutput() {
    // Destruction cannot establish a verified stop. A healthy caller must use
    // stopAfterBlank first. Failed/crashed output remains a commissioning fault.
    if (armed_) backend_->emergencyMinimum();
}
void DaqOutput::owner() const {
    if (owner_ != std::this_thread::get_id()) throw std::runtime_error("DAQ tasks belong to the output thread");
}
[[noreturn]] void DaqOutput::fault(const std::string& message) {
    permitted_ = false;
    faulted_ = true;
    backend_->emergencyMinimum();
    throw std::runtime_error(message);
}
void DaqOutput::arm(const DaqConfiguration& config) {
    owner();
    if (armed_ || faulted_) throw std::runtime_error("DAQ cannot be rearmed after an unresolved fault");
    if (!std::isfinite(config.rate) || config.rate <= 0 || config.rate > config.machine.rateLimit ||
        !config.maximumWriteFrames || config.maximumWriteFrames > 1048576 ||
        !config.blankGuardFrames || config.blankGuardFrames > 1048576 ||
        !config.clockTimeoutMilliseconds || config.clockTimeoutMilliseconds > 5000 ||
        config.measuredOutputLagFrames >= config.bufferFrames/4 ||
        config.bufferFrames < 2 * config.maximumWriteFrames || config.bufferFrames > 16777216)
        throw std::runtime_error("Invalid DAQ buffer or rate settings");
    config_ = config;
    xyCommitted_ = beamCommitted_ = lastEdges_ = lastPlayed_ = lastExposureEnd_ = 0;
    permission_ = {}; permitted_ = false;
    try { backend_->arm(config); armed_ = true; }
    catch (const std::exception& error) { fault(error.what()); }
}
void DaqOutput::release(AttemptID attempt) {
    owner();
    if (!armed_ || faulted_ || !attempt.run || !attempt.attempt) throw std::runtime_error("Invalid DAQ release");
    if (permitted_) throw std::runtime_error("Revoke the current attempt before replacing its permission");
    if (attempt.run < permission_.run || (attempt.run == permission_.run &&
        (attempt.layer < permission_.layer || (attempt.layer == permission_.layer && attempt.attempt <= permission_.attempt))))
        throw std::runtime_error("Stale DAQ attempt release");
    if (lastExposureEnd_ && lastPlayed_ < lastExposureEnd_ + config_.blankGuardFrames)
        throw std::runtime_error("Previous attempt's blank guard has not played");
    permission_ = attempt;
    permitted_ = true;
}
void DaqOutput::revoke() { owner(); permitted_ = false; }
std::uint64_t DaqOutput::write(const Frame* frames, std::size_t count, AttemptID attempt) {
    owner();
    if (!armed_ || faulted_ || !frames || !count || count > config_.maximumWriteFrames)
        throw std::runtime_error("Invalid DAQ block");
    bool exposure = false;
    std::size_t lastExposed = 0;
    for (std::size_t i=0; i<count; ++i) {
        const auto& frame = frames[i];
        const auto& m = config_.machine;
        if (!std::isfinite(frame.galvo.x) || !std::isfinite(frame.galvo.y) || !std::isfinite(frame.beam) ||
            frame.galvo.x < m.galvo[0].minimum || frame.galvo.x > m.galvo[0].maximum ||
            frame.galvo.y < m.galvo[1].minimum || frame.galvo.y > m.galvo[1].maximum ||
            frame.beam != (frame.exposure ? m.beamExposure : m.beamMinimum))
            throw std::runtime_error("Uncalibrated DAQ sample");
        if (frame.exposure) { exposure = true; lastExposed = i+1; }
    }
    if (exposure && (!permitted_ || !(attempt == permission_)))
        throw std::runtime_error("Exposure block lacks matching attempt permission");
    try {
        backend_->checkHealthy();
        const auto counts = backend_->write(frames, count);
        xyCommitted_ += counts.first;
        beamCommitted_ += counts.second;
        if (counts.first != count || counts.second != count || xyCommitted_ != beamCommitted_)
            fault("Partial or asymmetric DAQ write; output is uncertain; do not retry this block");
        if (exposure) lastExposureEnd_ = xyCommitted_ - count + lastExposed;
        return xyCommitted_;
    } catch (const std::exception& error) { if (faulted_) throw; fault(error.what()); }
}
void DaqOutput::start() {
    owner();
    if (!armed_ || running_ || faulted_ || !xyCommitted_) throw std::runtime_error("DAQ must be prefilled before start");
    try { backend_->start(); running_ = true; lastClockAt_ = std::chrono::steady_clock::now(); }
    catch (const std::exception& error) { fault(error.what()); }
}
std::uint64_t DaqOutput::played() {
    owner();
    if (!running_ || faulted_) throw std::runtime_error("DAQ is not running");
    try {
        backend_->checkHealthy();
        const auto edges = backend_->clockEdges();
        if (edges < lastEdges_) fault("DAQ clock witness lost its reference");
        const auto now=std::chrono::steady_clock::now();
        if (edges>lastEdges_) lastClockAt_=now;
        if (now-lastClockAt_ > std::chrono::milliseconds(config_.clockTimeoutMilliseconds))
            fault("DAQ clock witness stopped advancing");
        lastEdges_ = edges;
        const auto output = edges > config_.measuredOutputLagFrames ? edges-config_.measuredOutputLagFrames : 0;
        if (output > xyCommitted_ || xyCommitted_ != beamCommitted_) fault("DAQ clock passed committed output");
        if (output < lastPlayed_) fault("DAQ playback position moved backwards");
        lastPlayed_ = output;
        return output;
    } catch (const std::exception& error) { if (faulted_) throw; fault(error.what()); }
}
bool DaqOutput::reached(std::uint64_t boundary) {
    owner();
    if (!boundary || boundary > xyCommitted_) throw std::runtime_error("Invalid playback boundary");
    return played() >= boundary;
}
bool DaqOutput::minimumReached(std::uint64_t boundary) {
    owner();
    if (boundary < lastExposureEnd_ + config_.blankGuardFrames || boundary > xyCommitted_)
        throw std::runtime_error("Boundary lacks a calibrated minimum-power guard");
    return reached(boundary);
}
void DaqOutput::stopAfterBlank(std::uint64_t boundary) {
    owner();
    permitted_ = false;
    // Future minimum-only holds may be truncated when stopping the clock.
    if (!minimumReached(boundary))
        throw std::runtime_error("Minimum-power tail has not physically played");
    try { backend_->stop(); running_ = armed_ = false; }
    catch (const std::exception& error) { fault(error.what()); }
}
#ifndef WP_ENABLE_NIDAQMX
std::unique_ptr<DaqBackend> makeNidaqBackend() {
    throw std::runtime_error("Rebuild with WP_ENABLE_NIDAQMX to include the NI adapter");
}
#endif
}
