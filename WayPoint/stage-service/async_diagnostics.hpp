#pragma once
#include <atomic>
#include <condition_variable>
#include <deque>
#include <functional>
#include <mutex>
#include <string>
#include <thread>

namespace wp {
// Diagnostic output is best effort. It must never hold up serial/TCP control.
// The worker owns the sink; the producer never waits for disk or for its lock.
class AsyncDiagnostics {
    std::function<void(const std::string&)> sink_;
    const size_t maxBytes_;
    std::mutex gate_;
    std::condition_variable wake_;
    std::deque<std::string> queue_;
    size_t bytes_=0;
    bool stopping_=false;
    std::atomic<size_t> dropped_{0},failures_{0};
    std::thread worker_;
    void run() {
        size_t reportedDrops=0;
        for (;;) {
            std::string line;
            {
                std::unique_lock<std::mutex> lock(gate_);
                wake_.wait(lock,[&]{return stopping_||!queue_.empty();});
                if(queue_.empty())return;
                line=std::move(queue_.front());queue_.pop_front();bytes_-=line.size();
            }
            try {
                size_t lost=dropped_.load();
                if(lost!=reportedDrops) {
                    sink_("{\"type\":\"diagnostic\",\"dropped_total\":"+std::to_string(lost)+"}\n");
                    reportedDrops=lost;
                }
                sink_(line);
            } catch (...) { ++failures_; }
        }
    }
public:
    explicit AsyncDiagnostics(std::function<void(const std::string&)> sink,size_t maxBytes=262144)
        :sink_(std::move(sink)),maxBytes_(maxBytes),worker_([this]{run();}) {}
    AsyncDiagnostics(const AsyncDiagnostics&)=delete;
    AsyncDiagnostics& operator=(const AsyncDiagnostics&)=delete;
    void enqueue(const std::string& line) noexcept {
        try {
            std::unique_lock<std::mutex> lock(gate_,std::try_to_lock);
            if(!lock.owns_lock()||stopping_||line.size()>maxBytes_-bytes_){++dropped_;return;}
            queue_.push_back(line);bytes_+=line.size();lock.unlock();wake_.notify_one();
        } catch (...) { ++dropped_; }
    }
    size_t dropped() const {return dropped_.load();}
    size_t failures() const {return failures_.load();}
    ~AsyncDiagnostics() {
        {std::lock_guard<std::mutex> lock(gate_);stopping_=true;}
        wake_.notify_one();
        worker_.join(); // Only shutdown waits for outstanding diagnostic writes.
    }
};
}
