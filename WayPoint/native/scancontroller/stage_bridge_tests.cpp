#include "stage_link.hpp"
#include <chrono>
#include <iostream>
#include <thread>
int main(int argc,char** argv) {
    try {
        if (argc!=2) throw std::runtime_error("Expected stage port");
        const auto port=static_cast<unsigned>(std::stoul(argv[1]));
        bool rejected=false;
        try { waypoint::connectStage(port,"simulation"); } catch (const std::exception&) { rejected=true; }
        if (!rejected) throw std::runtime_error("Incorrect stage mode was accepted");
        rejected=false;
        try { waypoint::connectStage(port,"device-simulation","stale-coordinate-reference"); } catch (const std::exception&) { rejected=true; }
        if (!rejected) throw std::runtime_error("Incorrect coordinate reference was accepted");
        auto stage=waypoint::connectStage(port,"device-simulation");
        stage->setAttempt(0,1);
        stage->move(true,{1,2,3},0,0,0);
        const auto deadline=std::chrono::steady_clock::now()+std::chrono::seconds(10);
        for (std::uint64_t tick=0;;++tick) {
            const auto [xy,z]=stage->confirmation(tick);
            if (xy && z) break;
            if (std::chrono::steady_clock::now()>deadline) throw std::runtime_error("Stage confirmation timed out");
            std::this_thread::sleep_for(std::chrono::milliseconds(20));
        }
        stage->release();
        std::cout << "C++ stage link matched the independent simulated device owner\n";
    } catch (const std::exception& e) { std::cerr << e.what() << '\n'; return 1; }
}
