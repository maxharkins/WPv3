#include "mex.h"
#include <algorithm>
#include <cmath>
#include <limits>
#include <vector>

void mexFunction(int nlhs,mxArray* out[],int nrhs,const mxArray* in[]) {
    if(nrhs!=4 || nlhs<1 || nlhs>4) mexErrMsgIdAndTxt("WPRaster:Arguments","Expected rectangles, pitch, start, origin.");
    const auto n=mxGetM(in[0]);
    if(!mxIsDouble(in[0]) || mxIsComplex(in[0]) || mxIsSparse(in[0]) || mxGetN(in[0])!=4 ||
       !mxIsDouble(in[1]) || mxGetNumberOfElements(in[1])!=1 ||
       !mxIsDouble(in[2]) || (mxGetNumberOfElements(in[2])!=0 && mxGetNumberOfElements(in[2])!=2) ||
       !mxIsDouble(in[3]) || mxGetNumberOfElements(in[3])!=1)
        mexErrMsgIdAndTxt("WPRaster:Arguments","Invalid native raster arguments.");
    const double* r=mxGetDoubles(in[0]);
    const double pitch=mxGetScalar(in[1]), origin=mxGetScalar(in[3]);
    const double* start=mxGetDoubles(in[2]);
    if(!(pitch>0) || !std::isfinite(pitch) || !std::isfinite(origin))
        mexErrMsgIdAndTxt("WPRaster:Arguments","Invalid pitch or origin.");
    struct Row { double left,right,cy,first; size_t count; bool fallback; };
    std::vector<Row> rows;rows.reserve(n);size_t total=0;
    for(size_t i=0;i<n;++i) {
        double cx=r[i],cy=r[i+n],w=r[i+2*n],h=r[i+3*n];
        double left=cx-w/2,right=cx+w/2,low=cy-h/2,high=cy+h/2;
        if(!std::isfinite(left)||!std::isfinite(right)||!std::isfinite(low)||!std::isfinite(high)||
           !(right>left)||!(high>low)) mexErrMsgIdAndTxt("WPRaster:Rectangles","Invalid rectangle bounds.");
        double first=std::ceil((low-origin)/pitch-.5),last=std::ceil((high-origin)/pitch-.5)-1;
        if(!std::isfinite(first)||!std::isfinite(last)||std::abs(first)>9007199254740992. || std::abs(last)>9007199254740992.)
            mexErrMsgIdAndTxt("WPRaster:Size","Hatch indices exceed exact range.");
        bool fallback=last<first;
        double count=fallback?1:last-first+1;
        if(count>double(std::numeric_limits<size_t>::max()/2-total)) mexErrMsgIdAndTxt("WPRaster:Size","Raster too large.");
        rows.push_back({left,right,cy,first,size_t(count),fallback});total+=size_t(count);
    }
    out[0]=mxCreateDoubleMatrix(total*2,2,mxREAL);
    double* path=mxGetDoubles(out[0]);
    if(nlhs>1) out[1]=mxCreateDoubleMatrix(n,1,mxREAL);
    if(nlhs>2) out[2]=mxCreateDoubleMatrix(n,2,mxREAL);
    if(nlhs>3) out[3]=mxCreateLogicalMatrix(n,1);
    double* counts=nlhs>1?mxGetDoubles(out[1]):nullptr;
    double* ranges=nlhs>2?mxGetDoubles(out[2]):nullptr;
    mxLogical* fallbackOut=nlhs>3?mxGetLogicals(out[3]):nullptr;
    bool hasPrevious=mxGetNumberOfElements(in[2])==2;double px=hasPrevious?start[0]:0,py=hasPrevious?start[1]:0;
    size_t cursor=0;
    for(size_t i=0;i<n;++i) {
        const auto& a=rows[i];
        double y0=a.fallback?a.cy:origin+(a.first+.5)*pitch;
        double y1=a.fallback?a.cy:origin+(a.first+double(a.count)-.5)*pitch;
        double xs[4]={a.left,a.right,a.left,a.right},ys[4]={y0,y0,y1,y1};
        int entry=0;
        if(hasPrevious) {
            double best=std::numeric_limits<double>::infinity();
            for(int k=0;k<4;++k) {
                double d=std::hypot(xs[k]-px,ys[k]-py);
                if(d<best){best=d;entry=k;}
            }
        }
        if(counts)counts[i]=double(a.count);
        if(ranges){ranges[i]=double(cursor+1);ranges[i+n]=double(cursor+2*a.count);}
        if(fallbackOut)fallbackOut[i]=a.fallback;
        for(size_t j=0;j<a.count;++j) {
            double y=a.fallback?a.cy:origin+(a.first+double(entry>=2?a.count-1-j:j)+.5)*pitch;
            bool leftFirst=((j%2)==0)==((entry%2)==0);
            path[cursor]=leftFirst?a.left:a.right;path[cursor+total*2]=y;++cursor;
            path[cursor]=leftFirst?a.right:a.left;path[cursor+total*2]=y;++cursor;
        }
        px=path[cursor-1];py=path[cursor-1+total*2];hasPrevious=true;
    }
}
