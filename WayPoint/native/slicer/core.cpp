#include "slicer.hpp"
#include <algorithm>
#include <cmath>
#include <cstring>
#include <fstream>
#include <limits>
#include <stdexcept>
namespace wp {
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
    Grid g{dimension(m.hi.x-m.lo.x,c.xy),dimension(m.hi.y-m.lo.y,c.xy),dimension(m.hi.z-m.lo.z,c.dz),m.lo,c.xy,c.dz};
    // Reject spacings that double precision cannot distinguish at the source origin.
    if(m.lo.x+c.xy==m.lo.x||m.lo.y+c.xy==m.lo.y||m.lo.z+c.dz==m.lo.z) throw std::runtime_error("Spacing is below coordinate precision; rebase the STL");
    return g;
}
}
