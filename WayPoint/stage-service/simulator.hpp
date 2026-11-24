#pragma once
#include "core.hpp"

namespace wp {
// Byte-stream simulator: deliberately fragments every response and can inject
// missing/malformed replies, joystick travel, and disconnection without hardware.
class Simulator : public Link {
    bool open_=false; std::string replies_; double previous_=0;
    double x_=8597,y_=-2412,tx_=8597,ty_=-2412;
    double stopAt_=-1;
public:
    double now=0; bool offline=false, timeout=false, malformed=false;
    size_t fragment=3;
    std::vector<std::string> sent;
    void open() override { if(offline) throw std::runtime_error("Simulated disconnect"); open_=true; previous_=now; replies_.clear(); }
    void close() override { open_=false; replies_.clear(); }
    void joystick(double x,double y) { tx_=x;ty_=y; }
    std::pair<double,double> position() const { return {x_,y_}; }
    void advance() {
        double step=std::max(0.0,now-previous_)*2;
        previous_=now;
        auto approach=[step](double a,double b){return a+std::max(-step,std::min(step,b-a));};
        x_=approach(x_,tx_); y_=approach(y_,ty_);
        if(stopAt_>=0 && now>=stopAt_) { tx_=x_;ty_=y_;stopAt_=-1; }
    }
    void write(const std::string& bytes) override {
        if(!open_||offline) throw std::runtime_error("Simulated serial disconnect");
        advance(); sent.push_back(bytes);
        std::string q=bytes.substr(0,bytes.size()-1),reply;
        if(q=="COMP") reply="0";
        else if(q=="DATE") reply="Prior Scientific Instruments ProScan H30XYE controller\rVersion simulated";
        else if(q=="SERIAL") reply="SIMULATOR";
        else if(q=="VERSION") reply="329";
        else if(q=="STAGE") reply="STAGE = H101ALI\rTYPE = 25\rSIZE_X = 108 MM\rSIZE_Y = 71 MM\rMICROSTEPS/MICRON = 100\rLIMITS = NORMALLY CLOSED\rEND";
        else if(q=="RES,s") reply="1";
        else if(q=="SS") reply="100";
        else if(q=="ENCODER") reply="3";
        else if(q=="SERVO") reply="0";
        else if(q=="PS") reply=number(std::round(x_))+","+number(std::round(y_));
        else if(q=="$,S") reply=std::to_string((x_!=tx_?1:0)+(y_!=ty_?2:0));
        else if(q=="LMT") reply="00";
        else if(q.rfind("G,",0)==0) { auto a=split(q,',');tx_=numeric(a.at(1));ty_=numeric(a.at(2)); reply="R"; }
        else if(q=="I") { stopAt_=now+30;reply="R"; }
        else reply="E,1";
        if(malformed) { reply="MALFORMED";malformed=false; }
        if(!timeout) replies_+=reply+"\r";
    }
    std::string read() override {
        if(offline) throw std::runtime_error("Simulated disconnect");
        advance(); std::string bytes=replies_.substr(0,fragment);replies_.erase(0,bytes.size());return bytes;
    }
};
}
