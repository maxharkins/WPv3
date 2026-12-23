#include "daq.hpp"
#include <algorithm>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <deque>
#include <mutex>
#include <stdexcept>

namespace waypoint {
struct DaqWriter::Impl {
    DaqConfiguration config;
    Factory factory;
    const std::size_t capacity;
    std::mutex mutex;
    std::condition_variable wake;
    struct Command { enum Type { Release, Position, Blank, Stop } type; AttemptID attempt{}; Point target{}; std::size_t ramp{}, settle{}; };
    std::deque<Command> commands;
    std::deque<std::shared_ptr<const DaqBlock>> blocks;
    std::deque<DaqNotice> notices;
    std::atomic<bool> terminate{false}, done{false};
    std::atomic<bool> revoked{true}, stopRequested{false};
    std::thread thread;
    Impl(DaqConfiguration c, Factory f, std::size_t n) : config(std::move(c)), factory(std::move(f)), capacity(n) {
        if (!capacity || capacity>4096 || !factory || config.maximumWriteFrames>1048576 ||
            capacity*config.maximumWriteFrames*sizeof(Frame)>3ULL*1024*1024*1024)
            throw std::invalid_argument("Invalid DAQ writer queue or memory budget");
        thread=std::thread([this]{run();});
    }
    ~Impl() { terminate=true; wake.notify_all(); thread.join(); }
    void command(Command c) {
        std::lock_guard<std::mutex> lock(mutex);
        if (done || commands.size()>=16) throw std::runtime_error("DAQ writer command queue unavailable");
        if (c.type==Command::Release && (revoked || stopRequested))
            throw std::runtime_error("Late DAQ release rejected after revocation or before verified readiness");
        if (c.type!=Command::Release) revoked=true;
        if (c.type==Command::Stop) stopRequested=true;
        commands.push_back(c); wake.notify_all();
    }
    void emit(DaqNotice n) {
        std::lock_guard<std::mutex> lock(mutex);
        if (notices.size()>=128) throw std::runtime_error("DAQ notice consumer stopped draining its bounded queue");
        notices.push_back(std::move(n));
    }
    void run() {
        try {
            DaqOutput output(factory());
            output.arm(config);
            const std::size_t reserve=config.bufferFrames/2;
            std::vector<Frame> hold(config.maximumWriteFrames, Frame{{0,0},config.machine.beamMinimum,false});
            AttemptID attempt{};
            std::uint64_t expected=0, layerBoundary=0, blankBoundary=0;
            std::size_t offset=0, guardRemaining=0;
            std::uint64_t positionBoundary=0;
            std::size_t rampTotal=0, rampDone=0, settleRemaining=0;
            Point rampFrom{}, rampTo{};
            bool permitted=false, exposed=false, stopping=false;
            std::shared_ptr<const DaqBlock> current;
            while (output.committed()<reserve) {
                const auto n=std::min<std::size_t>(hold.size(),reserve-output.committed());
                output.write(hold.data(),n,{});
            }
            output.start();
            revoked=false;
            emit({DaqNotice::Armed,{},{},"Minimum-power output armed"});
            while (!terminate) {
                std::deque<Command> pending;
                {
                    std::lock_guard<std::mutex> lock(mutex);
                    pending.swap(commands);
                }
                for (const auto& c:pending) {
                    if (c.type==Command::Release) {
                        if (stopping || blankBoundary || guardRemaining || layerBoundary || positionBoundary || rampTotal || settleRemaining)
                            throw std::runtime_error("Release arrived before a physical boundary was resolved");
                        output.release(c.attempt); attempt=c.attempt;
                        permitted=true; exposed=false; expected=0;
                    } else if (c.type==Command::Position) {
                        if (stopping || permitted || blankBoundary || guardRemaining || layerBoundary || positionBoundary || rampTotal || settleRemaining)
                            throw std::runtime_error("Galvo positioning requires blank idle output");
                        rampFrom=hold.front().galvo; rampTo=c.target;
                        rampTotal=c.ramp; rampDone=0; settleRemaining=c.settle;
                    } else {
                        output.revoke(); permitted=false; current.reset(); offset=0;
                        rampTotal=settleRemaining=0; positionBoundary=0;
                        // Preserve a fully submitted layer's end marker while
                        // draining pause/cancel; it may still finish physically.
                        blankBoundary=0;
                        guardRemaining=config.blankGuardFrames;
                        if (c.type==Command::Stop) stopping=true;
                        std::lock_guard<std::mutex> lock(mutex);
                        blocks.clear();
                    }
                }
                const auto played=output.played();
                if (layerBoundary && played>=layerBoundary) {
                    if (!output.minimumReached(layerBoundary)) throw std::runtime_error("Unqualified layer end");
                    const auto completedBoundary=layerBoundary;
                    layerBoundary=0; revoked=stopping || blankBoundary || guardRemaining;
                    emit({DaqNotice::LayerCompleted,attempt,completedBoundary,{}});
                }
                if (blankBoundary && played>=blankBoundary) {
                    if (!output.minimumReached(blankBoundary)) throw std::runtime_error("Unqualified blank end");
                    if (stopping) {
                        output.stopAfterBlank(blankBoundary);
                        emit({DaqNotice::Stopped,attempt,blankBoundary,{}});
                        done=true; return;
                    }
                    revoked=false;
                    emit({DaqNotice::BlankReached,attempt,blankBoundary,{}}); blankBoundary=0;
                }
                if (positionBoundary && played>=positionBoundary) {
                    const auto boundary=positionBoundary; positionBoundary=0;
                    revoked=false;
                    emit({DaqNotice::GalvosSettled,attempt,boundary,{}});
                }
                const auto backlog=output.committed()-played;
                if (backlog<reserve) {
                    auto count=std::min<std::size_t>(hold.size(),reserve-backlog);
                    if (!current && permitted) {
                        std::lock_guard<std::mutex> lock(mutex);
                        if (!blocks.empty() && blocks.front()->attempt==attempt) {
                            current=blocks.front(); blocks.pop_front(); offset=0;
                            if (current->firstSample!=expected) throw std::runtime_error("Noncontiguous DAQ block sequence");
                        }
                    }
                    if (current && revoked) {
                        output.revoke(); permitted=false; current.reset(); offset=0;
                    }
                    if (!current && rampTotal) {
                        count=std::min(count,rampTotal-rampDone);
                        for (std::size_t i=0;i<count;++i) {
                            const double fraction=static_cast<double>(rampDone+i+1)/rampTotal;
                            hold[i].galvo={rampFrom.x+(rampTo.x-rampFrom.x)*fraction,
                                           rampFrom.y+(rampTo.y-rampFrom.y)*fraction};
                        }
                        output.write(hold.data(),count,{});
                        rampDone+=count;
                        if (rampDone==rampTotal) {
                            rampTotal=0;
                            for (auto& frame:hold) frame.galvo=rampTo;
                        }
                    } else if (!current && settleRemaining) {
                        count=std::min(count,settleRemaining);
                        const auto end=output.write(hold.data(),count,{});
                        settleRemaining-=count;
                        if (!settleRemaining) positionBoundary=end;
                    } else if (current) {
                        count=std::min(count,current->frames.size()-offset);
                        const auto end=output.write(current->frames.data()+offset,count,attempt);
                        for (std::size_t i=0;i<count;++i) exposed=exposed||current->frames[offset+i].exposure;
                        const auto& last=current->frames[offset+count-1];
                        for (auto& frame:hold) frame.galvo=last.galvo;
                        offset+=count; expected+=count;
                        if (offset==current->frames.size()) {
                            if (current->last) {
                                layerBoundary=end; output.revoke(); permitted=false; revoked=true;
                            }
                            current.reset(); offset=0;
                        }
                    } else {
                        if (permitted && exposed) {
                            // This controlled shortage keeps healthy tasks
                            // clocking minimum. Driver underruns fault instead.
                            output.revoke(); permitted=false; revoked=true; guardRemaining=config.blankGuardFrames;
                            emit({DaqNotice::Shortage,attempt,output.committed(),"Prepared queue missed refill; restart the full layer after verified blank"});
                            std::lock_guard<std::mutex> lock(mutex); blocks.clear();
                        }
                        if (guardRemaining) count=std::min(count,guardRemaining);
                        const auto end=output.write(hold.data(),count,{});
                        if (guardRemaining) {
                            guardRemaining-=count;
                            if (!guardRemaining) blankBoundary=end;
                        }
                    }
                }
                // Disk, stage and UI work never execute on this thread.
                std::unique_lock<std::mutex> lock(mutex);
                wake.wait_for(lock,std::chrono::milliseconds(1),[&]{return terminate || !commands.empty();});
            }
            throw std::runtime_error("DAQ writer terminated without a verified blank stop");
        } catch (const std::exception& error) {
            std::lock_guard<std::mutex> lock(mutex);
            notices.clear();
            notices.push_back({DaqNotice::Fault,{},{},error.what()});
            blocks.clear(); done=true;
        }
    }
};
DaqWriter::DaqWriter(DaqConfiguration c,Factory f,std::size_t n) : impl_(std::make_unique<Impl>(std::move(c),std::move(f),n)) {}
DaqWriter::~DaqWriter()=default;
std::size_t DaqWriter::maximumBlockFrames() const { return impl_->config.maximumWriteFrames; }
bool DaqWriter::enqueue(std::shared_ptr<const DaqBlock> block) {
    if (!block || block->frames.empty() || block->frames.size()>impl_->config.maximumWriteFrames)
        throw std::invalid_argument("Invalid prepared DAQ block");
    std::lock_guard<std::mutex> lock(impl_->mutex);
    if (impl_->done || impl_->blocks.size()>=impl_->capacity) return false;
    impl_->blocks.push_back(std::move(block)); impl_->wake.notify_all(); return true;
}
void DaqWriter::discardPrepared() {
    std::lock_guard<std::mutex> lock(impl_->mutex);
    impl_->blocks.clear();
}
void DaqWriter::release(AttemptID a) { impl_->command({Impl::Command::Release,a}); }
void DaqWriter::position(Point target,std::size_t rampFrames,std::size_t settleFrames) {
    if (!rampFrames || !settleFrames || rampFrames>10000000 || settleFrames>10000000)
        throw std::invalid_argument("Invalid galvo positioning duration");
    Impl::Command c{Impl::Command::Position}; c.target=target; c.ramp=rampFrames; c.settle=settleFrames;
    impl_->command(c);
}
void DaqWriter::blank() { impl_->command({Impl::Command::Blank,{}}); }
void DaqWriter::stop() { impl_->command({Impl::Command::Stop,{}}); }
bool DaqWriter::notice(DaqNotice& result) {
    std::lock_guard<std::mutex> lock(impl_->mutex);
    if (impl_->notices.empty()) return false;
    result=std::move(impl_->notices.front()); impl_->notices.pop_front(); return true;
}
}
