#include "route.hpp"
#include <iostream>
#include <random>
#include <set>
void require(bool ok,const char* message) {if(!ok) throw std::runtime_error(message);}
void check(const std::vector<wpvisit::Point>& pts,const wpvisit::Point* start) {
    const auto greedy=wpvisit::solve(pts,start,0);
    auto ids=greedy.order;std::sort(ids.begin(),ids.end());
    for(size_t i=0;i<ids.size();++i) require(ids[i]==i,"Not a permutation");
    std::vector<bool> visited(pts.size(),false);
    wpvisit::Point previous;
    if(start) previous=*start;
    else if(!pts.empty()) previous=*std::min_element(pts.begin(),pts.end(),[](auto a,auto b){return a[0]<b[0] || (a[0]==b[0] && a[1]>b[1]);});
    for(auto id:greedy.order) {
        double minimum=INFINITY;
        for(size_t i=0;i<pts.size();++i) if(!visited[i]) minimum=std::min(minimum,wpvisit::distance(previous,pts[i]));
        require(std::abs(wpvisit::distance(previous,pts[id])-minimum)<=1e-10*std::max(1.,minimum),"Nearest neighbor is not exact");
        previous=pts[id];visited[id]=true;
    }
    const auto improved=wpvisit::solve(pts,start,2);
    require(improved.order.empty() || improved.order[0]==greedy.order[0],"First visit moved");
    require(improved.length<=greedy.length+1e-9*std::max(1.,greedy.length),"2-opt length increased");
    ids=improved.order;std::sort(ids.begin(),ids.end());
    for(size_t i=0;i<ids.size();++i) require(ids[i]==i,"2-opt lost point");
}
int main() {
    try {
        wpvisit::Point start{0,0};
        check({},nullptr);check({{2,3}},&start);
        check({{1,1},{1,1},{0,0},{0,0},{-3,8}},nullptr);
        check(std::vector<wpvisit::Point>(1000,{0,0}),nullptr);
        std::mt19937_64 rng(17);std::uniform_real_distribution<double> u(-1000,1000);
        std::vector<wpvisit::Point> points(400);
        for(auto& p:points) p={u(rng),u(rng)};
        check(points,&start);check(points,nullptr);
        std::vector<wpvisit::Point> line;
        for(size_t i=0;i<1000;++i) line.push_back({double(i),4});
        check(line,nullptr);
        std::vector<wpvisit::Point> large(100000);
        for(auto& p:large) p={u(rng),u(rng)};
        const auto result=wpvisit::solve(large,nullptr,2);
        auto ids=result.order;std::sort(ids.begin(),ids.end());
        for(size_t i=0;i<ids.size();++i) require(ids[i]==i,"Large route not a permutation");
        std::cout<<"PASS: exact nearest neighbors, duplicate points, collinear data, fixed start, non-increasing 2-opt\n";
        std::cout<<"BENCHMARK: 100000 2D points, "<<result.seconds<<" seconds, "<<result.rebuilds<<" tree rebuilds\n";
    } catch(const std::exception& e) {std::cerr<<e.what()<<"\n";return 1;}
}
