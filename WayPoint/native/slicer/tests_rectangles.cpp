#include "volume.hpp"
#include <stdexcept>
#include <iostream>
struct Example : wp::VolumeBackend {
    const char* name() const override {return "fixture";}
    std::vector<wp::VoxelRun> rowRuns(uint64_t y,uint64_t) override {
        return y<3?std::vector<wp::VoxelRun>{{1,3},{3,5},{7,10}}:std::vector<wp::VoxelRun>{{1,5}};
    }
};
int main() {
    try {
        Example volume;wp::Grid grid{12,5,1,{0,0,0},1,1};unsigned layers=0;
        wp::extractRectangles(volume,grid,[&](uint64_t z,const std::vector<wp::Rectangle>& r){
            if(z!=0||r.size()!=2||r[0].x!=1||r[0].y!=0||r[0].width!=4||r[0].height!=5||
               r[1].x!=7||r[1].y!=0||r[1].width!=3||r[1].height!=3)
                throw std::runtime_error("Rectangle merging changed coverage");
            ++layers;
        });
        if(layers!=1)throw std::runtime_error("Missing layer");
        std::cout<<"Shared rectangle-merger test passed\n";return 0;
    }catch(const std::exception& e){std::cerr<<e.what()<<'\n';return 1;}
}
