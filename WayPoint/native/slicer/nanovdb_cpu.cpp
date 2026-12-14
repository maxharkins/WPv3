#include "volume.hpp"
#include <openvdb/openvdb.h>
#include <openvdb/tools/MeshToVolume.h>
#define NANOVDB_USE_OPENVDB
#include <nanovdb/tools/CreateNanoGrid.h>
#include <cmath>
#include <map>
#include <numeric>
#include <tuple>
#include <limits>
#include <stdexcept>
namespace wp {
class NanoCPU final : public VolumeBackend {
    Grid grid;
    std::vector<nanovdb::GridHandle<nanovdb::HostBuffer>> volumes;
    std::vector<nanovdb::DefaultReadAccessor<float>> accessors;
public:
    NanoCPU(const Mesh& mesh,const Grid& g):grid(g) {
    openvdb::initialize();
    if(g.nx>INT32_MAX || g.ny>INT32_MAX || g.nz>INT32_MAX)
        throw std::runtime_error("NanoVDB grid exceeds 32-bit coordinate range");
    if(mesh.triangles.size()>size_t(INT32_MAX/3))throw std::runtime_error("Mesh has too many vertices");
    // Preserve even/odd semantics for independently closed shells, including cavities.
    std::vector<size_t> parent(mesh.triangles.size());std::iota(parent.begin(),parent.end(),0);
    auto root=[&](size_t i){while(parent[i]!=i){parent[i]=parent[parent[i]];i=parent[i];}return i;};
    std::map<std::tuple<double,double,double>,size_t> owner;
    for(size_t i=0;i<mesh.triangles.size();++i)for(const auto& v:mesh.triangles[i].v) {
        auto found=owner.emplace(std::make_tuple(v.x,v.y,v.z),i);
        if(!found.second)parent[root(i)]=root(found.first->second);
    }
    std::map<size_t,std::vector<size_t>> shells;
    for(size_t i=0;i<parent.size();++i)shells[root(i)].push_back(i);
    auto transform=openvdb::math::Transform::createLinearTransform(1.0);
    for(const auto& shell:shells) {
        std::vector<openvdb::Vec3s> points;std::vector<openvdb::Vec3I> triangles;
        for(auto index:shell.second) {
            int32_t base=int32_t(points.size());
            for(const auto& v:mesh.triangles[index].v)
                points.emplace_back(float((v.x-g.origin.x)/g.xy-.5),float((v.y-g.origin.y)/g.xy-.5),float((v.z-g.origin.z)/g.dz-.5));
            triangles.emplace_back(base,base+1,base+2);
        }
        auto vdb=openvdb::tools::meshToLevelSet<openvdb::FloatGrid>(*transform,points,triangles);
        volumes.push_back(nanovdb::tools::createNanoGrid(*vdb));
    }
    for(const auto& volume:volumes)accessors.push_back(volume.grid<float>()->getAccessor());
    }
    std::vector<VoxelRun> rowRuns(uint64_t y,uint64_t z) override {
        std::vector<VoxelRun> runs;
        for(uint64_t x=0;x<grid.nx;) {
            auto step=span(x,y,z);
            if(step.inside) {
                if(!runs.empty()&&runs.back().second==x)runs.back().second=x+step.length;
                else runs.emplace_back(x,x+step.length);
            }
            x+=step.length;
        }
        return runs;
    }
    const char* name() const override {return "NanoVDB CPU";}
    struct Span {bool inside;uint64_t length;};
    Span span(uint64_t x,uint64_t y,uint64_t z) {
        bool inside=false;uint64_t length=grid.nx-x;
        nanovdb::Coord coord{int32_t(x),int32_t(y),int32_t(z)};
        for(auto& accessor:accessors) {
            inside^=accessor.getValue(coord)<0;
            uint32_t dim=accessor.template get<nanovdb::GetDim<float>>(coord);
            if(!dim)dim=4096;
            length=std::min<uint64_t>(length,dim-(x%dim));
        }
        return {inside,length};
    }
};
std::unique_ptr<VolumeBackend> createNanoCPU(const Mesh& mesh,const Grid& grid) {
    return std::make_unique<NanoCPU>(mesh,grid);
}
}
