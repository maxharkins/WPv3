#include "volume.hpp"
#include <algorithm>
#include <map>
#include <stdexcept>
namespace wp {
void extractRectangles(VolumeBackend& volume,const Grid& g,const RectangleSink& sink) {
    using Run=std::pair<uint64_t,uint64_t>;
    for(uint64_t z=0;z<g.nz;++z) {
        std::map<Run,Rectangle> previous;
        std::vector<Rectangle> result;
        for(uint64_t y=0;y<g.ny;++y) {
            auto raw=volume.rowRuns(y,z);
            std::vector<VoxelRun> runs;
            uint64_t previousEnd=0;
            for(auto run:raw) {
                if(run.first>=run.second||run.second>g.nx||run.first<previousEnd)
                    throw std::runtime_error("Backend returned invalid/overlapping row runs");
                previousEnd=run.second;
                if(!runs.empty()&&runs.back().second==run.first)runs.back().second=run.second;
                else runs.push_back(run);
            }
            std::map<Run,Rectangle> next;
            for(auto run:runs) {
                auto found=previous.find(run);
                if(found!=previous.end()){auto rect=found->second;++rect.height;next.emplace(run,rect);previous.erase(found);}
                else next.emplace(run,Rectangle{run.first,y,run.second-run.first,1});
            }
            for(auto& item:previous)result.push_back(item.second);
            previous.swap(next);
        }
        for(auto& item:previous)result.push_back(item.second);
        std::sort(result.begin(),result.end(),[](auto a,auto b){return std::make_tuple(a.y,a.x,a.width,a.height)<std::make_tuple(b.y,b.x,b.width,b.height);});
        sink(z,result);
    }
}
}
