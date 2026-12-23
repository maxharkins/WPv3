#pragma once

#include <array>
#include <cstdint>
#include <cstdio>
#include <filesystem>
#include <fstream>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

namespace waypoint {

struct Point {
    double x{}, y{};
};

struct Frame {
    Point galvo;
    double beam{};
    bool exposure{};
};

struct Axis {
    double scale{}, offset{}, minimum{}, maximum{};
    double convert(double position) const;
};

struct Machine {
    std::string frame, source, xyDevice, zDevice, galvoDevice, beamDevice;
    std::string xChannel, yChannel, beamChannel, clockSource, clockSink;
    std::string stageCalibration, galvoCalibration, beamCalibration;
    std::array<Axis, 3> stage;
    std::array<Axis, 2> galvo;
    double beamMinimum{}, beamExposure{}, beamLow{}, beamHigh{}, rateLimit{};

    static Machine simulated();
    static Machine load(const std::filesystem::path& path);
    Frame output(Point localMicrons, bool exposure) const;
};

struct Settings {
    std::string frame;
    double rate{}, spacing{};
    std::uint32_t lead{}, settle{};
};

struct Layer {
    std::uint64_t tile{}, number{}, offset{}, edges{}, samples{};
    std::array<double, 3> target{};
    Point start, end;
    double length{};
};

struct Edge {
    Point end;
    bool exposure{};
};

class Job {
public:
    Job(const std::filesystem::path& path, Machine machine);
    ~Job();
    void close();
    const Settings& settings() const { return settings_; }
    const Machine& machine() const { return machine_; }
    std::uint64_t layers() const { return layers_; }
    Layer layer(std::uint64_t ordinal);
    void seekToEdges(const Layer& layer);
    Edge readEdge();

private:
    struct FileLease;
    std::unique_ptr<FileLease> lease_;
    std::mutex indexMutex_;
    std::ifstream file_;
    std::unique_ptr<std::FILE, decltype(&std::fclose)> index_{nullptr, &std::fclose};
    Machine machine_;
    Settings settings_;
    std::uint64_t layers_{};
    std::uint64_t line_{};
    bool readLine(std::string& row);
};

// One cursor streams path edges. A bounded delay line keeps XY and the
// advanced beam command aligned on the same sample grid across all blocks.
class Waveform {
public:
    Waveform(Job& job, const Layer& layer, std::vector<Point>& leadBuffer, bool alreadySettled = false);
    bool next(Frame& frame);
    bool finished() const { return emitted_ == total_; }

private:
    Job& job_;
    Layer layer_;
    std::vector<Point>& delay_;
    double step_{}, edgeStart_{}, edgeEnd_{};
    Point from_, to_;
    bool edgeExposure_{};
    std::uint64_t edgesRead_{}, emitted_{}, total_{};
    bool advanceEdge();
    Point sample(std::uint64_t ordinal, bool& exposure);
};

} // namespace waypoint
