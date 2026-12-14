#include "volume.hpp"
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
    std::cout<<"wpslicer model.stl --xy <um> --z <um> --out slices.wpr\n"
      "  --backend auto|cpu|gpu|nanocpu   Default: auto (NanoVDB CPU; CUDA adapter reserved)\n"
      "  --tile <pixels>         Legacy option; ignored for rectangle output\n"
      "  --batch <layers>        Legacy option; reserved for CUDA batches\n"
      "  --memory-mb <MiB>       Legacy option; does not bound CPU conversion memory\n"
      "  --dry-run               Print sampling-grid dimensions without slicing\n"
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
        if(backend!="auto"&&backend!="cpu"&&backend!="gpu"&&backend!="nanocpu")throw std::runtime_error("Backend must be auto, cpu, nanocpu, or gpu");
        if(output.empty()&&!dry)throw std::runtime_error("--out is required");
        auto mesh=wp::readSTL(input);auto grid=wp::makeGrid(mesh,c);
        std::cerr<<"Triangles: "<<mesh.triangles.size()<<"; grid: "<<grid.nx<<" x "<<grid.ny<<" x "<<grid.nz<<"\n";
        if(dry)return 0;
        if(std::filesystem::exists(output))throw std::runtime_error("Output exists; choose a new --out path");
        partial=output+".partial";
        if(std::filesystem::exists(partial))throw std::runtime_error("Partial output exists; remove it or choose a new --out path");
        auto start=std::chrono::steady_clock::now();
        auto volume=wp::createVolume(mesh,grid,backend);
        std::ofstream out(partial,std::ios::binary|std::ios::trunc);
        if(!out)throw std::runtime_error("Cannot create output");
        ownsPartial=true;out.exceptions(std::ios::badbit|std::ios::failbit);
        out.write("WPSRECT1",8);integer(out,1,4);integer(out,0,4);
        integer(out,grid.nx);integer(out,grid.ny);integer(out,grid.nz);
        real(out,grid.origin.x);real(out,grid.origin.y);real(out,grid.origin.z);real(out,grid.xy);real(out,grid.dz);
        uint64_t records=0,total=0;
        wp::extractRectangles(*volume,grid,[&](uint64_t layer,const std::vector<wp::Rectangle>& rects){
            integer(out,layer);integer(out,rects.size());
            for(auto r:rects){integer(out,r.x);integer(out,r.y);integer(out,r.width);integer(out,r.height);}
            ++records;total+=rects.size();
            if(records%100==0)std::cerr<<records<<" / "<<grid.nz<<" layers\n";
        });
        out.close();std::filesystem::rename(partial,output);partial.clear();
        auto seconds=std::chrono::duration<double>(std::chrono::steady_clock::now()-start).count();
        std::cerr<<"Backend: "<<volume->name()<<"; "<<records<<" layers; "<<total<<" rectangles; "<<seconds<<" s\n";
        return 0;
    } catch(const std::exception& e) {
        if(ownsPartial&&!partial.empty()){std::error_code ignored;std::filesystem::remove(partial,ignored);}
        std::cerr<<"Error: "<<e.what()<<"\n";return 1;
    }
}
