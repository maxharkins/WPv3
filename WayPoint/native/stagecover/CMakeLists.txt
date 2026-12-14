cmake_minimum_required(VERSION 3.24)
project(WayPointStageCover LANGUAGES CXX)
set(CMAKE_CXX_STANDARD 17)
include(FetchContent)
# Compile only the required upstream algorithms; avoid optional MILP and
# unrelated coloring/benchmark dependencies from the upstream umbrella build.
FetchContent_Declare(setcoveringsolver
    GIT_REPOSITORY https://github.com/fontanf/setcoveringsolver.git
    GIT_TAG 76c3395762acf685ae4fc17134b0164338303300
    SOURCE_SUBDIR wp_unused EXCLUDE_FROM_ALL)
set(OPTIMIZATIONTOOLS_BUILD_TEST OFF CACHE BOOL "" FORCE)
FetchContent_Declare(optimizationtools
    GIT_REPOSITORY https://github.com/fontanf/optimizationtools.git
    GIT_TAG cf0e77052f300ca90eb533d59526955e6f8c8858
    EXCLUDE_FROM_ALL)
FetchContent_MakeAvailable(setcoveringsolver optimizationtools)
find_package(Threads REQUIRED)
set(scs ${setcoveringsolver_SOURCE_DIR})
add_library(wp_setcover
    ${scs}/src/instance.cpp ${scs}/src/instance_builder.cpp
    ${scs}/src/solution.cpp ${scs}/src/reduction.cpp
    ${scs}/src/algorithm.cpp ${scs}/src/algorithm_formatter.cpp
    ${scs}/src/algorithms/greedy.cpp ${scs}/src/algorithms/trivial_bound.cpp
    ${scs}/src/algorithms/local_search_row_weighting.cpp)
target_include_directories(wp_setcover PUBLIC ${scs}/include)
target_link_libraries(wp_setcover PUBLIC OptimizationTools::utils
    OptimizationTools::containers OptimizationTools::graph Threads::Threads)
add_executable(wpstagecover main.cpp)
target_link_libraries(wpstagecover PRIVATE wp_setcover)
if(MSVC)
    target_compile_definitions(wp_setcover PUBLIC NOMINMAX)
endif()

include(CTest)
if(BUILD_TESTING)
    find_package(Python3 COMPONENTS Interpreter REQUIRED)
    add_test(NAME coverage COMMAND ${Python3_EXECUTABLE}
        ${CMAKE_CURRENT_SOURCE_DIR}/test_cli.py $<TARGET_FILE:wpstagecover>)
endif()
