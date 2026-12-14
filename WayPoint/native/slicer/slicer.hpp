#pragma once
#include <array>
#include <cstdint>
#include <functional>
#include <string>
#include <vector>
namespace wp {
struct Vec3 { double x, y, z; };
struct Triangle { std::array<Vec3,3> v; Vec3 lo, hi; };
struct Mesh { std::vector<Triangle> triangles; Vec3 lo, hi; };
struct Config {
    double xy=0, dz=0;
    uint32_t tile=4096, batch=64;
    uint64_t memory=256ull*1024*1024;
};
struct Grid {
    uint64_t nx, ny, nz;
    Vec3 origin;
    double xy, dz;
};
struct Job {
    uint64_t x, y, z;
    uint32_t width, height, layers;
    std::vector<uint32_t> ids;
    uint64_t wordsPerRow() const { return (uint64_t(width)+31)/32; }
    uint64_t words() const { return wordsPerRow()*height*layers; }
};
using Sink = std::function<void(const Job&, const std::vector<uint32_t>&)>;
uint64_t checkedMul(uint64_t a, uint64_t b);
Mesh readSTL(const std::string& file);
Mesh makeMesh(std::vector<std::array<Vec3,3>> faces);
Grid makeGrid(const Mesh&, const Config&);
uint32_t batchSize(const Grid&, const Config&);
void jobs(const Mesh&, const Grid&, const Config&, const std::function<void(const Job&)>&);
std::vector<uint32_t> sliceCPU(const Mesh&, const Grid&, const Job&);
#ifdef WP_ENABLE_NANOVDB_CPU
void sliceNanoCPU(const Mesh&, const Grid&, const Config&, const Sink&);
#endif
#ifdef WP_ENABLE_GPU
// Context, mesh upload, and PBO queue live for the entire run.
void sliceGPU(const Mesh&, const Grid&, const Config&, const Sink&);
#endif
}
