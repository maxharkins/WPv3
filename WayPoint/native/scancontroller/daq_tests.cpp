#include "daq.hpp"
#include <iostream>
#include <stdexcept>
#include <thread>
#include <chrono>
using namespace waypoint;
namespace {
void check(bool ok, const char* message) { if (!ok) throw std::runtime_error(message); }
template<class F> void rejects(F f) {
    bool rejected=false;
    try { f(); } catch (const std::runtime_error&) { rejected=true; }
    check(rejected,"Unqualified output operation was accepted");
}
struct Fake : DaqBackend {
    std::uint64_t edges{};
    bool shortBeam{}, unhealthy{}, stopped{}, minimum{};
    unsigned writes{};
    void arm(const DaqConfiguration&) override {}
    std::pair<std::size_t,std::size_t> write(const Frame*,std::size_t n) override { ++writes; return {n,shortBeam?n-1:n}; }
    void start() override {}
    std::uint64_t clockEdges() override { return edges; }
    void checkHealthy() override { if (unhealthy) throw std::runtime_error("Injected task failure"); }
    void stop() override { stopped=true; }
    void emergencyMinimum() noexcept override { minimum=true; }
};
struct Clocked final : Fake {
    std::uint64_t accepted{};
    std::pair<std::size_t,std::size_t> write(const Frame* frames,std::size_t n) override {
        accepted+=n; return Fake::write(frames,n);
    }
    std::uint64_t clockEdges() override {
        edges=std::min(accepted+2,edges+4);
        return edges;
    }
};
DaqConfiguration configuration() {
    DaqConfiguration c;
    c.machine=Machine::simulated(); c.rate=100000; c.measuredOutputLagFrames=2; c.blankGuardFrames=2;
    return c;
}
}
int main() {
    try {
        auto backend=std::make_unique<Fake>(); auto* fake=backend.get();
        DaqOutput output(std::move(backend)); output.arm(configuration());
        const Frame blank{{0,0},0,false}, powered{{0,0},1,true};
        AttemptID a{1,0,1}, b{1,0,2};
        output.write(&blank,1,a); output.start();
        rejects([&]{output.write(&powered,1,a);});
        output.release(a);
        rejects([&]{output.write(&powered,1,b);});
        const auto end=output.write(&powered,1,a);
        check(end==2 && !output.reached(end),"Accepted writes were treated as physical playback");
        output.revoke();
        rejects([&]{output.write(&powered,1,a);});
        output.write(&blank,1,a); const auto guard=output.write(&blank,1,a);
        fake->edges=guard+1;
        check(!output.reached(guard),"Measured output lag was ignored");
        rejects([&]{output.stopAfterBlank(guard);});
        rejects([&]{output.release(b);});
        fake->edges=guard+2;
        check(output.reached(guard),"Physical boundary was not recognized");
        rejects([&]{output.release(a);});
        output.release(b); output.revoke();
        bool foreignRejected=false;
        std::thread foreign([&]{try { output.revoke(); } catch (const std::runtime_error&) { foreignRejected=true; }});
        foreign.join();
        check(foreignRejected,"A second thread acquired output tasks");
        output.stopAfterBlank(guard);
        check(fake->stopped && !fake->minimum,"Verified stop used the uncertain emergency path");

        // Equal voltages retain the exposure mask and attempt/blank-tail rules.
        {
            auto zeroConfig=configuration(); zeroConfig.machine.beamExposure=0;
            auto zeroBackend=std::make_unique<Fake>(); auto* zeroDevice=zeroBackend.get();
            DaqOutput zero(std::move(zeroBackend)); zero.arm(zeroConfig);
            const Frame zeroExposure{{0,0},0,true};
            zero.write(&blank,1,a); zero.start();
            rejects([&]{zero.write(&zeroExposure,1,a);});
            zero.release(a); zero.write(&zeroExposure,1,a); zero.revoke();
            rejects([&]{zero.write(&zeroExposure,1,a);});
            zero.write(&blank,1,a); const auto zeroGuard=zero.write(&blank,1,a);
            rejects([&]{zero.stopAfterBlank(zeroGuard);});
            zeroDevice->edges=zeroGuard+zeroConfig.measuredOutputLagFrames;
            zero.stopAfterBlank(zeroGuard);
            check(zeroDevice->stopped,"Zero-power output did not stop after its guard");
        }

        for (int fault=0;fault<4;++fault) {
            auto failed=std::make_unique<Fake>(); auto* device=failed.get();
            auto limits=configuration(); limits.clockTimeoutMilliseconds=1;
            DaqOutput uncertain(std::move(failed)); uncertain.arm(limits);
            uncertain.write(&blank,1,a); uncertain.start();
            if (fault==0) { device->shortBeam=true; rejects([&]{uncertain.write(&blank,1,a);}); }
            if (fault==1) { device->unhealthy=true; rejects([&]{uncertain.played();}); }
            if (fault==2) { device->edges=100; rejects([&]{uncertain.played();}); }
            if (fault==3) {
                std::this_thread::sleep_for(std::chrono::milliseconds(3));
                rejects([&]{uncertain.played();});
            }
            check(uncertain.faulted() && device->minimum,"Uncertain output did not latch a fault");
            rejects([&]{uncertain.release(b);});
            rejects([&]{uncertain.arm(configuration());});
        }
        auto config=configuration(); config.maximumWriteFrames=8; config.bufferFrames=32;
        DaqWriter writer(config,[]{return std::make_unique<Clocked>();},2);
        const auto await=[&](DaqNotice::Type type) {
            const auto end=std::chrono::steady_clock::now()+std::chrono::seconds(2);
            DaqNotice notice;
            while (std::chrono::steady_clock::now()<end) {
                while (writer.notice(notice)) {
                    if (notice.type==DaqNotice::Fault) throw std::runtime_error(notice.detail);
                    if (notice.type==type) return;
                }
                std::this_thread::sleep_for(std::chrono::milliseconds(1));
            }
            throw std::runtime_error("Output thread notice timed out");
        };
        await(DaqNotice::Armed);
        writer.position({.5,-.25},12,4);
        await(DaqNotice::GalvosSettled);
        auto block=std::make_shared<DaqBlock>(); block->attempt=a; block->last=true;
        block->frames={powered,blank,blank,blank};
        check(writer.enqueue(block),"Threaded output queue rejected a bounded block");
        writer.release(a);
        await(DaqNotice::LayerCompleted);
        writer.stop(); rejects([&]{writer.release(b);}); await(DaqNotice::Stopped);
        std::cout << "DAQ permission, physical boundaries, thread ownership and uncertain-write checks passed\n";
    } catch (const std::exception& error) { std::cerr << error.what() << '\n'; return 1; }
}
