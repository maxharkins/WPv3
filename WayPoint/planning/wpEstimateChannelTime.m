function estimate=wpEstimateChannelTime(plan,imageGrabs,secondsPerGrab,imageMotion)
% Walk the actual continuous layer playback without accessing hardware.
    if nargin<2,imageGrabs=0;end
    if nargin<3,secondsPerGrab=NaN;end
    if nargin<4,imageMotion=[0 0];end
    waveform=0;groups=0;traversalTotal=0;
    ops=struct('blank',@()[],'moveXY',@(~)[],'moveZ',@(~)[], ...
        'assertXY',@(~)[],'expose',@measure);
    wpExecuteChannelPlan(plan,ops,@()false,@(~)[]);
    layers=sum(arrayfun(@(t)numel(t.Z),plan.Tiles));
    motion=numel(plan.Tiles)+0.7*layers;
    range=waveform+motion+groups*[0.05 0.2];
    imageRange=[0 0];
    if imageGrabs>0
        if isfinite(secondsPerGrab)&&secondsPerGrab>0
            imageRange=imageGrabs*(secondsPerGrab+[0.7 2])+imageMotion;
        else,imageRange=[NaN NaN];end
    end
    estimate=struct('Traversal_s',traversalTotal,'Holds_s',groups*.004,'Motion_s',motion, ...
        'SetupRange_s',groups*[.05 .2],'Waveform_s',waveform,'WaveformGroups',groups,'ZMoves',layers, ...
        'AblationRange_s',range,'ImageGrabs',imageGrabs,'ImagingRange_s',imageRange, ...
        'TotalRange_s',range+imageRange,'Assumptions', ...
        'Uncalibrated: 50-200 ms/waveform setup, 0.7 s/Z move, 1 s/XY move; imaging adds 0.7-2 s/grab.');
    function measure(path)
        distance=sum(vecnorm(diff(path),2,2));
        if isfield(plan.Config,'ScanSpeed_mm_s'),traversal=distance/(1000*plan.Config.ScanSpeed_mm_s);
        else,traversal=distance/plan.Sampling_um*plan.Config.Dwell_s;end
        traversalTotal=traversalTotal+traversal;
        waveform=waveform+traversal+0.004;
        groups=groups+1;
    end
end
