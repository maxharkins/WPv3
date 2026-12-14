#include "mex.h"
#include "route.hpp"
void mexFunction(int nlhs,mxArray* plhs[],int nrhs,const mxArray* prhs[]) {
    if(nrhs!=4 || nlhs<1 || nlhs>2)
        mexErrMsgIdAndTxt("WPRoute:Arguments","Use the get2DHamiltonianPath MATLAB wrapper.");
    if(!mxIsDouble(prhs[0]) || mxIsComplex(prhs[0]) || mxIsSparse(prhs[0]) ||
       mxGetNumberOfDimensions(prhs[0])!=2 || mxGetN(prhs[0])!=2)
        mexErrMsgIdAndTxt("WPRoute:Points","Expected a full real double Nx2 matrix.");
    for(int k=1;k<4;++k) if(!mxIsDouble(prhs[k]) || mxIsComplex(prhs[k]) || mxIsSparse(prhs[k]))
        mexErrMsgIdAndTxt("WPRoute:Arguments","Invalid native argument type.");
    const auto startCount=mxGetNumberOfElements(prhs[1]);
    if((startCount!=0 && startCount!=2) || mxGetNumberOfElements(prhs[2])!=1 || mxGetNumberOfElements(prhs[3])!=1)
        mexErrMsgIdAndTxt("WPRoute:Arguments","Invalid start or improvement arguments.");
    double passes=mxGetScalar(prhs[2]),window=mxGetScalar(prhs[3]);
    if(!std::isfinite(passes) || passes<0 || passes>5 || passes!=std::floor(passes) ||
       !std::isfinite(window) || window<0 || window>128 || window!=std::floor(window))
        mexErrMsgIdAndTxt("WPRoute:Arguments","Invalid improvement bounds.");
    try {
        const auto n=mxGetM(prhs[0]);const auto data=mxGetDoubles(prhs[0]);
        std::vector<wpvisit::Point> points(n);
        for(size_t i=0;i<n;++i) points[i]={data[i],data[i+n]};
        wpvisit::Point start;
        if(startCount) {auto s=mxGetDoubles(prhs[1]);start={s[0],s[1]};}
        auto route=wpvisit::solve(points,startCount?&start:nullptr,size_t(passes),size_t(window));
        plhs[0]=mxCreateDoubleMatrix(n,1,mxREAL);
        auto order=mxGetDoubles(plhs[0]);
        for(size_t i=0;i<n;++i) order[i]=double(route.order[i]+1);
        if(nlhs>1) {
            plhs[1]=mxCreateDoubleMatrix(1,5,mxREAL);auto stats=mxGetDoubles(plhs[1]);
            stats[0]=route.length;stats[1]=route.initialLength;stats[2]=route.startTravel;
            stats[3]=route.seconds;stats[4]=double(route.rebuilds);
        }
    } catch(const std::exception& e) {mexErrMsgIdAndTxt("WPRoute:Native","%s",e.what());}
}
