#pragma once
#include <nanoflann.hpp>
#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <limits>
#include <memory>
#include <numeric>
#include <stdexcept>
#include <vector>
namespace wpvisit {
using Point=std::array<double,2>;
struct Result {
    std::vector<size_t> order;
    double initialLength=0, length=0, startTravel=0, seconds=0;
    size_t rebuilds=0;
};
inline double distance(const Point& a,const Point& b) {
    return std::hypot(a[0]-b[0],a[1]-b[1]);
}
struct Cloud {
    const std::vector<Point>& points;
    std::vector<size_t> ids;
    size_t kdtree_get_point_count() const {return ids.size();}
    double kdtree_get_pt(size_t i,size_t axis) const {return points[ids[i]][axis];}
    template<class BBOX> bool kdtree_get_bbox(BBOX&) const {return false;}
};
// Ignore visited IDs inside the search, rather than repeatedly asking for
// larger kNN lists. Stop immediately at zero distance (important for duplicates).
struct UnvisitedNearest {
    using DistanceType=double;
    const Cloud& cloud;
    const std::vector<unsigned char>& visited;
    size_t id=std::numeric_limits<size_t>::max();
    double best=std::numeric_limits<double>::infinity();
    bool full() const {return id!=std::numeric_limits<size_t>::max();}
    size_t size() const {return full()?1:0;}
    double worstDist() const {return best;}
    void sort() {}
    bool addPoint(double d,size_t local) {
        const auto original=cloud.ids[local];
        if(!visited[original] && d<best) {best=d;id=original;}
        return best!=0;
    }
};
inline Result solve(const std::vector<Point>& original,const Point* start,
                    size_t passes=2,size_t window=32) {
    const auto begin=std::chrono::steady_clock::now();
    Result result;
    const auto n=original.size();
    if(!n) return result;
    double scale=0;
    for(const auto& p:original) for(double v:p) {
        if(!std::isfinite(v)) throw std::invalid_argument("Coordinates must be finite");
        scale=std::max(scale,std::abs(v));
    }
    if(start) for(double v:*start) {
        if(!std::isfinite(v)) throw std::invalid_argument("Start coordinates must be finite");
        scale=std::max(scale,std::abs(v));
    }
    // Keep ordinary microscope coordinates unchanged, normalize extreme
    // magnitudes so squared L2 distances do not overflow/underflow.
    if(scale==0 || (scale>=1e-100 && scale<=1e100)) scale=1;
    std::vector<Point> points=original;
    if(scale!=1) for(auto& p:points) {p[0]/=scale;p[1]/=scale;}
    Cloud cloud{points,{}};
    cloud.ids.resize(n);std::iota(cloud.ids.begin(),cloud.ids.end(),size_t(0));
    using Tree=nanoflann::KDTreeSingleIndexAdaptor<
        nanoflann::L2_Simple_Adaptor<double,Cloud>,Cloud,2,size_t>;
    auto tree=std::make_unique<Tree>(2,cloud,nanoflann::KDTreeSingleIndexAdaptorParams(16));
    std::vector<unsigned char> visited(n,0);
    Point previous;
    if(start) previous={(*start)[0]/scale,(*start)[1]/scale};
    else {
        auto first=std::min_element(points.begin(),points.end(),[](const Point& a,const Point& b) {
            return a[0]<b[0] || (a[0]==b[0] && a[1]>b[1]);
        });
        previous=*first;
    }
    result.order.reserve(n);
    for(size_t i=0;i<n;++i) {
        UnvisitedNearest nearest{cloud,visited};
        tree->findNeighbors(nearest,previous.data(),nanoflann::SearchParameters(0,false));
        if(!nearest.full()) throw std::runtime_error("No unvisited point found");
        result.order.push_back(nearest.id);visited[nearest.id]=1;
        previous=points[nearest.id];
        const auto remaining=n-i-1;
        // Total rebuild sizes form a geometric series; stale points never
        // dominate the tree near the end of a large route.
        if(remaining && remaining<=cloud.ids.size()/2) {
            tree.reset();
            cloud.ids.erase(std::remove_if(cloud.ids.begin(),cloud.ids.end(),
                [&](size_t id){return visited[id]!=0;}),cloud.ids.end());
            tree=std::make_unique<Tree>(2,cloud,nanoflann::KDTreeSingleIndexAdaptorParams(16));
            ++result.rebuilds;
        }
    }
    auto routeLength=[&]() {
        double value=0;
        for(size_t i=1;i<n;++i) value+=distance(points[result.order[i-1]],points[result.order[i]]);
        return value;
    };
    result.initialLength=routeLength()*scale;
    // Bounded 2-opt, with fixed first visit and fixed maximum reversal width.
    // No NxN distances or unrestricted quadratic route search.
    for(size_t pass=0;pass<passes;++pass) {
        bool changed=false;
        for(size_t i=1;i+1<n;++i) {
            const auto end=std::min(n-1,i+window);
            for(size_t j=i+1;j<=end;++j) {
                const auto& a=points[result.order[i-1]];
                const auto& b=points[result.order[i]];
                const auto& c=points[result.order[j]];
                double before=distance(a,b),after=distance(a,c);
                if(j+1<n) {
                    const auto& d=points[result.order[j+1]];
                    before+=distance(c,d);after+=distance(b,d);
                }
                if(after<before-1e-12*std::max(before,1e-200)) {
                    std::reverse(result.order.begin()+i,result.order.begin()+j+1);changed=true;
                }
            }
        }
        if(!changed) break;
    }
    result.length=routeLength()*scale;
    if(start) result.startTravel=distance(points[result.order.front()],
        Point{(*start)[0]/scale,(*start)[1]/scale})*scale;
    result.seconds=std::chrono::duration<double>(std::chrono::steady_clock::now()-begin).count();
    return result;
}
}
