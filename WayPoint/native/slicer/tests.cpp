#include "slicer.hpp"
#include <cmath>
#include <iostream>
#include <stdexcept>
using namespace wp;
static void require(bool ok,const char* msg){if(!ok)throw std::runtime_error(msg);}
static std::vector<std::array<Vec3,3>> box(double lo,double hi) {
    Vec3 v[]={{lo,lo,lo},{hi,lo,lo},{hi,hi,lo},{lo,hi,lo},{lo,lo,hi},{hi,lo,hi},{hi,hi,hi},{lo,hi,hi}};
    int f[][3]={{0,2,1},{0,3,2},{4,5,6},{4,6,7},{0,1,5},{0,5,4},{1,2,6},{1,6,5},{2,3,7},{2,7,6},{3,0,4},{3,4,7}};
    std::vector<std::array<Vec3,3>> result;for(auto& t:f)result.push_back({v[t[0]],v[t[1]],v[t[2]]});return result;
}
static void testShape(const Mesh& m,Config c,const std::function<bool(double,double,double)>& inside) {
    auto g=makeGrid(m,c);std::vector<unsigned> coverage(size_t(g.nx*g.ny*g.nz),0);
    jobs(m,g,c,[&](const Job& j){
        auto words=sliceCPU(m,g,j);
        for(uint32_t k=0;k<j.layers;++k)for(uint32_t y=0;y<j.height;++y)for(uint32_t x=0;x<j.width;++x) {
            uint64_t gx=j.x+x,gy=j.y+y,gz=j.z+k;
            bool bit=(words[size_t((uint64_t(k)*j.height+y)*j.wordsPerRow()+x/32)]>>(x%32))&1;
            if(bit!=inside(g.origin.x+(double(gx)+.5)*g.xy,g.origin.y+(double(gy)+.5)*g.xy,g.origin.z+(double(gz)+.5)*g.dz)) {
                std::cerr<<"Mismatch at "<<gx<<","<<gy<<","<<gz<<" bit="<<bit<<" tile="<<c.tile<<" spacing="<<g.xy<<","<<g.dz<<"\n";
                throw std::runtime_error("Analytic occupancy mismatch");
            }
            ++coverage[size_t((gz*g.ny+gy)*g.nx+gx)];
        }
        if(j.width%32)for(uint32_t k=0;k<j.layers;++k)for(uint32_t y=0;y<j.height;++y)
            require((words[size_t((uint64_t(k)*j.height+y)*j.wordsPerRow()+j.wordsPerRow()-1)]>>(j.width%32))==0,"Padding bits are nonzero");
    });
    for(auto n:coverage)require(n==1,"Tile coverage is incomplete or duplicated");
}
int main() {
    try {
        for(uint32_t tile:{1u,3u,32u,37u,4096u}) {
            Config c;c.xy=.5;c.dz=.5;c.tile=tile;c.batch=3;
            testShape(makeMesh(box(0,4)),c,[](double,double,double){return true;});
            auto shell=box(0,4),hole=box(1,3);shell.insert(shell.end(),hole.begin(),hole.end());
            testShape(makeMesh(shell),c,[](double x,double y,double z){return !(x>1&&x<3&&y>1&&y<3&&z>1&&z<3);});
            std::vector<std::array<Vec3,3>> tetra={{{{0,0,0},{4,0,0},{0,4,0}}},{{{0,0,0},{0,0,4},{4,0,0}}},{{{0,0,0},{0,4,0},{0,0,4}}},{{{4,0,0},{0,0,4},{0,4,0}}}};
            testShape(makeMesh(tetra),c,[](double x,double y,double z){return x+y+z<4;});
        }
        Config c;c.xy=.1;c.dz=.3;c.tile=33;c.batch=4;
        testShape(makeMesh(box(-2,2)),c,[](double x,double y,double z){return x<2&&y<2&&z<2;});
        auto f=box(0,4);for(auto& t:f)for(auto& p:t){p.x+=1000000;p.y-=1000000;p.z+=1000000;}
        c.xy=.5;c.dz=.5;testShape(makeMesh(f),c,[](double,double,double){return true;});
        bool rejected=false;try{checkedMul(UINT64_MAX,2);}catch(...){rejected=true;}require(rejected,"Overflow accepted");
        rejected=false;c.xy=0;try{makeGrid(makeMesh(box(0,4)),c);}catch(...){rejected=true;}require(rejected,"Zero resolution accepted");
        std::cout<<"CPU analytic geometry, cavities, tiling, padding, and validation tests passed\n";
        return 0;
    }catch(const std::exception& e){std::cerr<<e.what()<<'\n';return 1;}
}
