#pragma once
#include "slicer.hpp"
#include <memory>
namespace wp {
using VoxelRun = std::pair<uint64_t,uint64_t>; // Half-open [begin,end) on X.
// Backends use the same cell-centred grid and even/odd shell semantics.
// A CUDA backend may precompute/cache batches internally; callers request whole rows.
class VolumeBackend {
public:
    virtual ~VolumeBackend()=default;
    virtual std::vector<VoxelRun> rowRuns(uint64_t y,uint64_t z)=0;
    virtual const char* name() const=0;
};
std::unique_ptr<VolumeBackend> createVolume(const Mesh&,const Grid&,const std::string& backend);
std::unique_ptr<VolumeBackend> createNanoCUDA(const Mesh&,const Grid&); // Future adapter.
std::unique_ptr<VolumeBackend> createNanoCPU(const Mesh&,const Grid&);
struct Rectangle {uint64_t x,y,width,height;};
using RectangleSink=std::function<void(uint64_t,const std::vector<Rectangle>&)>;
void extractRectangles(VolumeBackend&,const Grid&,const RectangleSink&);
}
