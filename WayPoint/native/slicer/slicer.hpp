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
};
struct Grid {
    uint64_t nx, ny, nz;
    Vec3 origin;
    double xy, dz;
};
Mesh readSTL(const std::string& file);
Mesh makeMesh(std::vector<std::array<Vec3,3>> faces);
Grid makeGrid(const Mesh&, const Config&);
}
