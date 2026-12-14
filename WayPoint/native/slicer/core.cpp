#include "slicer.hpp"
#include <algorithm>
#include <cmath>
#include <cstring>
#include <fstream>
#include <limits>
#include <numeric>
#include <stdexcept>
namespace wp {
uint64_t checkedMul(uint64_t a,uint64_t b) {
    if(b && a>std::numeric_limits<uint64_t>::max()/b) throw std::runtime_error("Size exceeds uint64 range");
    return a*b;
}
static uint32_t u32(const unsigned char* p) {
    return uint32_t(p[0]) | uint32_t(p[1])<<8 | uint32_t(p[2])<<16 | uint32_t(p[3])<<24;
}
static float f32(const unsigned char* p) { uint32_t n=u32(p);float f;std::memcpy(&f,&n,4);return f; }
Mesh makeMesh(std::vector<std::array<Vec3,3>> faces) {
    if(faces.empty() || faces.size()>UINT32_MAX) throw std::runtime_error("STL has no triangles or too many triangles");
    Mesh m; m.lo={INFINITY,INFINITY,INFINITY};m.hi={-INFINITY,-INFINITY,-INFINITY};
    m.triangles.reserve(faces.size());
    for(const auto& v:faces) {
        Triangle t{v,{INFINITY,INFINITY,INFINITY},{-INFINITY,-INFINITY,-INFINITY}};
        for(auto p:v) {
            if(!std::isfinite(p.x)||!std::isfinite(p.y)||!std::isfinite(p.z)) throw std::runtime_error("Nonfinite STL vertex");
            t.lo={std::min(t.lo.x,p.x),std::min(t.lo.y,p.y),std::min(t.lo.z,p.z)};
            t.hi={std::max(t.hi.x,p.x),std::max(t.hi.y,p.y),std::max(t.hi.z,p.z)};
        }
        m.lo={std::min(m.lo.x,t.lo.x),std::min(m.lo.y,t.lo.y),std::min(m.lo.z,t.lo.z)};
        m.hi={std::max(m.hi.x,t.hi.x),std::max(m.hi.y,t.hi.y),std::max(m.hi.z,t.hi.z)};
        m.triangles.push_back(t);
    }
    return m;
}
Mesh readSTL(const std::string& file) {
    std::ifstream in(file,std::ios::binary|std::ios::ate);
    if(!in) throw std::runtime_error("Cannot open STL: "+file);
    auto size=in.tellg();in.seekg(0);
    std::array<unsigned char,84> header{};in.read(reinterpret_cast<char*>(header.data()),84);
    uint32_t n=u32(header.data()+80);
    std::vector<std::array<Vec3,3>> faces;
    if(size>=84 && uint64_t(size)==84+uint64_t(n)*50) {
        faces.reserve(n);std::array<unsigned char,50> row;
        for(uint32_t i=0;i<n;++i) {
            if(!in.read(reinterpret_cast<char*>(row.data()),50)) throw std::runtime_error("Truncated binary STL");
            std::array<Vec3,3> v;
            for(int j=0;j<3;++j) {auto p=row.data()+12+12*j;v[j]={f32(p),f32(p+4),f32(p+8)};}
            faces.push_back(v);
        }
    } else {
        in.clear();in.seekg(0);std::string token;in>>token;
        if(token!="solid") throw std::runtime_error("Invalid binary or ASCII STL");
        std::array<Vec3,3> v;size_t count=0;bool ended=false;
        while(in>>token) {
            if(token=="endsolid") {ended=true;break;}
            if(token!="vertex") continue;
            Vec3 p;if(!(in>>p.x>>p.y>>p.z)) throw std::runtime_error("Invalid ASCII STL vertex");
            v[count++%3]=p;if(count%3==0) faces.push_back(v);
        }
        if(!ended || count%3) throw std::runtime_error("Incomplete ASCII STL");
    }
    return makeMesh(std::move(faces));
}
static uint64_t dimension(double span,double step) {
    double n=std::ceil(span/step);
    if(!std::isfinite(n)||n<1||n>=double(UINT64_MAX)) throw std::runtime_error("Invalid/zero-volume mesh extent or grid too large");
    return uint64_t(n);
}
Grid makeGrid(const Mesh& m,const Config& c) {
    if(!std::isfinite(c.xy)||!std::isfinite(c.dz)||c.xy<=0||c.dz<=0) throw std::runtime_error("XY and Z spacing must be finite and positive");
    if(!c.tile||!c.batch) throw std::runtime_error("Tile and batch must be positive");
    Grid g{dimension(m.hi.x-m.lo.x,c.xy),dimension(m.hi.y-m.lo.y,c.xy),dimension(m.hi.z-m.lo.z,c.dz),m.lo,c.xy,c.dz};
    // Reject spacings that double precision cannot distinguish at the source origin.
    if(m.lo.x+c.xy==m.lo.x||m.lo.y+c.xy==m.lo.y||m.lo.z+c.dz==m.lo.z) throw std::runtime_error("Spacing is below coordinate precision; rebase the STL");
    checkedMul(checkedMul(((g.nx-1)/32+1),g.ny),checkedMul(g.nz,4));
    return g;
}
uint32_t batchSize(const Grid& g,const Config& c) {
    uint64_t w=std::min<uint64_t>(g.nx,c.tile),h=std::min<uint64_t>(g.ny,c.tile);
    uint64_t layer=checkedMul(checkedMul((w+31)/32,h),4);
    uint64_t fit=c.memory/checkedMul(layer,4); // Texture, two readback buffers, and one CPU staging copy.
    if(!fit) throw std::runtime_error("Memory budget is too small for one tile; reduce --tile");
    return uint32_t(std::min<uint64_t>({fit,c.batch,g.nz}));
}
void jobs(const Mesh& m,const Grid& g,const Config& c,const std::function<void(const Job&)>& visit) {
    uint32_t batch=batchSize(g,c);
    std::vector<uint32_t> order(m.triangles.size());std::iota(order.begin(),order.end(),0);
    std::sort(order.begin(),order.end(),[&](auto a,auto b){return m.triangles[a].lo.z<m.triangles[b].lo.z;});
    std::vector<uint32_t> active;size_t next=0;
    for(uint64_t z=0;z<g.nz;) {
        uint32_t layers=uint32_t(std::min<uint64_t>(batch,g.nz-z));
        double zlo=g.origin.z+(double(z)+.5)*g.dz,zhi=zlo+(layers-1)*g.dz;
        while(next<order.size() && m.triangles[order[next]].lo.z<=zhi) active.push_back(order[next++]);
        active.erase(std::remove_if(active.begin(),active.end(),[&](auto i){return m.triangles[i].hi.z<=zlo;}),active.end());
        for(uint64_t y=0;y<g.ny;) {
            uint32_t h=uint32_t(std::min<uint64_t>(c.tile,g.ny-y));
            double ylo=g.origin.y+(double(y)+.5)*g.xy,yhi=ylo+(h-1)*g.xy;
            for(uint64_t x=0;x<g.nx;) {
                uint32_t w=uint32_t(std::min<uint64_t>(c.tile,g.nx-x));
                double xlo=g.origin.x+(double(x)+.5)*g.xy;
                Job job{x,y,z,w,h,layers,{}};
                for(auto id:active) {
                    const auto& t=m.triangles[id];
                    // +X parity rays also need triangles to the RIGHT of a tile.
                    if(t.hi.x>xlo && t.hi.y>ylo && t.lo.y<=yhi) job.ids.push_back(id);
                }
                visit(job);x+=w;
            }
            y+=h;
        }
        z+=layers;
    }
}
static bool crossing(double a,double b,double v) { return (a<=v && b>v)||(b<=v && a>v); }
std::vector<uint32_t> sliceCPU(const Mesh& m,const Grid& g,const Job& job) {
    std::vector<uint32_t> out(size_t(job.words()),0);
    for(uint32_t k=0;k<job.layers;++k) {
        double z=g.origin.z+(double(job.z+k)+.5)*g.dz;
        for(auto id:job.ids) {
            const auto& t=m.triangles[id];Vec3 s[2];int n=0;
            for(int e=0;e<3;++e) {
                auto a=t.v[e],b=t.v[(e+1)%3];
                if(!crossing(a.z,b.z,z)) continue;
                if(a.z>b.z)std::swap(a,b); // Shared edges interpolate identically in either winding.
                double f=(z-a.z)/(b.z-a.z);if(n<2)s[n++]={a.x+f*(b.x-a.x),a.y+f*(b.y-a.y),z};
            }
            if(n!=2) continue;
            for(uint32_t row=0;row<job.height;++row) {
                double y=g.origin.y+(double(job.y+row)+.5)*g.xy;
                if(!crossing(s[0].y,s[1].y,y)) continue;
                double hit=s[0].x+(y-s[0].y)/(s[1].y-s[0].y)*(s[1].x-s[0].x);
                double bits=std::ceil((hit-g.origin.x)/g.xy-.5-double(job.x));
                uint64_t count=bits<=0 ? 0 : bits>=job.width ? job.width : uint64_t(bits);
                uint64_t base=(uint64_t(k)*job.height+row)*job.wordsPerRow();
                for(uint64_t word=0;word<(count+31)/32;++word) {
                    unsigned nbits=unsigned(std::min<uint64_t>(32,count-word*32));
                    out[size_t(base+word)]^=nbits==32 ? UINT32_MAX : (uint32_t(1)<<nbits)-1;
                }
            }
        }
    }
    return out;
}
}
