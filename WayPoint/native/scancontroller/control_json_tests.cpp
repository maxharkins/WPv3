#include "control_json.hpp"
#include <iostream>
#include <stdexcept>
#include <vector>
using namespace waypoint;
int main() {
    try {
        const auto m=parseControl("{\"v\":1,\"op\":\"start\",\"job\":\"C:\\\\data\\u0020folder\\\\x.mat\",\"x\":-1.25e2,\"ok\":true}");
        if (numberField(m,"v")!=1 || stringField(m,"job")!="C:\\data folder\\x.mat" ||
            realField(m,"x")!=-125 || !boolField(m,"ok")) throw std::runtime_error("JSON field mismatch");
        const auto text=std::string("quote\" slash\\ newline\n");
        if (stringField(parseControl("{\"x\":"+jsonString(text)+"}"),"x")!=text)
            throw std::runtime_error("JSON escaping mismatch");
        for (const auto& invalid : std::vector<std::string>{
            "{} trailing", "{\"v\":1,\"v\":2}", "{\"x\":[1]}", "{\"x\":null}",
            "{\"x\":NaN}", "{\"x\":1e999}", "{\"x\":01}", "{\"x\":1.}", "{\"x\":-}",
            "{\"x\":\"\\u0000\"}", "{\"x\":\"\\ud800\"}", "{\"x\":true,}", std::string(4097,' ')}) {
            bool rejected=false;
            try { parseControl(invalid); } catch (const std::runtime_error&) { rejected=true; }
            if (!rejected) throw std::runtime_error("Malformed JSON accepted");
        }
        for (const auto& invalid : {"-1", "1.5", "1e2", "18446744073709551616"}) {
            bool rejected=false;
            try { numberField(parseControl(std::string("{\"v\":")+invalid+"}"),"v"); }
            catch (const std::runtime_error&) { rejected=true; }
            if (!rejected) throw std::runtime_error("Noninteger sequence accepted");
        }
        std::cout << "Bounded control JSON checks passed\n";
    } catch (const std::exception& error) { std::cerr << error.what() << '\n'; return 1; }
}
