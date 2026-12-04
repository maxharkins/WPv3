#pragma once
#include "protocol.hpp"
#include <algorithm>
#include <chrono>
#include <deque>
#include <functional>
#include <limits>
#include <optional>
#include <utility>

namespace wp {
struct Link {
    virtual ~Link() = default;
    virtual void open() = 0;
    virtual void close() = 0;
    virtual void write(const std::string&) = 0;
    virtual std::string read() = 0;
};
struct Options {
    bool motion = false;
    double pollMs = 200, serialTimeoutMs = 400, moveTimeoutMs = 30000;
    double toleranceUm = 2, radiusUm = 0;
    std::optional<std::pair<double,double>> anchor;
};
struct Transaction {
    std::string command, kind, response;
    double sent = 0, lastByte = 0;
};
struct Move {
    Command command;
    double x = 0, y = 0, accepted = 0, dispatched = 0;
    double ack = -1, idleSince = -1, wrongSince = -1;
    int idleSamples = 0;
    bool arrived = false, stopping = false;
};

// All hardware state is owned by this class on one event-loop thread.
// No MATLAB, network send, plotting, or blocking serial read occurs here.
class Core {
    Link& link_; Options options_; std::function<void(const std::string&)> emit_;
    std::function<std::string()> newSession_;
    Framer serialFrames_{'\r', 4096};
    std::deque<Transaction> pending_;
    std::deque<std::string> init_;
    std::optional<Move> move_;
    std::optional<Command> stop_;
    std::string stage_, identity_, serial_, version_, session_, error_;
    std::string completedId_;
    bool opened_ = false, connected_ = false, motionReady_ = false;
    bool valid_ = false, clientPresent_ = false, stopAck_ = false;
    int comp_ = -1, encoders_ = -1, servo_ = -1, moving_ = -1, limits_ = -1;
    double resolution_ = 0, scale_ = 0, microsteps_ = 0;
    double x_ = 0, y_ = 0, positionAt_ = -1, statusAt_ = -1, limitsAt_ = -1;
    double now_ = 0, nextConnect_ = 0, nextPoll_ = 0, lastPublish_ = -1000, quietUntil_ = 0;
    double heartbeatAt_ = 0, lastPositionAt_ = -1, lastInterval_ = 0;
    int pollPhase_ = 0;
    uint64_t sequence_ = 0, outline_ = 0;
    double lastId_ = 0, lastSerialMs_ = 0, lastAckMs_ = 0, completionMs_ = 0, dispatchWaitMs_ = 0;

    void event(const std::string& id, const std::string& phase, const std::string& detail = "") {
        if ((phase=="rejected" || phase=="unknown") && !detail.empty()) error_=detail;
        emit_("{\"v\":1,\"type\":\"event\",\"session\":" + jsonQuote(session_) +
              ",\"id\":" + jsonQuote(id) + ",\"phase\":" + jsonQuote(phase) +
              ",\"detail\":" + jsonQuote(detail) + ",\"service_ms\":" + number(now_) + "}\n");
    }
    void issue(const std::string& command, const std::string& kind) {
        // One normal transaction, plus an interrupting stop, is the hard limit.
        if (pending_.size() >= 2) throw std::runtime_error("Serial transaction queue overflow");
        link_.write(command + "\r");
        pending_.push_back({command, kind, "", now_, now_});
    }
    void invalidate(const std::string& reason) {
        if (move_) event(move_->command.id, "unknown", reason);
        if (stop_) event(stop_->id, "unknown", reason);
        move_.reset(); stop_.reset(); stopAck_ = false;
        // Best effort controlled stop only for an uncertain in-flight command.
        // Reconnection itself NEVER writes any motion/stop/home/zero command.
        pending_.clear(); init_.clear(); serialFrames_.clear();
        link_.close(); opened_ = false; connected_ = false; valid_ = false;
        motionReady_ = false; moving_ = -1; limits_ = -1;
        error_ = reason; nextConnect_ = now_ + 1000;
        publish();
    }
    void fail(const std::string& reason) {
        if (move_ && opened_) { try { link_.write("I\r"); } catch (...) {} }
        invalidate(reason);
    }
    void initialise() {
        session_ = newSession_(); lastId_ = 0;
        completedId_.clear(); lastTarget_="null";
        identity_.clear(); stage_.clear(); serial_.clear(); version_.clear();
        comp_ = -1; encoders_ = -1; servo_ = -1; resolution_ = 0; scale_ = 0; microsteps_ = 0;
        positionAt_ = -1; statusAt_ = -1; limitsAt_ = -1; pollPhase_ = 0;
        init_ = {"COMP", "DATE", "SERIAL", "VERSION", "STAGE", "RES,s", "SS", "ENCODER", "SERVO"};
        quietUntil_ = now_+200; // Drain late bytes before a fresh configuration handshake.
        error_ = "Inspecting controller configuration";
    }
    static int integer(const std::string& s, int low, int high) {
        double n = numeric(s);
        if (n != std::floor(n) || n < low || n > high) throw std::runtime_error("Invalid controller integer: " + s);
        return static_cast<int>(n);
    }
    void configuration(const Transaction& t) {
        const auto& s = t.response;
        if (s.rfind("E", 0) == 0) throw std::runtime_error("Configuration query " + t.command + ": " + s);
        if (t.command == "COMP") comp_ = integer(s, 0, 1);
        else if (t.command == "DATE") identity_ = s;
        else if (t.command == "SERIAL") serial_ = s;
        else if (t.command == "VERSION") version_ = s;
        else if (t.command == "STAGE") {
            stage_ = s;
            const std::string key = "MICROSTEPS/MICRON = ";
            auto p = s.find(key);
            if (p != std::string::npos) microsteps_ = numeric(s.substr(p+key.size(), s.find('\n',p)-p-key.size()));
        } else if (t.command == "RES,s") resolution_ = numeric(s);
        else if (t.command == "SS") scale_ = numeric(s);
        else if (t.command == "ENCODER") encoders_ = integer(s,0,15);
        else if (t.command == "SERVO") servo_ = integer(s,0,15);
    }
    void finishTransaction(Transaction t) {
        lastSerialMs_ = now_ - t.sent;
        if (t.kind == "config") { configuration(t); return; }
        if (t.response.rfind("E",0) == 0) throw std::runtime_error(t.command + ": " + t.response);
        if (t.kind == "move") {
            if (t.response != "R") throw std::runtime_error("Unexpected move acknowledgment: " + t.response);
            if (move_) {
                move_->ack = now_; lastAckMs_ = now_ - t.sent;
                event(move_->command.id, move_->stopping ? "stopping" : "moving");
            }
        } else if (t.kind == "stop") {
            if (t.response != "R") throw std::runtime_error("Unexpected stop acknowledgment");
            stopAck_ = true;
        } else if (t.kind == "position") {
            auto parts = split(t.response, ',');
            if (parts.size() != 2) throw std::runtime_error("Invalid XY position reply");
            double x = numeric(parts[0])*resolution_, y = numeric(parts[1])*resolution_;
            if (std::abs(x) > 1e8 || std::abs(y) > 1e8) throw std::runtime_error("Implausible position reply");
            if (moving_ == 0 && (x != x_ || y != y_)) ++outline_;
            x_ = x; y_ = y; positionAt_ = now_;
            if (lastPositionAt_ >= 0) lastInterval_ = now_ - lastPositionAt_;
            lastPositionAt_ = now_;
        } else if (t.kind == "status") {
            int next = integer(t.response,0,3);
            if (moving_ != 0 && next == 0) ++outline_;
            moving_ = next; statusAt_ = now_;
        } else if (t.kind == "limits") {
            size_t used = 0; unsigned long n = std::stoul(t.response, &used, 16);
            if (used != t.response.size() || n > 255) throw std::runtime_error("Invalid limits reply");
            limits_ = static_cast<int>(n); limitsAt_ = now_;
        }
        valid_ = positionAt_ >= 0 && statusAt_ >= 0 && now_-positionAt_ < 300 && now_-statusAt_ < 300;
    }
    void consume(const std::string& bytes) {
        if (!bytes.empty() && !pending_.empty()) pending_.front().lastByte = now_;
        for (const auto& line : serialFrames_.feed(bytes)) {
            if (pending_.empty()) throw std::runtime_error("Unsolicited serial response; session invalidated");
            auto& t = pending_.front();
            if (t.command == "STAGE" && t.kind == "config") {
                if (line != "END") {
                    if (t.response.size()+line.size() > 16000) throw std::runtime_error("STAGE reply too long");
                    if (!t.response.empty()) t.response += '\n';
                    t.response += line; continue;
                }
            } else if (t.command == "DATE" && t.kind == "config") {
                if (t.response.size()+line.size() > 4096) throw std::runtime_error("DATE reply too long");
                if (!t.response.empty()) t.response += '\n';
                t.response += line; continue; // Quiet-gap terminated; no query issued until drained.
            } else t.response = line;
            Transaction finished = t; pending_.pop_front(); finishTransaction(std::move(finished));
        }
    }
    void sendStop(const Command& c) {
        if (stop_) { event(c.id,"rejected","Stop already pending"); return; }
        if (!opened_ || !connected_ || comp_ != 0) { event(c.id,"rejected","Standard-mode connection required"); return; }
        stop_ = c; stopAck_ = false;
        if (move_) {
            if (move_->dispatched < 0) { event(move_->command.id,"stopped","Cancelled before dispatch"); move_.reset(); }
            else { move_->stopping = true; move_->idleSamples = 0; move_->idleSince = -1; event(move_->command.id,"stopping"); }
        }
        issue("I","stop"); // Never waits for polling response or the poll deadline.
        event(c.id,"accepted");
    }
    void evaluateMove() {
        if (stop_ && stopAck_ && valid_ && moving_ == 0 && statusAt_ >= pendingStopSent_) {
            if (move_) { event(move_->command.id,"stopped"); move_.reset(); }
            event(stop_->id,"stopped"); stop_.reset(); ++outline_;
        }
        if (!move_ || move_->dispatched < 0 || move_->stopping || move_->ack < 0) return;
        auto& m = *move_;
        if (now_-m.dispatched > options_.moveTimeoutMs) { fail("Movement timeout; outcome unknown"); return; }
        if (!valid_ || positionAt_ < m.ack || statusAt_ < m.ack) return;
        if (limits_ > 0) { fail("Hardware limit active during move"); return; }
        if (options_.radiusUm > 0 && options_.anchor && (std::abs(x_-options_.anchor->first) > options_.radiusUm || std::abs(y_-options_.anchor->second) > options_.radiusUm)) {
            fail("Reported position outside software bounds"); return;
        }
        bool at = std::abs(x_-m.x) <= options_.toleranceUm && std::abs(y_-m.y) <= options_.toleranceUm;
        if (moving_ == 0 && at) {
            m.wrongSince = -1;
            if (m.idleSince < 0) m.idleSince = now_;
            ++m.idleSamples;
            if (!m.arrived) { m.arrived = true; event(m.command.id,"settling"); }
            if (m.idleSamples >= 2 && now_-m.idleSince >= m.command.settle) {
                completionMs_ = now_-m.dispatched; completedId_=m.command.id; event(m.command.id,"completed"); move_.reset(); ++outline_;
            }
        } else {
            m.idleSamples = 0; m.idleSince = -1; m.arrived = false;
            if (moving_ == 0 && !at) {
                if (m.wrongSince < 0) m.wrongSince = now_;
                if (now_-m.wrongSince > 1000) { fail("Idle away from target; movement interrupted or failed"); return; }
            } else m.wrongSince = -1;
        }
    }
    double pendingStopSent_ = 0;
public:
    Core(Link& link, Options options, std::function<void(const std::string&)> emit,
         std::function<std::string()> newSession)
        : link_(link), options_(std::move(options)), emit_(std::move(emit)), newSession_(std::move(newSession)) { session_=newSession_(); }
    const std::string& session() const { return session_; }
    bool connected() const { return connected_; }
    bool moving() const { return move_.has_value(); }
    bool servicingController() const { return clientPresent_ || opened_; }
    void client(bool present, double now) {
        now_ = now; clientPresent_ = present; heartbeatAt_ = now; lastId_ = 0;
        if (!present && move_ && !stop_) {
            Command c; c.id = "0"; c.op = "STOP";
            try { pendingStopSent_ = now_; sendStop(c); } catch (const std::exception& e) { fail(e.what()); }
        }
    }
    void command(const Command& c, double now) {
        now_ = now;
        if (c.session != session_ || session_.empty()) { event(c.id,"rejected","Session changed; refresh state, never replay"); return; }
        double id = numeric(c.id);
        if (id <= lastId_) { event(c.id,"rejected","Duplicate or out-of-order request ID; never replayed"); return; }
        lastId_ = id; heartbeatAt_ = now;
        try {
            if (c.op == "ACK") return;
            if (c.op == "PING" || c.op == "SNAPSHOT") { publish(); return; }
            if (c.op == "STOP") { pendingStopSent_ = now_; sendStop(c); return; }
            if (!options_.motion || !motionReady_) { event(c.id,"rejected","Motion disabled or unverified configuration"); return; }
            if (!connected_ || !valid_ || now_-positionAt_ > 300 || now_-statusAt_ > 300 || now_-limitsAt_ > 1000) { event(c.id,"rejected","State stale or unknown"); return; }
            if (move_ || stop_ || moving_ != 0) { event(c.id,"rejected","Stage busy"); return; }
            if (limits_ != 0) { event(c.id,"rejected","Hardware limit active"); return; }
            Move m; m.command = c; m.accepted = now_; m.dispatched = -1;
            m.x = std::round((c.mode == "ABS" ? c.x : x_+c.x)/resolution_)*resolution_;
            m.y = std::round((c.mode == "ABS" ? c.y : y_+c.y)/resolution_)*resolution_;
            if (options_.radiusUm > 0 && (!options_.anchor || std::abs(m.x-options_.anchor->first) > options_.radiusUm-10 || std::abs(m.y-options_.anchor->second) > options_.radiusUm-10)) {
                event(c.id,"rejected","Target outside software bounds (10 um boundary margin)"); return;
            }
            move_ = m; error_.clear(); event(c.id,"accepted"); publish();
        } catch (const std::exception& e) { fail(e.what()); }
    }
    void tick(double now) {
        now_ = now;
        try {
            if (!clientPresent_ && !move_ && !stop_) {
                if (opened_) {
                    invalidate("Waiting for XY client");
                    nextConnect_ = now_;
                }
                return;
            }
            if (!opened_) {
                if (now_ < nextConnect_) { if (now_-lastPublish_ >= 250) publish(); return; }
                link_.open(); opened_ = true; initialise();
            }
            auto bytes = link_.read();
            if (now_ < quietUntil_) {
                if (!bytes.empty()) quietUntil_ = now_+200;
                if (now_-lastPublish_ >= 50) publish();
                return;
            }
            consume(bytes);
            if (!pending_.empty()) {
                auto& t = pending_.front();
                if (t.command == "DATE" && !t.response.empty() && now_-t.lastByte >= 120) {
                    Transaction done = t; pending_.pop_front(); finishTransaction(std::move(done));
                } else if (now_-t.sent > (t.kind == "config" ? 1500 : options_.serialTimeoutMs)) {
                    throw std::runtime_error("Serial timeout: " + t.command);
                }
            }
            if (clientPresent_ && move_ && now_-heartbeatAt_ > 3000 && !stop_) {
                Command c; c.id = "0"; pendingStopSent_ = now_; sendStop(c);
                error_ = "Client heartbeat lost; movement stopped";
            }
            if (stop_ && now_-pendingStopSent_ > options_.moveTimeoutMs) throw std::runtime_error("Stop confirmation timeout; motion unknown");
            if (pending_.empty()) {
                if (!init_.empty()) {
                    std::string q = init_.front(); init_.pop_front(); issue(q,"config");
                } else if (!connected_) {
                    if (resolution_ <= 0 || resolution_ > 100 || microsteps_ <= 0 || std::abs(scale_-microsteps_*resolution_) > 0.001) throw std::runtime_error("Unverified stage units/resolution/scale");
                    connected_ = true; motionReady_ = comp_ == 0; error_ = motionReady_ ? "" : "Compatibility mode: monitoring only; standard mode required for motion";
                    nextPoll_ = now_; pollPhase_ = 0;
                } else if (move_ && move_->dispatched < 0) {
                    // Resolve relative requests at dispatch against fresh controller state.
                    if (now_-move_->accepted > 500 || !valid_ || moving_ != 0) {
                        event(move_->command.id,"rejected","Dispatch state became stale or busy"); move_.reset();
                    } else {
                        auto& m = *move_; m.dispatched = now_; dispatchWaitMs_ = now_-m.accepted;
                        // Absolute dispatch avoids joystick/sample races in relative target calculation.
                        issue("G,"+number(std::round(m.x/resolution_))+","+number(std::round(m.y/resolution_)),"move");
                        event(m.command.id,"dispatched"); nextPoll_ = now_; pollPhase_ = 0;
                    }
                } else if (now_ >= nextPoll_ || pollPhase_ != 0 || stop_) {
                    if (pollPhase_ == 0) { issue("PS","position"); pollPhase_ = 1; nextPoll_ = now_+options_.pollMs; }
                    else if (pollPhase_ == 1) { issue("$,S","status"); pollPhase_ = 2; }
                    else {
                        // Completion is evaluated only once per paired fresh position/status sample.
                        evaluateMove(); pollPhase_ = 0;
                        if (connected_ && (now_-limitsAt_ >= 250 || limitsAt_ < 0)) issue("LMT","limits");
                    }
                }
            }
            if (positionAt_ >= 0 && now_-positionAt_ > 300) valid_ = false;
            if (options_.radiusUm > 0 && connected_ && !options_.anchor && valid_ && moving_ == 0) options_.anchor = std::make_pair(x_,y_);
            if (now_-lastPublish_ >= 50) publish();
        } catch (const std::exception& e) { fail(e.what()); }
    }
    void shutdown(double now) { now_ = now; if (move_ && opened_) { try { link_.write("I\r"); } catch (...) {} } invalidate("Service stopped"); }
    void publish() {
        lastPublish_ = now_; ++sequence_;
        bool fresh = connected_ && valid_ && now_-positionAt_ <= 300 && now_-statusAt_ <= 300;
        std::string target = move_ ? "["+number(move_->x)+","+number(move_->y)+"]" : lastTarget_;
        if (move_) lastTarget_ = target;
        std::string bounds = "null";
        if (options_.radiusUm > 0 && options_.anchor) bounds = "["+number(options_.anchor->first-options_.radiusUm)+","+number(options_.anchor->first+options_.radiusUm)+","+number(options_.anchor->second-options_.radiusUm)+","+number(options_.anchor->second+options_.radiusUm)+"]";
        emit_("{\"v\":1,\"type\":\"state\",\"session\":"+jsonQuote(session_)+",\"sequence\":"+std::to_string(sequence_)+
            ",\"service_ms\":"+number(now_)+",\"utc_ms\":"+number(std::chrono::duration<double,std::milli>(std::chrono::system_clock::now().time_since_epoch()).count())+",\"connected\":"+(connected_?"true":"false")+
            ",\"valid\":"+(fresh?"true":"false")+",\"motion_enabled\":"+(options_.motion&&motionReady_?"true":"false")+
            ",\"reported_xy_um\":"+(positionAt_>=0?"["+number(x_)+","+number(y_)+"]":"null")+
            ",\"position_age_ms\":"+(positionAt_>=0?number(now_-positionAt_):"null")+
            ",\"status_age_ms\":"+(statusAt_>=0?number(now_-statusAt_):"null")+
            ",\"target_xy_um\":"+target+",\"moving\":"+(fresh? (moving_?"true":"false"):"null")+
            ",\"active_id\":"+jsonQuote(move_?move_->command.id:"")+",\"completed_id\":"+jsonQuote(completedId_)+",\"outline_revision\":"+std::to_string(outline_)+
            ",\"limit_bits\":"+(limits_>=0?std::to_string(limits_):"null")+",\"software_bounds_um\":"+bounds+
            ",\"error\":"+jsonQuote(error_)+",\"config\":{\"identity\":"+jsonQuote(identity_)+",\"serial\":"+jsonQuote(serial_)+
            ",\"version\":"+jsonQuote(version_)+",\"stage\":"+jsonQuote(stage_)+",\"protocol_mode\":"+std::to_string(comp_)+
            ",\"resolution_um\":"+number(resolution_)+",\"scale\":"+number(scale_)+",\"encoder_bits\":"+std::to_string(encoders_)+
            ",\"servo_bits\":"+std::to_string(servo_)+"},\"metrics\":{\"last_serial_ms\":"+number(lastSerialMs_)+
            ",\"last_move_ack_ms\":"+number(lastAckMs_)+",\"position_interval_ms\":"+number(lastInterval_)+
            ",\"last_dispatch_wait_ms\":"+number(dispatchWaitMs_)+",\"last_move_completion_ms\":"+number(completionMs_)+"}}\n");
    }
private:
    std::string lastTarget_ = "null";
};
}
