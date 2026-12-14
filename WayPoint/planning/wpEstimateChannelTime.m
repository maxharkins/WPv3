function estimate=wpEstimateChannelTime(plan,imageGrabs,secondsPerGrab,imageMotion)
% Walk the actual continuous layer playback without accessing hardware.
    if nargin<2,imageGrabs=0;end
    if nargin<3,secondsPerGrab=NaN;end
    if nargin<4,imageMotion=[0 0];end
    waveform=0;groups=0;traversalTotal=0;connectorTotal=0;
    ops=struct('blank',@()[],'moveXY',@(~)[],'moveZ',@(~)[], ...
        'assertXY',@(~)[],'expose',@measure);
    if isfield(plan.Tiles,'ContinuousScanSpeed_mm_s')
        contour=isfield(plan,'BlankBetweenSegments')&&plan.BlankBetweenSegments;
        for t=1:numel(plan.Tiles)
            for z=1:numel(plan.Tiles(t).Z)
                [paths,~,~,~,speeds,exposure]=wpChannelLayerPaths(plan.Tiles(t),z,contour);
                for k=1:numel(paths)
                    if isempty(speeds),measure(paths{k});continue;end
                    edgeTimes=vecnorm(diff(paths{k}),2,2)./(1000*speeds{k});
                    traversal=sum(edgeTimes);
                    if ~isempty(exposure),connectorTotal=connectorTotal+sum(edgeTimes(~exposure{k}));end
                    traversalTotal=traversalTotal+traversal;
                    waveform=waveform+traversal+.004;groups=groups+1;
                end
            end
        end
    elseif isfield(plan.Tiles,'LayerLength_um')&&all(arrayfun(@(t)numel(t.LayerLength_um)==numel(t.Z),plan.Tiles))
        if isfield(plan.Config,'ScanSpeed_mm_s')
            traversalTotal=sum([plan.Tiles.LayerLength_um])/(1000*plan.Config.ScanSpeed_mm_s);
        else
            traversalTotal=sum([plan.Tiles.LayerLength_um])/plan.Sampling_um*plan.Config.Dwell_s;
        end
        groups=sum([plan.Tiles.LayerStrokeCounts]);waveform=traversalTotal+groups*.004;
    else
        wpExecuteChannelPlan(plan,ops,@()false,@(~)[]);
    end
    layers=sum(arrayfun(@(t)numel(t.Z),plan.Tiles));
    motion=numel(plan.Tiles)+0.7*layers;
    range=waveform+motion+groups*[0.05 0.2];
    imageRange=[0 0];
    if imageGrabs>0
        if isfinite(secondsPerGrab)&&secondsPerGrab>0
            imageRange=imageGrabs*(secondsPerGrab+[0.7 2])+imageMotion;
        else,imageRange=[NaN NaN];end
    end
    estimate=struct('Traversal_s',traversalTotal,'ConnectorTraversal_s',connectorTotal,'Holds_s',groups*.004,'Motion_s',motion, ...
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
