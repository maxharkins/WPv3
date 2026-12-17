cmake_minimum_required(VERSION 3.24)
project(WayPointVisitOrder2D LANGUAGES CXX)
set(CMAKE_CXX_STANDARD 17)
include(FetchContent)
FetchContent_Declare(nanoflann
    GIT_REPOSITORY https://github.com/jlblancoc/nanoflann.git
    GIT_TAG 9a653cb243db6a09c94f833b28732b62f033e2b5
    SOURCE_SUBDIR wp_unused EXCLUDE_FROM_ALL)
FetchContent_MakeAvailable(nanoflann)
add_library(wpvisit2d INTERFACE)
target_include_directories(wpvisit2d INTERFACE ${CMAKE_CURRENT_SOURCE_DIR} ${nanoflann_SOURCE_DIR}/include)
option(WP_BUILD_MATLAB "Build the MATLAB MEX interface" ON)
if(WP_BUILD_MATLAB)
    find_package(Matlab REQUIRED)
    # This wrapper uses the C Matrix API from C++; suppress C++ Data API
    # exports, which newer macOS linkers reject when they are undefined.
    set(Matlab_HAS_CPP_API FALSE)
    matlab_add_mex(NAME wpVisitOrder2DNative SRC mex.cpp R2018a)
    target_link_libraries(wpVisitOrder2DNative wpvisit2d)
    matlab_add_mex(NAME wpRectangleRasterNative SRC raster_mex.cpp R2018a)
    target_link_libraries(wpRectangleRasterNative wpvisit2d)
    foreach(mex_target wpVisitOrder2DNative wpRectangleRasterNative)
    set_target_properties(${mex_target} PROPERTIES
        LIBRARY_OUTPUT_DIRECTORY ${CMAKE_CURRENT_SOURCE_DIR}/../../planning/private
        RUNTIME_OUTPUT_DIRECTORY ${CMAKE_CURRENT_SOURCE_DIR}/../../planning/private)
    foreach(config DEBUG RELEASE RELWITHDEBINFO MINSIZEREL)
        set_target_properties(${mex_target} PROPERTIES
            LIBRARY_OUTPUT_DIRECTORY_${config} ${CMAKE_CURRENT_SOURCE_DIR}/../../planning/private
            RUNTIME_OUTPUT_DIRECTORY_${config} ${CMAKE_CURRENT_SOURCE_DIR}/../../planning/private)
    endforeach()
    endforeach()
endif()
include(CTest)
if(BUILD_TESTING)
    add_executable(wpvisit2d_tests tests.cpp)
    target_link_libraries(wpvisit2d_tests PRIVATE wpvisit2d)
    add_test(NAME visit_order COMMAND wpvisit2d_tests)
endif()

if(WP_BUILD_MATLAB)
    matlab_add_mex(NAME wpMaskedWaveformNative SRC waveform_mex.cpp R2018a)
    set_target_properties(wpMaskedWaveformNative PROPERTIES RUNTIME_OUTPUT_DIRECTORY ${CMAKE_CURRENT_SOURCE_DIR}/../../scanning/private LIBRARY_OUTPUT_DIRECTORY ${CMAKE_CURRENT_SOURCE_DIR}/../../scanning/private)
    foreach(config DEBUG RELEASE RELWITHDEBINFO MINSIZEREL)
        set_target_properties(wpMaskedWaveformNative PROPERTIES RUNTIME_OUTPUT_DIRECTORY_${config} ${CMAKE_CURRENT_SOURCE_DIR}/../../scanning/private LIBRARY_OUTPUT_DIRECTORY_${config} ${CMAKE_CURRENT_SOURCE_DIR}/../../scanning/private)
    endforeach()
endif()
