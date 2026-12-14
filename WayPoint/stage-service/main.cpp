#include "windows_link.hpp"
#include "simulator.hpp"
#include "async_diagnostics.hpp"
#include <chrono>
#include <csignal>
#include <fstream>
#include <iostream>
#include <random>
#include <thread>

namespace {
volatile std::sig_atomic_t running=1;
void interrupt(int) { running=0; }
using Clock=std::chrono::steady_clock;
std::string newSession() {
    static std::mt19937_64 random(std::random_device{}());
    std::ostringstream o;o<<std::hex<<random()<<random();return o.str();
}
void nonblocking(SOCKET s) { u_long yes=1;if(ioctlsocket(s,FIONBIO,&yes))throw std::runtime_error("Cannot set nonblocking socket"); }
struct Output {
    std::deque<std::string> events;std::string latest,frame;size_t offset=0;
    bool awaitingStateAck=false,frameIsState=false;
    void clear(){events.clear();latest.clear();frame.clear();offset=0;awaitingStateAck=false;frameIsState=false;}
    void add(const std::string& s) {
        if(s.find("\"type\":\"state\"")!=std::string::npos)latest=s;
        else { if(events.size()>=256)throw std::runtime_error("Client event backlog");events.push_back(s); }
    }
    void sendTo(SOCKET s) {
        if(frame.empty()) {
            frameIsState=false;
            if(!events.empty()){frame=events.front();events.pop_front();}
            else if(!awaitingStateAck){frame=std::move(latest);latest.clear();frameIsState=!frame.empty();}
            offset=0;
        }
        if(frame.empty())return;
        int sent=send(s,frame.data()+offset,static_cast<int>(frame.size()-offset),0);
        if(sent==SOCKET_ERROR){if(WSAGetLastError()==WSAEWOULDBLOCK)return;throw std::runtime_error("TCP send failed");}
        if(sent==0)throw std::runtime_error("TCP peer closed");
        offset+=static_cast<size_t>(sent);
        if(offset==frame.size()){if(frameIsState)awaitingStateAck=true;frame.clear();offset=0;}
    }
};
class Pacer {
    HANDLE timer_=CreateWaitableTimerExW(nullptr,nullptr,0x00000002,TIMER_ALL_ACCESS);
public:
    ~Pacer(){if(timer_)CloseHandle(timer_);}
    void wait(){
        if(!timer_){std::this_thread::sleep_for(std::chrono::milliseconds(1));return;}
        LARGE_INTEGER due{};due.QuadPart=-10000;
        if(!SetWaitableTimer(timer_,&due,0,nullptr,nullptr,FALSE))throw std::runtime_error("Event-loop timer failed");
        WaitForSingleObject(timer_,10);
    }
};
}
int main(int argc,char**argv) {
    SOCKET listener=INVALID_SOCKET,client=INVALID_SOCKET;
    std::unique_ptr<wp::Link> link;
    std::unique_ptr<wp::AsyncDiagnostics> diagnostics;
    std::unique_ptr<wp::Core> core;
    auto origin=Clock::now();auto ms=[&]{return std::chrono::duration<double,std::milli>(Clock::now()-origin).count();};
    bool winsock=false;
    try {
        wp::Options options;std::string com="COM5",logPath;int baud=9600,tcpPort=49305;bool simulation=false;
        std::optional<double> ax,ay;
        double idleExitMs=0,idleSince=0;
        for(int i=1;i<argc;++i) {
            std::string a=argv[i];auto value=[&]()->std::string{if(++i>=argc)throw std::runtime_error("Missing argument for "+a);return argv[i];};
            auto integerValue=[&](){double n=wp::numeric(value());if(n<0||n>65535||n!=std::floor(n))throw std::runtime_error("Invalid integer option");return static_cast<int>(n);};
            if(a=="--enable-motion")options.motion=true;
            else if(a=="--simulate")simulation=true;
            else if(a=="--idle-exit-ms")idleExitMs=wp::numeric(value());
            else if(a=="--com")com=value();
            else if(a=="--baud")baud=integerValue();
            else if(a=="--tcp-port")tcpPort=integerValue();
            else if(a=="--poll-ms")options.pollMs=wp::numeric(value());
            else if(a=="--radius-um")options.radiusUm=wp::numeric(value());
            else if(a=="--anchor-x")ax=wp::numeric(value());
            else if(a=="--anchor-y")ay=wp::numeric(value());
            else if(a=="--log")logPath=value();
            else if(a=="--help") {std::cout<<"proscan-service [--enable-motion] [--simulate] [--com COM5] [--baud 9600|38400] [--tcp-port 49305] [--poll-ms 200] [--radius-um 0] [--anchor-x um --anchor-y um] [--idle-exit-ms 0] [--log file.jsonl]\nRead-only by default. Never homes, zeros, changes settings, or replays moves.\n";return 0;}
            else throw std::runtime_error("Unknown option "+a);
        }
        if((baud!=9600&&baud!=38400)||tcpPort<1024||tcpPort>65535||options.pollMs<30||options.pollMs>250||(options.radiusUm!=0&&(options.radiusUm<100||options.radiusUm>1000000))||ax.has_value()!=ay.has_value())throw std::runtime_error("Invalid configuration arguments");
        if(idleExitMs<0 || idleExitMs>60000)throw std::runtime_error("Invalid idle exit timeout");
        if(ax)options.anchor=std::make_pair(*ax,*ay);
        WSADATA ws{};if(WSAStartup(MAKEWORD(2,2),&ws))throw std::runtime_error("WSAStartup failed");winsock=true;
        listener=socket(AF_INET,SOCK_STREAM,IPPROTO_TCP);if(listener==INVALID_SOCKET)throw std::runtime_error("Socket creation failed");
        BOOL exclusive=TRUE;setsockopt(listener,SOL_SOCKET,SO_EXCLUSIVEADDRUSE,reinterpret_cast<char*>(&exclusive),sizeof(exclusive));
        sockaddr_in address{};address.sin_family=AF_INET;address.sin_addr.s_addr=htonl(INADDR_LOOPBACK);address.sin_port=htons(static_cast<u_short>(tcpPort));
        // Bind before opening COM5: a second service must fail without touching hardware.
        if(bind(listener,reinterpret_cast<sockaddr*>(&address),sizeof(address))||listen(listener,1))throw std::runtime_error("Localhost port unavailable; is the service already running?");
        nonblocking(listener);
        if(simulation)link=std::make_unique<wp::Simulator>();else link=std::make_unique<wp::WindowsLink>(com,baud);
        if(!logPath.empty()) {
            auto log=std::make_shared<std::ofstream>(logPath,std::ios::app);
            if(!*log)throw std::runtime_error("Cannot open log file");
            diagnostics=std::make_unique<wp::AsyncDiagnostics>([log](const std::string& s){
                *log<<s;if(!*log)throw std::runtime_error("Diagnostic log write failed");
            });
        }
        Output output;bool overflow=false;
        core=std::make_unique<wp::Core>(*link,options,[&](const std::string& s){
            if(diagnostics)diagnostics->enqueue(s);
            if(client!=INVALID_SOCKET){try{output.add(s);}catch(...){overflow=true;}}
        },newSession);
        wp::Framer input('\n',512);
        auto disconnect=[&]{if(client!=INVALID_SOCKET){closesocket(client);client=INVALID_SOCKET;core->client(false,ms());}input.clear();output.clear();overflow=false;};
        std::signal(SIGINT,interrupt);std::signal(SIGTERM,interrupt);
        Pacer pacer;
        std::cout<<"ProScan service: 127.0.0.1:"<<tcpPort<<" "<<(simulation?"SIMULATED":com)<<" baud="<<baud<<" motion="<<(options.motion?"enabled":"read-only")<<std::endl;
        while(running) {
            // Managed instances retire only after controller stop/release completes.
            // The grace period also permits a WP client reset without process churn.
            if(client==INVALID_SOCKET && !core->servicingController()) {
                if(idleSince<0)idleSince=ms();
                if(idleExitMs>0 && ms()-idleSince>=idleExitMs)break;
            } else idleSince=-1;
            if (!core->servicingController()) {
                fd_set readable;
                FD_ZERO(&readable);
                FD_SET(listener, &readable);
                timeval timeout{1, 0}; // Wake periodically to observe shutdown.
                int ready = select(0, &readable, nullptr, nullptr, &timeout);
                if (!running) break;
                if (ready == SOCKET_ERROR) throw std::runtime_error("Listener wait failed");
                if (ready == 0) continue;
            }
            if(auto* sim=dynamic_cast<wp::Simulator*>(link.get()))sim->now=ms();
            // Let a disconnected client's stop finish before admitting a new client.
            SOCKET newcomer=client!=INVALID_SOCKET || !core->servicingController()
                ? accept(listener,nullptr,nullptr) : INVALID_SOCKET;
            if(newcomer!=INVALID_SOCKET){if(client!=INVALID_SOCKET)closesocket(newcomer);else{client=newcomer;nonblocking(client);BOOL yes=TRUE;setsockopt(client,IPPROTO_TCP,TCP_NODELAY,reinterpret_cast<char*>(&yes),sizeof(yes));core->client(true,ms());core->publish();}}
            if(client!=INVALID_SOCKET) {
                char bytes[2048];int count=recv(client,bytes,sizeof(bytes),0);
                if(count==0||(count==SOCKET_ERROR&&WSAGetLastError()!=WSAEWOULDBLOCK))disconnect();
                else if(count>0) {
                    try {
                        auto lines=input.feed(std::string(bytes,count));
                        if(lines.size()>32)throw std::runtime_error("Command flood");
                        // Stops in a received batch are handled before any moves in that batch.
                        std::vector<wp::Command> commands;for(const auto& line:lines)commands.push_back(wp::parseCommand(line));
                        auto stop=std::find_if(commands.rbegin(),commands.rend(),[](const wp::Command& c){return c.op=="STOP";});
                        if(stop!=commands.rend())core->command(*stop,ms());
                        for(const auto& c:commands)if(c.op!="STOP"){
                            if(c.op=="ACK")output.awaitingStateAck=false;
                            core->command(c,ms());
                        }
                    }catch(const std::exception& e){std::cerr<<"Client protocol fault: "<<e.what()<<std::endl;disconnect();}
                }
            }
            core->tick(ms());
            if(overflow)disconnect();
            if(client!=INVALID_SOCKET){try{output.sendTo(client);}catch(...){disconnect();}}
            pacer.wait();
        }
        core->shutdown(ms());
        if(client!=INVALID_SOCKET)closesocket(client);
        closesocket(listener);WSACleanup();return 0;
    } catch(const std::exception& e) {
        if(core)core->shutdown(ms());
        if(client!=INVALID_SOCKET)closesocket(client);
        if(listener!=INVALID_SOCKET)closesocket(listener);
        if(winsock)WSACleanup();std::cerr<<e.what()<<std::endl;return 1;
    }
}
