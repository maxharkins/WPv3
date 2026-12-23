#include "stage_link.hpp"

#include <charconv>
#include <iostream>
#include <string_view>

int main(int argc, char** argv) {
    unsigned port = 48321;
    if (argc == 2) {
        const std::string_view argument(argv[1]);
        const auto [end, error] = std::from_chars(argument.data(), argument.data() + argument.size(), port);
        if (error != std::errc{} || end != argument.data() + argument.size()) return 2;
    } else if (argc != 1) {
        std::cerr << "Usage: StageController [port]\n";
        return 2;
    }
    try {
        return waypoint::serveStage(port);
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
