#include "inputs.hpp"

#include <algorithm>
#include <cmath>
#include <limits>
#include <locale>
#include <map>
#include <sstream>
#include <stdexcept>
#include <string_view>
#include <utility>
#ifdef _WIN32
#define NOMINMAX
#include <windows.h>
#endif

namespace waypoint {
struct Job::FileLease {
#ifdef _WIN32
    HANDLE handle = INVALID_HANDLE_VALUE;
    explicit FileLease(const std::filesystem::path& path) {
        // Keep writers and replacement/deletion out until the run is closed.
        handle = CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr,
                             OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
        if (handle == INVALID_HANDLE_VALUE) throw std::runtime_error("Cannot lock finalized job for reading");
    }
    ~FileLease() { CloseHandle(handle); }
#else
    explicit FileLease(const std::filesystem::path&) {}
#endif
};
Job::~Job() = default;
void Job::close() {
    std::lock_guard<std::mutex> lock(indexMutex_);
    file_.close();
    index_.reset();
    lease_.reset();
}
namespace {

constexpr std::uint32_t maximumTimingSamples = 1'000'000;
constexpr std::uint64_t maximumPathSamples = 1ULL << 48;

template<class... Fields>
void parse(std::istringstream& input, Fields&... fields) {
    if (!(input >> ... >> fields)) {
        throw std::runtime_error("Missing or invalid field");
    }
    input >> std::ws;
    if (!input.eof()) {
        throw std::runtime_error("Unexpected field");
    }
}

std::istringstream fields(const std::string& line) {
    std::istringstream result(line);
    result.imbue(std::locale::classic());
    return result;
}

void require(bool condition, std::string_view message) {
    if (!condition) {
        throw std::runtime_error(std::string(message));
    }
}

void seekIndex(std::FILE* file, std::uint64_t ordinal) {
    require(ordinal <= std::numeric_limits<std::int64_t>::max() / sizeof(Layer),
            "Layer index is too large");
    const auto offset = static_cast<std::int64_t>(ordinal * sizeof(Layer));
#ifdef _WIN32
    const auto result = _fseeki64(file, offset, SEEK_SET);
#else
    const auto result = fseeko(file, offset, SEEK_SET);
#endif
    require(result == 0, "Cannot seek temporary layer index");
}

std::string required(std::map<std::string, std::string>& values, const std::string& key) {
    const auto it = values.find(key);
    require(it != values.end(), "Machine profile missing " + key);
    auto value = std::move(it->second);
    values.erase(it);
    return value;
}

Axis readAxis(std::map<std::string, std::string>& values, const std::string& key) {
    Axis axis;
    auto input = fields(required(values, key));
    parse(input, axis.scale, axis.offset, axis.minimum, axis.maximum);
    require(std::isfinite(axis.scale) && axis.scale != 0 && std::isfinite(axis.offset) &&
                std::isfinite(axis.minimum) && std::isfinite(axis.maximum) &&
                axis.minimum < axis.maximum,
            "Invalid machine axis " + key);
    return axis;
}

} // namespace

double Axis::convert(double position) const {
    const double output = position * scale + offset;
    require(std::isfinite(output) && output >= minimum && output <= maximum,
            "Coordinate outside configured axis limits");
    return output;
}

Machine Machine::simulated() {
    Machine m;
    m.frame = "simulation";
    m.source = "Built-in synthetic profile";
    for (auto& axis : m.stage) axis = {1, 0, -1e9, 1e9};
    for (auto& axis : m.galvo) axis = {1, 0, -1e9, 1e9};
    m.beamMinimum = m.beamLow = 0;
    m.beamExposure = m.beamHigh = 1;
    m.rateLimit = 1e7;
    return m;
}

Machine Machine::load(const std::filesystem::path& path) {
    std::ifstream file(path);
    require(static_cast<bool>(file), "Cannot open machine profile");
    std::map<std::string, std::string> values;
    char line[1024];
    while (file.getline(line, sizeof(line))) {
        std::string row(line);
        if (!row.empty() && row.back() == '\r') row.pop_back();
        if (row.empty() || row.front() == '#') continue;
        const auto equal = row.find('=');
        require(equal != std::string::npos && equal > 0 && equal + 1 < row.size(),
                "Expected a machine profile key=value");
        require(values.emplace(row.substr(0, equal), row.substr(equal + 1)).second,
                "Duplicate machine profile key");
        require(values.size() <= 32, "Too many machine profile fields");
    }
    require(file.eof() && !file.bad(), "Cannot read machine profile line");
    require(required(values, "version") == "1", "Unsupported machine profile version");
    Machine m;
    m.source = required(values, "profile_source");
    m.frame = required(values, "frame");
    m.xyDevice = required(values, "xy_device");
    m.zDevice = required(values, "z_device");
    m.galvoDevice = required(values, "galvo_device");
    m.beamDevice = required(values, "beam_device");
    m.xChannel = required(values, "x_ao");
    m.yChannel = required(values, "y_ao");
    m.beamChannel = required(values, "beam_ao");
    m.clockSource = required(values, "clock_source");
    m.clockSink = required(values, "clock_sink");
    m.stageCalibration = required(values, "stage_calibration");
    m.galvoCalibration = required(values, "galvo_calibration");
    m.beamCalibration = required(values, "beam_calibration");
    m.stage = {readAxis(values, "stage_x"), readAxis(values, "stage_y"), readAxis(values, "stage_z")};
    m.galvo = {readAxis(values, "galvo_x"), readAxis(values, "galvo_y")};
    auto voltages = fields(required(values, "beam_voltages"));
    parse(voltages, m.beamMinimum, m.beamExposure, m.beamLow, m.beamHigh);
    auto limit = fields(required(values, "maximum_sample_rate_hz"));
    parse(limit, m.rateLimit);
    require(values.empty(), "Unknown machine profile field");
    require(m.xChannel != m.yChannel && m.xChannel != m.beamChannel && m.yChannel != m.beamChannel,
            "Output channels must be distinct");
    require(std::isfinite(m.rateLimit) && m.rateLimit > 0 &&
                std::isfinite(m.beamLow) && std::isfinite(m.beamHigh) && m.beamLow < m.beamHigh &&
                m.beamMinimum >= m.beamLow && m.beamMinimum <= m.beamHigh &&
                m.beamExposure >= m.beamLow && m.beamExposure <= m.beamHigh &&
                m.beamMinimum != m.beamExposure,
            "Invalid beam voltage range or controller sample rate");
    for (const auto* identity : {&m.source, &m.frame, &m.xyDevice, &m.zDevice, &m.galvoDevice,
                                &m.beamDevice, &m.xChannel, &m.yChannel, &m.beamChannel,
                                &m.clockSource, &m.clockSink, &m.stageCalibration,
                                &m.galvoCalibration, &m.beamCalibration}) {
        require(identity->find_first_not_of(" \t") != std::string::npos &&
                    *identity != "unknown" && *identity != "unverified",
                "Unresolved machine profile field");
    }
    return m;
}

Frame Machine::output(Point localMicrons, bool exposure) const {
    return {{galvo[0].convert(localMicrons.x), galvo[1].convert(localMicrons.y)},
            exposure ? beamExposure : beamMinimum, exposure};
}

bool Job::readLine(std::string& row) {
    char buffer[512];
    if (!file_.getline(buffer, sizeof(buffer))) {
        if (file_.eof() && !file_.bad() && file_.gcount() == 0) return false;
        throw std::runtime_error("Unreadable or oversized job line");
    }
    ++line_;
    row.assign(buffer, static_cast<std::size_t>(file_.gcount()) - (file_.eof() ? 0 : 1));
    if (!row.empty() && row.back() == '\r') row.pop_back();
    return true;
}

Job::Job(const std::filesystem::path& path, Machine machine)
    : lease_(std::make_unique<FileLease>(path)), file_(path, std::ios::binary),
      index_(std::tmpfile(), &std::fclose), machine_(std::move(machine)) {
    require(file_.is_open(), "Cannot open job file");
    require(index_ != nullptr, "Cannot create temporary layer index");
    try {
        std::string row;
        require(readLine(row) && row == "WP_SCAN_JOB 1", "Unsupported job format");
        require(readLine(row), "Missing job settings");
        auto header = fields(row);
        std::string tag;
        std::int64_t lead, settle;
        parse(header, tag, settings_.frame, settings_.rate, settings_.spacing, lead, settle);
        require(tag == "SETTINGS" && settings_.frame == machine_.frame,
                "Job and machine coordinate frames differ");
        require(std::isfinite(settings_.rate) && settings_.rate > 0 && settings_.rate <= machine_.rateLimit &&
                    std::isfinite(settings_.spacing) && settings_.spacing > 0 &&
                    lead >= 0 && lead <= maximumTimingSamples &&
                    settle > 0 && settle <= maximumTimingSamples,
                "Invalid or incompatible sampling settings");
        settings_.lead = static_cast<std::uint32_t>(lead);
        settings_.settle = static_cast<std::uint32_t>(settle);
        Layer previous;
        while (readLine(row) && row != "END_JOB") {
            Layer layer;
            auto input = fields(row);
            std::int64_t tile, number;
            parse(input, tag, tile, number, layer.target[0], layer.target[1],
                  layer.target[2], layer.start.x, layer.start.y);
            require(tag == "LAYER" && tile > 0 && number > 0, "Expected an ordered LAYER record");
            layer.tile = static_cast<std::uint64_t>(tile);
            layer.number = static_cast<std::uint64_t>(number);
            const bool sameTile = layer.tile == previous.tile;
            require(sameTile ? layer.number > previous.number &&
                                   layer.target[0] == previous.target[0] &&
                                   layer.target[1] == previous.target[1]
                             : layer.tile > previous.tile,
                    "Unexpected layer order or XY change within a tile");
            for (std::size_t axis = 0; axis < layer.target.size(); ++axis)
                machine_.stage[axis].convert(layer.target[axis]);
            machine_.output(layer.start, false);
            const auto offset = file_.tellg();
            require(offset >= 0, "Cannot locate layer edges");
            layer.offset = static_cast<std::uint64_t>(offset);
            layer.end = layer.start;
            while (readLine(row) && row != "END_LAYER") {
                auto edgeInput = fields(row);
                Point end;
                int beam;
                parse(edgeInput, tag, end.x, end.y, beam);
                require(tag == "EDGE" && (beam == 0 || beam == 1), "Every edge needs an explicit beam state");
                machine_.output(end, beam == 1);
                layer.length += std::hypot(end.x - layer.end.x, end.y - layer.end.y);
                layer.end = end;
                ++layer.edges;
            }
            require(row == "END_LAYER", "Incomplete layer");
            const double count = std::max(2.0, std::ceil(layer.length / settings_.spacing));
            require(layer.length > 0 && count <= maximumPathSamples, "Invalid or oversized layer waveform");
            layer.samples = static_cast<std::uint64_t>(count);
            require(std::fwrite(&layer, sizeof(layer), 1, index_.get()) == 1, "Cannot write layer index");
            ++layers_;
            previous = layer;
        }
        require(layers_ > 0 && row == "END_JOB", "Incomplete or empty job");
        require(!readLine(row), "Unexpected content after END_JOB");
        require(std::fflush(index_.get()) == 0, "Cannot finalize layer index");
    } catch (const std::exception& error) {
        throw std::runtime_error("Job line " + std::to_string(line_) + ": " + error.what());
    }
}

Layer Job::layer(std::uint64_t ordinal) {
    std::lock_guard<std::mutex> lock(indexMutex_);
    require(index_ != nullptr, "Job is closed");
    require(ordinal < layers_, "Layer ordinal outside job");
    seekIndex(index_.get(), ordinal);
    Layer result;
    require(std::fread(&result, sizeof(result), 1, index_.get()) == 1, "Cannot read layer index");
    return result;
}

void Job::seekToEdges(const Layer& layer) {
    file_.clear();
    file_.seekg(static_cast<std::streamoff>(layer.offset));
    require(static_cast<bool>(file_), "Cannot seek to layer edges");
}

Edge Job::readEdge() {
    std::string row, tag;
    require(readLine(row), "Unexpected EOF during layer playback");
    auto input = fields(row);
    Edge edge;
    int on;
    parse(input, tag, edge.end.x, edge.end.y, on);
    require(tag == "EDGE" && (on == 0 || on == 1), "Invalid edge during layer playback");
    edge.exposure = on == 1;
    machine_.output(edge.end, edge.exposure);
    return edge;
}

Waveform::Waveform(Job& job, const Layer& layer, std::vector<Point>& leadBuffer, bool alreadySettled)
    : job_(job), layer_(layer), delay_(leadBuffer), step_(layer.length / layer.samples),
      to_(layer.start), emitted_(alreadySettled ? job.settings().settle : 0),
      total_(layer.samples + job.settings().lead + 2ULL * job.settings().settle) {
    delay_.assign(job.settings().lead, layer.start);
    job_.seekToEdges(layer_);
    require(advanceEdge(), "Missing nonempty path edges");
}

bool Waveform::advanceEdge() {
    while (edgesRead_ < layer_.edges) {
        const auto edge = job_.readEdge();
        ++edgesRead_;
        from_ = to_;
        to_ = edge.end;
        edgeStart_ = edgeEnd_;
        edgeEnd_ += std::hypot(to_.x - from_.x, to_.y - from_.y);
        edgeExposure_ = edge.exposure;
        if (edgeEnd_ > edgeStart_) return true;
    }
    return false;
}

Point Waveform::sample(std::uint64_t ordinal, bool& exposure) {
    const double middle = (static_cast<double>(ordinal) + .5) * step_;
    // Match the MATLAB sampler's floor/ceil policy for each dark interval.
    bool dark = false;
    Point point{};
    bool found = false;
    for (;;) {
        dark = dark || (!edgeExposure_ && std::floor(edgeStart_ / step_) <= ordinal &&
                        std::ceil(edgeEnd_ / step_) > ordinal);
        if (!found && middle < edgeEnd_) {
            const double fraction = (middle - edgeStart_) / (edgeEnd_ - edgeStart_);
            point = {from_.x + fraction * (to_.x - from_.x), from_.y + fraction * (to_.y - from_.y)};
            found = true;
        }
        if (std::ceil(edgeEnd_ / step_) > ordinal + 1 && found) break;
        if (edgesRead_ == layer_.edges) break;
        // Avoid mutating the running interval when only trailing zero edges remain.
        if (!advanceEdge()) break;
    }
    require(found, "Path length changed while reading the job");
    exposure = !dark;
    return point;
}

bool Waveform::next(Frame& frame) {
    if (finished()) return false;
    const auto settle = job_.settings().settle;
    if (emitted_ < settle) {
        frame = job_.machine().output(layer_.start, false);
    } else {
        const auto pathIndex = emitted_ - settle;
        bool exposure = false;
        const Point next = pathIndex < layer_.samples ? sample(pathIndex, exposure) : layer_.end;
        Point xy = next;
        if (!delay_.empty()) {
            auto& saved = delay_[pathIndex % delay_.size()];
            xy = std::exchange(saved, next);
        }
        frame = job_.machine().output(xy, exposure);
    }
    ++emitted_;
    return true;
}

} // namespace waypoint
