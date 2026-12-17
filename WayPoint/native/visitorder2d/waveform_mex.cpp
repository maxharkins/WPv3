#include "mex.h"
#include <vector>
#include <cmath>
#include <algorithm>
#include <limits>
// Inputs are validated by wpSampleMaskedPath; no hardware or MATLAB callbacks.
void mexFunction(int nlhs,mxArray** out,int nrhs,const mxArray** in) {
    if(nrhs!=6 || nlhs!=4) mexErrMsgIdAndTxt("WPScan:NativeArguments","Expected six inputs and four outputs.");
    if(!mxIsDouble(in[0]) || mxIsComplex(in[0]) || mxGetN(in[0])!=2 || !mxIsLogical(in[1]))
        mexErrMsgIdAndTxt("WPScan:NativeArguments","Expected real double XY and logical edge mask.");
    const size_t rows=mxGetM(in[0]);
    if(rows<2 || mxGetNumberOfElements(in[1])!=rows-1) mexErrMsgIdAndTxt("WPScan:Segments","Invalid edge mask.");
    const double* xy=mxGetDoubles(in[0]); const mxLogical* on=mxGetLogicals(in[1]);
    double spacing=mxGetScalar(in[2]),period=mxGetScalar(in[3]),lead=mxGetScalar(in[4]),settle=mxGetScalar(in[5]);
    if(!(spacing>0 && period>0 && lead>=0 && settle>=0) || !std::isfinite(spacing+period+lead+settle))
        mexErrMsgIdAndTxt("WPScan:NativeArguments","Invalid timing.");
    std::vector<size_t> ids; std::vector<double> edges(1,0);
    for(size_t i=0;i+1<rows;++i) {
        double len=std::hypot(xy[i+1]-xy[i],xy[rows+i+1]-xy[rows+i]);
        if(!std::isfinite(len)) mexErrMsgIdAndTxt("WPScan:Segments","Nonfinite path.");
        if(len>0){ids.push_back(i);edges.push_back(edges.back()+len);}
    }
    if(ids.empty()) mexErrMsgIdAndTxt("WPScan:Empty","Path has no length.");
    double total=edges.back(),nd=std::max(2.0,std::ceil(total/spacing)),ld=std::round(lead/period),hd=std::max(1.0,std::ceil(settle/period));
    if(!std::isfinite(nd+ld+hd) || nd+ld+2*hd>double(std::numeric_limits<size_t>::max()/16))
        mexErrMsgIdAndTxt("WPScan:Size","Waveform too large.");
    size_t n=size_t(nd),l=size_t(ld),h=size_t(hd),head=h+l,count=n+head+h;
    double step=total/n;
    out[0]=mxCreateDoubleMatrix(count,2,mxREAL); out[1]=mxCreateLogicalMatrix(count,1);
    double* dst=mxGetDoubles(out[0]); mxLogical* mask=mxGetLogicals(out[1]);
    std::vector<unsigned char> mid(n);
    size_t e=0;
    for(size_t j=0;j<n;++j){
        double s=(j+.5)*step; while(e+1<ids.size() && s>=edges[e+1]) ++e;
        size_t i=ids[e]; double f=(s-edges[e])/(edges[e+1]-edges[e]);
        dst[head+j]=xy[i]+f*(xy[i+1]-xy[i]);
        dst[count+head+j]=xy[rows+i]+f*(xy[rows+i+1]-xy[rows+i]); mid[j]=on[i];
    }
    for(size_t k=0;k<ids.size();++k) if(!on[ids[k]]) {
        size_t first=std::min(n,size_t(std::floor(edges[k]/step)));
        size_t last=std::min(n,size_t(std::ceil(edges[k+1]/step)));
        std::fill(mid.begin()+first,mid.begin()+last,0);
    }
    for(size_t j=0;j<head;++j){dst[j]=xy[0];dst[count+j]=xy[rows];}
    for(size_t j=head+n;j<count;++j){dst[j]=xy[rows-1];dst[count+j]=xy[2*rows-1];}
    for(size_t j=0;j<n;++j) mask[h+j]=mid[j]; // beam lead advances mask only
    out[2]=mxCreateDoubleScalar(total);out[3]=mxCreateDoubleScalar(step);
}
