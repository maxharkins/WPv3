#include "slicer.hpp"
#include <chrono>
#include <cmath>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <limits>
#include <stdexcept>
namespace {
void integer(std::ostream& out,uint64_t n,unsigned bytes=8) {
    for(unsigned i=0;i<bytes;++i)out.put(char((n>>(8*i))&255));
}
void real(std::ostream& out,double v) {uint64_t n;static_assert(sizeof(v)==sizeof(n));std::memcpy(&n,&v,8);integer(out,n);}
uint32_t positiveInt(const std::string& s) {
    size_t pos=0;auto n=std::stoull(s,&pos);
    if(pos!=s.size()||s[0]=='-'||!n||n>UINT32_MAX)throw std::runtime_error("Expected positive uint32: "+s);
    return uint32_t(n);
}
double positiveReal(const std::string& s) {
    size_t pos=0;double v=std::stod(s,&pos);
    if(pos!=s.size()||!std::isfinite(v)||v<=0)throw std::runtime_error("Expected positive finite number: "+s);
    return v;
}
void usage() {
    std::cout<<"wpslicer model.stl --xy <um> --z <um> --out masks.wps\n"
      "  --backend auto|cpu|gpu   Default: auto (tries GPU, restarts on CPU if unavailable)\n"
      "  --tile <pixels>         Default: 4096\n"
      "  --batch <layers>        Default: 64 (limited by memory budget)\n"
      "  --memory-mb <MiB>       Default: 256 (working mask buffers, excludes mesh/driver)\n"
      "  --dry-run               Print dimensions and packed size without slicing\n"
      "Coordinates must already be in microns. Samples use voxel centers.\n";
}
}
int main(int argc,char** argv) {
    std::filesystem::path partial;bool ownsPartial=false;
    try {
        if(argc==1||(argc==2&&std::string(argv[1])=="--help")){usage();return argc==1?2:0;}
        wp::Config c;std::string input=argv[1],output,backend="auto";bool dry=false;
        for(int i=2;i<argc;++i) {
            std::string key=argv[i];if(key=="--dry-run"){dry=true;continue;}
            if(i+1==argc)throw std::runtime_error("Missing value for "+key);
            std::string v=argv[++i];
            if(key=="--xy")c.xy=positiveReal(v);
            else if(key=="--z")c.dz=positiveReal(v);
            else if(key=="--out")output=v;
            else if(key=="--backend")backend=v;
            else if(key=="--tile")c.tile=positiveInt(v);
            else if(key=="--batch")c.batch=positiveInt(v);
            else if(key=="--memory-mb")c.memory=wp::checkedMul(positiveInt(v),1024*1024);
            else throw std::runtime_error("Unknown option: "+key);
        }
        if(backend!="auto"&&backend!="cpu"&&backend!="gpu")throw std::runtime_error("Backend must be auto, cpu, or gpu");
        if(output.empty()&&!dry)throw std::runtime_error("--out is required");
        auto mesh=wp::readSTL(input);auto grid=wp::makeGrid(mesh,c);
        std::cerr<<"Triangles: "<<mesh.triangles.size()<<"; grid: "<<grid.nx<<" x "<<grid.ny<<" x "<<grid.nz
          <<"; batch: "<<wp::batchSize(grid,c)<<"; untiled packed bytes: "
          <<wp::checkedMul(wp::checkedMul(((grid.nx-1)/32+1),grid.ny),wp::checkedMul(grid.nz,4))<<"\n";
        if(dry)return 0;
        if(std::filesystem::exists(output))throw std::runtime_error("Output exists; choose a new --out path");
        partial=output+".partial";
        if(std::filesystem::exists(partial))throw std::runtime_error("Partial output exists; remove it or choose a new --out path");
        std::ofstream out;uint64_t records=0;bool gpuUsed=false;
        auto start=std::chrono::steady_clock::now();
        auto reset=[&]{
            out.close();out.clear();out.open(partial,std::ios::binary|std::ios::trunc);
            if(!out)throw std::runtime_error("Cannot create output: "+partial.string());
            ownsPartial=true;
            out.exceptions(std::ios::badbit|std::ios::failbit);records=0;
            out.write("WPSMASK1",8);integer(out,1,4);integer(out,0,4);
            integer(out,grid.nx);integer(out,grid.ny);integer(out,grid.nz);
            integer(out,c.tile);integer(out,wp::batchSize(grid,c));
            real(out,grid.origin.x);real(out,grid.origin.y);real(out,grid.origin.z);real(out,grid.xy);real(out,grid.dz);
        };
        reset();
        wp::Sink sink=[&](const wp::Job& j,const std::vector<uint32_t>& words){
            integer(out,j.x);integer(out,j.y);integer(out,j.z);integer(out,j.width);integer(out,j.height);integer(out,j.layers);integer(out,j.wordsPerRow());
            // Explicit little-endian serialization (works on any CPU endianness).
            const uint16_t one=1;
            if(*reinterpret_cast<const unsigned char*>(&one))out.write(reinterpret_cast<const char*>(words.data()),std::streamsize(words.size()*4));
            else for(auto word:words)integer(out,word,4);
            if(++records%100==0)std::cerr<<"Wrote "<<records<<" tile batches\n";
        };
        if(backend!="cpu") {
#ifdef WP_ENABLE_GPU
            try{wp::sliceGPU(mesh,grid,c,sink);gpuUsed=true;}
            catch(const std::exception& e){
                if(backend=="gpu")throw;
                std::cerr<<"GPU unavailable/failed: "<<e.what()<<"; restarting with CPU reference backend\n";reset();
            }
#else
            if(backend=="gpu")throw std::runtime_error("Built without GPU support");
            std::cerr<<"Built without GPU support; using CPU reference backend\n";
#endif
        }
        if(!gpuUsed)wp::jobs(mesh,grid,c,[&](const wp::Job& j){sink(j,wp::sliceCPU(mesh,grid,j));});
        out.close();std::filesystem::rename(partial,output);partial.clear();
        auto seconds=std::chrono::duration<double>(std::chrono::steady_clock::now()-start).count();
        std::cerr<<"Wrote "<<records<<" batches to "<<output<<" in "<<std::setprecision(5)<<seconds<<" s ("<<(gpuUsed?"GPU":"CPU")<<")\n";
        return 0;
    } catch(const std::exception& e) {
        if(ownsPartial&&!partial.empty()){std::error_code ignored;std::filesystem::remove(partial,ignored);}
        std::cerr<<"Error: "<<e.what()<<"\n";return 1;
    }
}
