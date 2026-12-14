#include "setcoveringsolver/instance_builder.hpp"
#include "setcoveringsolver/algorithms/greedy.hpp"
#include "setcoveringsolver/algorithms/local_search_row_weighting.hpp"
#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <map>
#include <random>
#include <stdexcept>
#include <unordered_map>
#include <vector>

using Cell = std::pair<int64_t,int64_t>;
struct Hash {
    size_t operator()(const Cell& p) const {
        auto h=std::hash<int64_t>{}(p.first);
        return h ^ (std::hash<int64_t>{}(p.second)+0x9e3779b9+(h<<6)+(h>>2));
    }
};
int main(int argc,char** argv) {
    try {
        if(argc!=3) throw std::runtime_error("Usage: wpstagecover input output");
        auto begin=std::chrono::steady_clock::now();
        std::ifstream in(argv[1]);
        double span,seconds; size_t n;
        if(!(in>>span>>seconds>>n) || !std::isfinite(span) || span<=0 ||
            !std::isfinite(seconds) || seconds<0 || n==0)
            throw std::runtime_error("Invalid input header");
        std::vector<std::array<double,4>> rectangles(n);
        double ox=INFINITY,oy=INFINITY;
        for(auto& r:rectangles) {
            for(auto& v:r) if(!(in>>v) || !std::isfinite(v)) throw std::runtime_error("Invalid rectangle");
            if(r[0]>=r[2] || r[1]>=r[3]) throw std::runtime_error("Empty rectangle");
            ox=std::min(ox,r[0]); oy=std::min(oy,r[1]);
        }
        // Occupied bins are complete area targets, never just sample points.
        // Each candidate covers exactly 4x4 bins with its exclusive FOV core.
        const double step=span/4;
        if(step==0) throw std::runtime_error("Core size too small for binning");
        std::unordered_map<Cell,int64_t,Hash> targets;
        for(const auto& r:rectangles) {
            double ax=std::floor((r[0]-ox)/step), bx=std::ceil((r[2]-ox)/step)-1;
            double ay=std::floor((r[1]-oy)/step), by=std::ceil((r[3]-oy)/step)-1;
            if(std::max({ax,bx,ay,by})>1e12 || (bx-ax+1)*(by-ay+1)>2000000)
                throw std::runtime_error("Coverage extent too large for bin resolution");
            for(int64_t y=ay;y<=by;++y) for(int64_t x=ax;x<=bx;++x) {
                targets.emplace(Cell{x,y},targets.size());
                if(targets.size()>2000000) throw std::runtime_error("More than two million occupied bins");
            }
        }
        // Sorted keys give reproducible candidate and target IDs.
        std::vector<Cell> cells;
        for(const auto& t:targets) cells.push_back(t.first);
        std::sort(cells.begin(),cells.end());
        std::unordered_map<Cell,int64_t,Hash> candidates;
        std::vector<Cell> positions;
        std::vector<std::pair<int64_t,int64_t>> arcs;
        for(size_t e=0;e<cells.size();++e) {
            const auto& c=cells[e];
            for(int dy=0;dy<4;++dy) for(int dx=0;dx<4;++dx) {
                Cell key{c.first-dx,c.second-dy};
                auto [it,added]=candidates.emplace(key,positions.size());
                if(added) positions.push_back(key);
                arcs.emplace_back(it->second,e);
            }
        }
        setcoveringsolver::InstanceBuilder builder;
        builder.add_elements(cells.size()); builder.add_sets(positions.size()); builder.set_unicost();
        for(const auto& a:arcs) builder.add_arc(a.first,a.second);
        auto instance=builder.build();
        setcoveringsolver::Parameters gp;
        gp.verbosity_level=0; gp.reduction_parameters.reduce=false;
        auto greedy=setcoveringsolver::greedy(instance,nullptr,gp);
        auto solution=greedy.solution;
        if(seconds>0) {
            setcoveringsolver::LocalSearchRowWeightingParameters lp;
            lp.verbosity_level=0; lp.reduction_parameters.reduce=false;
            lp.maximum_number_of_iterations=10000;
            lp.maximum_number_of_iterations_without_improvement=1000;
            lp.timer.set_time_limit(seconds);
            std::mt19937_64 rng(0);
            auto improved=setcoveringsolver::local_search_row_weighting(instance,&solution,rng,lp);
            if(improved.solution.feasible() && improved.solution.cost()<solution.cost()) solution=improved.solution;
        }
        if(!solution.feasible()) throw std::runtime_error("Solver returned incomplete coverage");
        // Keep a guaranteed regular-grid cover if the heuristic used more fields.
        std::map<Cell,bool> baseline;
        for(const auto& c:cells) baseline[{c.first/4,c.second/4}]=true;
        std::vector<Cell> chosen;
        if(baseline.size()<size_t(solution.number_of_sets())) {
            for(const auto& b:baseline) chosen.emplace_back(b.first.first*4,b.first.second*4);
        } else {
            for(auto s:solution.sets()) chosen.push_back(positions[s]);
        }
        // Independent discrete coverage check, including the grid fallback.
        std::unordered_map<Cell,bool,Hash> covered;
        for(const auto& c:chosen) for(int y=0;y<4;++y) for(int x=0;x<4;++x)
            covered[{c.first+x,c.second+y}]=true;
        for(const auto& c:cells) if(!covered.count(c)) throw std::runtime_error("Uncovered target bin");
        auto elapsed=std::chrono::duration<double>(std::chrono::steady_clock::now()-begin).count();
        std::ofstream out(argv[2]);
        out<<std::setprecision(17)<<chosen.size()<<" "<<positions.size()<<" "<<cells.size()<<" "<<elapsed<<"\n";
        for(const auto& c:chosen) out<<ox+(c.first+2)*step<<" "<<oy+(c.second+2)*step<<"\n";
        if(!out) throw std::runtime_error("Cannot write output");
    } catch(const std::exception& e) { std::cerr<<e.what()<<"\n"; return 1; }
}
