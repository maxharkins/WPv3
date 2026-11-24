#pragma once
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <winsock2.h>
#include <windows.h>
#include "core.hpp"
#include <array>
#include <memory>

namespace wp {
class WindowsLink : public Link {
    HANDLE port_ = INVALID_HANDLE_VALUE;
    std::string portName_; int baud_;
    struct Write {
        OVERLAPPED overlapped{}; std::string data;
        explicit Write(std::string bytes) : data(std::move(bytes)) { overlapped.hEvent=CreateEvent(nullptr,TRUE,FALSE,nullptr); }
        ~Write() { if(overlapped.hEvent) CloseHandle(overlapped.hEvent); }
    };
    std::deque<std::unique_ptr<Write>> writes_;
    OVERLAPPED read_{}; std::array<char,4096> buffer_{}; bool reading_ = false;
    static void check(BOOL ok, const char* action) {
        if (!ok) throw std::runtime_error(std::string(action)+" (Windows error "+std::to_string(GetLastError())+")");
    }
public:
    WindowsLink(std::string name, int baud) : portName_(std::move(name)), baud_(baud) {}
    ~WindowsLink() override { close(); }
    void open() override {
        close();
        port_=CreateFileA(("\\\\.\\"+portName_).c_str(),GENERIC_READ|GENERIC_WRITE,0,nullptr,OPEN_EXISTING,FILE_FLAG_OVERLAPPED,nullptr);
        if(port_==INVALID_HANDLE_VALUE) throw std::runtime_error("Cannot open "+portName_+" exclusively (Windows error "+std::to_string(GetLastError())+")");
        try {
            DCB dcb{}; dcb.DCBlength=sizeof(dcb); check(GetCommState(port_,&dcb),"GetCommState");
            dcb.BaudRate=baud_; dcb.ByteSize=8; dcb.Parity=NOPARITY; dcb.StopBits=ONESTOPBIT;
            dcb.fBinary=TRUE; dcb.fParity=FALSE; dcb.fOutxCtsFlow=FALSE; dcb.fOutxDsrFlow=FALSE;
            dcb.fDtrControl=DTR_CONTROL_DISABLE; dcb.fDsrSensitivity=FALSE; dcb.fTXContinueOnXoff=TRUE;
            dcb.fOutX=FALSE; dcb.fInX=FALSE; dcb.fErrorChar=FALSE; dcb.fNull=FALSE;
            dcb.fRtsControl=RTS_CONTROL_DISABLE; dcb.fAbortOnError=FALSE;
            check(SetCommState(port_,&dcb),"SetCommState");
            COMMTIMEOUTS timeouts{}; timeouts.ReadIntervalTimeout=MAXDWORD;
            timeouts.WriteTotalTimeoutConstant=200;
            check(SetCommTimeouts(port_,&timeouts),"SetCommTimeouts");
            check(SetupComm(port_,4096,4096),"SetupComm");
            check(PurgeComm(port_,PURGE_RXCLEAR|PURGE_TXCLEAR),"PurgeComm");
            read_={}; read_.hEvent=CreateEvent(nullptr,TRUE,FALSE,nullptr);
            if(!read_.hEvent) throw std::runtime_error("Cannot create serial event");
        } catch (...) { close(); throw; }
    }
    void close() override {
        if(port_!=INVALID_HANDLE_VALUE) {
            CancelIoEx(port_,nullptr);
            // Cancellation completion must precede release of OVERLAPPED buffers.
            if(reading_) { DWORD n=0; GetOverlappedResult(port_,&read_,&n,TRUE); }
            for(auto& w:writes_) { DWORD n=0; GetOverlappedResult(port_,&w->overlapped,&n,TRUE); }
            CloseHandle(port_); port_=INVALID_HANDLE_VALUE;
        }
        writes_.clear(); reading_=false;
        if(read_.hEvent) CloseHandle(read_.hEvent);
        read_={};
    }
    void write(const std::string& bytes) override {
        if(port_==INVALID_HANDLE_VALUE) throw std::runtime_error("Serial port closed");
        if(writes_.size()>=4) throw std::runtime_error("Serial write backlog");
        auto w=std::make_unique<Write>(bytes); DWORD n=0;
        if(!WriteFile(port_,w->data.data(),static_cast<DWORD>(w->data.size()),&n,&w->overlapped)) {
            if(GetLastError()!=ERROR_IO_PENDING) check(FALSE,"Serial WriteFile");
            writes_.push_back(std::move(w));
        } else if(n!=bytes.size()) throw std::runtime_error("Partial serial write; outcome unknown");
    }
    std::string read() override {
        for(auto it=writes_.begin();it!=writes_.end();) {
            DWORD n=0;
            if(GetOverlappedResult(port_,&(*it)->overlapped,&n,FALSE)) {
                if(n!=(*it)->data.size()) throw std::runtime_error("Partial serial write completion");
                it=writes_.erase(it);
            } else if(GetLastError()==ERROR_IO_INCOMPLETE) ++it;
            else check(FALSE,"Serial write completion");
        }
        DWORD errors=0; COMSTAT stat{}; check(ClearCommError(port_,&errors,&stat),"Serial health check");
        if(errors) throw std::runtime_error("Serial line error "+std::to_string(errors));
        DWORD n=0;
        if(reading_) {
            if(!GetOverlappedResult(port_,&read_,&n,FALSE)) {
                if(GetLastError()==ERROR_IO_INCOMPLETE) return "";
                check(FALSE,"Serial read completion");
            }
            reading_=false; return std::string(buffer_.data(),n);
        }
        ResetEvent(read_.hEvent);
        if(ReadFile(port_,buffer_.data(),static_cast<DWORD>(buffer_.size()),&n,&read_)) return std::string(buffer_.data(),n);
        if(GetLastError()!=ERROR_IO_PENDING) check(FALSE,"Serial ReadFile");
        reading_=true; return "";
    }
};
}
