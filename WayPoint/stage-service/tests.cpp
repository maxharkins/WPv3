#include "simulator.hpp"
#include "async_diagnostics.hpp"
#include <iostream>
#include <memory>
#include <future>

namespace {
void require(bool ok,const std::string& message){if(!ok)throw std::runtime_error(message);}
template<class F>void throws(F f,const std::string& message){bool failed=false;try{f();}catch(...){failed=true;}require(failed,message);}
struct Rig {
    wp::Simulator sim;wp::Options options;
    std::vector<std::string> messages;std::unique_ptr<wp::Core> core;
    double now=0;int generation=0;
    explicit Rig(bool motion=true,bool bounded=true) {
        options.motion=motion;
        options.radiusUm=bounded?10000:0; // Optional test box, disabled in normal operation.
        core=std::make_unique<wp::Core>(sim,options,[&](const std::string&s){messages.push_back(s);},[&]{return "session"+std::to_string(++generation);});
    }
    void advance(double ms){double end=now+ms;while(now<end){now+=2;sim.now=now;core->tick(now);}}
    void connect(){core->client(true,now);advance(1200);require(core->connected(),"Configuration/fragmented multiline handshake");}
    void command(std::string id,std::string tail){core->command(wp::parseCommand("WP1 "+core->session()+" "+id+" "+tail),now);}
    bool event(const std::string&id,const std::string&phase){for(auto&s:messages)if(s.find("\"id\":\""+id+"\"")!=std::string::npos&&s.find("\"phase\":\""+phase+"\"")!=std::string::npos)return true;return false;}
    size_t moves(){return std::count_if(sim.sent.begin(),sim.sent.end(),[](const std::string&s){return s.rfind("G,",0)==0;});}
};
}
int main(){try {
    {
        std::promise<void> entered,release;
        auto enteredFuture=entered.get_future();auto released=release.get_future().share();
        std::atomic<bool> first{true};
        wp::AsyncDiagnostics log([&](const std::string&){
            if(first.exchange(false)){entered.set_value();released.wait();}
        },64);
        log.enqueue("initial");
        bool started=enteredFuture.wait_for(std::chrono::seconds(2))==std::future_status::ready;
        if(!started){release.set_value();require(false,"Diagnostic writer did not start");}
        auto producer=std::async(std::launch::async,[&]{for(int i=0;i<10000;i++)log.enqueue(std::string(32,'x'));});
        bool finished=producer.wait_for(std::chrono::milliseconds(500))==std::future_status::ready;
        release.set_value();producer.get();
        require(finished,"Blocked diagnostic disk must not block the control producer");
        require(log.dropped()>0,"Diagnostic queue must remain bounded under a stalled disk");
        std::cout<<"PASS: blocked diagnostic sink cannot block producer; backlog remains bounded\n";
    }
    {
        Rig r(true,false);r.connect();r.command("1","MOVE ABS -11000 -30000 100");r.advance(100);
        require(r.moves()==1,"Normal operation must not retain the initial benchmark box");
        require(r.messages.back().find("\"software_bounds_um\":null")!=std::string::npos,"Disabled bounds reported explicitly");
    }
    {
        wp::Framer f('\r',16);require(f.feed("12,").empty(),"Partial frame retained");
        auto lines=f.feed("34\r0\r");require(lines.size()==2&&lines[0]=="12,34"&&lines[1]=="0","Coalesced frames");
        throws([&]{f.feed(std::string(17,'x'));},"Frame size bounded");
        for(auto text:{"WP1 s 1 MOVE ABS nan 0 0","WP1 s 1 MOVE ABS 0 inf 0","WP1 s 1 MOVE ABS 1 2 -1","WP1 s 0 STOP","WP1 s 1 MOVE ABS 0 0 0 extra"})
            throws([&]{wp::parseCommand(text);},"Reject malformed command");
        require(wp::jsonQuote("a\r\"\\") == "\"a\\r\\\"\\\\\"","JSON escaping");
    }
    {
        Rig r(false);r.connect();r.command("1","MOVE ABS 8697 -2412 100");r.advance(500);
        require(r.event("1","rejected")&&r.moves()==0,"Read-only mode never dispatches motion");
    }
    {
        Rig r;r.connect();r.command("1","MOVE ABS 8697 -2412 100");r.command("2","MOVE ABS 8797 -2412 100");
        r.advance(1000);require(r.event("1","completed")&&r.event("2","rejected"),"Completion and busy rejection");
        require(r.moves()==1,"Exactly one dispatch");r.command("1","MOVE ABS 8697 -2412 100");r.advance(100);require(r.moves()==1,"Duplicate never replayed");
        r.command("3","MOVE REL -100 0 100");r.advance(1000);require(r.event("3","completed"),"Relative move completes");
        require(std::abs(r.sim.position().first-8597)<0.01,"Relative target resolved from reported position");
        r.command("4","MOVE ABS 999999 0 100");require(r.event("4","rejected"),"Software bounds reject travel");
    }
    {
        Rig r;r.connect();r.command("1","MOVE REL 1000 0 100");r.advance(60);r.command("2","STOP");r.advance(1000);
        require(r.event("1","stopped")&&!r.event("1","completed")&&r.event("2","stopped"),"Stop cancels completion");
        require(r.sim.position().first<9597,"Controlled stop before target");
    }
    {
        Rig r;r.connect();r.command("1","MOVE REL 1000 0 100");r.command("2","STOP");r.advance(500);
        require(r.moves()==0&&r.event("1","stopped"),"Stop cancels undispatched move");
    }
    {
        Rig r;r.connect();r.command("1","MOVE REL 1000 0 100");r.advance(50);r.sim.offline=true;r.advance(20);
        require(r.event("1","unknown"),"Disconnect invalidates active move");
        size_t count=r.moves();std::string previous=r.core->session();r.sim.offline=false;r.advance(2300);
        require(r.core->connected()&&r.core->session()!=previous&&r.moves()==count,"Reconnect refreshes without replay");
        r.core->command(wp::parseCommand("WP1 "+previous+" 2 MOVE REL 1 0 0"),r.now);r.advance(100);
        require(r.moves()==count,"Old session cannot dispatch");
    }
    {
        Rig r;r.connect();r.command("1","MOVE REL 1000 0 100");r.advance(30);r.sim.timeout=true;r.advance(600);
        require(r.event("1","unknown")&&!r.event("1","completed"),"Missing serial reply is unknown, never success");
    }
    {
        Rig r;r.connect();r.sim.malformed=true;r.advance(200);
        require(!r.core->connected(),"Malformed reply invalidates session");
    }
    {
        Rig r;r.connect();r.command("1","MOVE REL 1000 0 100");r.advance(50);r.core->client(false,r.now);r.advance(500);
        require(r.event("1","stopped")&&!r.event("1","completed"),"Client disconnect stops active motion");
        require(!r.core->servicingController(),"Release controller after confirming disconnect stop");
    }
    {
        Rig r;r.advance(5000);
        require(r.sim.sent.empty()&&!r.core->servicingController(),"No discovery or polling before a client connects");
        r.connect();
        auto previousSession=r.core->session();
        auto commandCount=r.sim.sent.size();
        r.core->client(false,r.now);r.advance(5000);
        require(r.sim.sent.size()==commandCount&&!r.core->servicingController(),"Idle disconnect releases controller without issuing serial commands");
        r.sim.joystick(8620,-2400);
        r.connect();
        require(r.core->session()!=previousSession&&r.moves()==0,"Reconnect discovers a fresh session without dispatching motion");
        require(r.messages.back().find("[8620,-2400]")!=std::string::npos,"Reconnect reads position after offline joystick movement");
    }
    {
        Rig r;r.connect();size_t count=r.moves();r.sim.joystick(8620,-2400);r.advance(500);
        require(r.moves()==count,"Joystick tracking never commands motion");
        require(r.messages.back().find("[8620,-2400]")!=std::string::npos,"Joystick position published");
    }
    std::cout<<"PASS: framing, validation, multiline discovery, read-only, motion, busy, deduplication, bounds, relative, stop, disconnect, timeout, malformed replies, reconnect, joystick\n";
    return 0;
}catch(const std::exception&e){std::cerr<<"FAIL: "<<e.what()<<'\n';return 1;}}
