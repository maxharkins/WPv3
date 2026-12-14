#include "slicer.hpp"
#include <cmath>
#include <iostream>
#include <limits>
#include <stdexcept>
using namespace wp;
void require(bool ok,const char* message){if(!ok)throw std::runtime_error(message);}
int main() {
    try {
        auto mesh=makeMesh({{{{-2,-3,-4},{2,-3,-4},{-2,3,4}}}});
        Config config;config.xy=.5;config.dz=2;
        auto grid=makeGrid(mesh,config);
        require(grid.nx==8&&grid.ny==12&&grid.nz==4,"Incorrect grid dimensions");
        require(grid.origin.x==-2&&grid.origin.y==-3&&grid.origin.z==-4,"Origin changed");
        bool rejected=false;config.xy=0;
        try{makeGrid(mesh,config);}catch(...){rejected=true;}
        require(rejected,"Zero spacing accepted");
        config.xy=std::numeric_limits<double>::infinity();rejected=false;
        try{makeGrid(mesh,config);}catch(...){rejected=true;}
        require(rejected,"Infinite spacing accepted");
        rejected=false;try{makeMesh({});}catch(...){rejected=true;}
        require(rejected,"Empty mesh accepted");
        std::cout<<"Shared geometry and grid tests passed\n";
        return 0;
    }catch(const std::exception& e){std::cerr<<e.what()<<'\n';return 1;}
}
