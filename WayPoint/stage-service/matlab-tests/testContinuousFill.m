function testContinuousFill()
    addpath('models','planning','scanning');
    scene=WPDesignScene;
    scene.addPolygon([0 0;20 0;20 20;0 20;NaN NaN;5 5;5 15;15 15;15 5],[-2 0]);
    scene.setPolygonFill(1,true);
    cfg=struct('ZStep_um',1,'BeamWaist_um',.8,'BeamOverlap',0,'XYResolution_um',.5, ...
        'FOV_um',150,'Zoom',1,'ScanSpeed_mm_s',80,'Power_pct',0,'ContinuousFill',true);
    plan=wpBuildDesignContourPlan(scene,1,cfg);
    assert(plan.Strokes==3);
    [first,~,~,~,firstSpeeds]=wpChannelLayerPaths(plan.Tiles,1,true);
    [last,~,~,~,lastSpeeds]=wpChannelLayerPaths(plan.Tiles,3,true);
    assert(numel(first)==1&&isequal(first,last)&&isequal(firstSpeeds,lastSpeeds));
    [paths,counts,segments,~,speeds]=wpChannelLayerPaths(plan.Tiles,1,true);
    assert(sum(counts)==size(segments,1)&&any(speeds{1}==1000));
    [p,v]=wpContinuousStroke({[0 0;10 0],[30 0;20 0]},80,1000);
    assert(isequal(p,[0 0;10 0;20 0;30 0])&&isequal(v,[80;1000;80]));
    [xy,fs,duration]=wpSampleVariableSpeedPath(p,v,.5);
    assert(abs(duration-(20/80000+10/1000000))<1e-12);
    assert(all(isfinite(xy),'all')&&abs(size(xy,1)/fs-duration)<1e-12);
    [xy,~,duration]=wpSampleVariableSpeedPath([0 0;0 0;10 0],[1000;80],.5);
    assert(size(xy,1)==20&&abs(duration-10/80000)<1e-12);
    p=[0 0;1000 0;1000 1e-14;999 1e-14];
    [filtered,s]=wpPathArcLength(p);
    assert(numel(s)==3&&all(diff(s)>0));
    xy=interp1(s,filtered,[500;1000.5],'linear');
    assert(all(isfinite(xy),'all'));
    [xy,~,duration]=wpSampleVariableSpeedPath(p,[80;1000;80],1);
    assert(all(isfinite(xy),'all')&&abs(duration-1001/80000)<1e-12);
    fprintf('PASS continuous fill, direction, timing, zero-length edges, extrusion reuse\n');
end
