#include "volume.hpp"
#include <stdexcept>
namespace wp {
std::unique_ptr<VolumeBackend> createVolume(const Mesh& mesh,const Grid& grid,const std::string& backend) {
    if(backend=="gpu") {
#ifdef WP_ENABLE_NANOVDB_CUDA
        return createNanoCUDA(mesh,grid);
#else
        throw std::runtime_error("NanoVDB CUDA backend is not implemented in this build; use auto or cpu");
#endif
    }
    return createNanoCPU(mesh,grid);
}
}
