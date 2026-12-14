function testDiskBackedScan()
% Geometry and cached waveform I/O; real sequencer with fake operations only.
    v=[0 0 0;40 0 0;40 30 0;0 30 0;0 0 10;40 0 10;40 30 10;0 30 10];
    f=[1 3 2;1 4 3;5 6 7;5 7 8;1 2 6;1 6 5;2 3 7;2 7 6;3 4 8;3 8 7;4 1 5;4 5 8];
    scene=WPDesignScene;id=scene.addMesh(v,f,'Disk plan box');scene.setMeshFill(id,true);
    cfg=struct('ZStep_um',3,'BeamWaist_um',.8,'BeamOverlap',0,'XYResolution_um',2, ...
        'ScanSpeed_mm_s',80,'Power_pct',0,'FOV_um',60,'Zoom',4,'TileOverlap_um',5,'DiskBacked',true);
    plan=wpBuildDesignMeshPlan(scene,id,cfg);
    assert(isfield(plan.Tiles,'LayerFiles')&&~isfield(plan.Tiles,'StrokePaths'));
    assert(plan.Strokes==5&&plan.SlicerStatistics.unique_strokes==1);
    [paths,counts,segments,keys]=wpChannelLayerPaths(plan.Tiles,1,true);
    assert(numel(paths)==1&&counts==15&&size(segments,1)==15);
    assert(isempty(keys),'Joined waveforms must compute a new geometry/speed cache key');
    estimate=wpEstimateChannelTime(plan);assert(estimate.WaveformGroups==5);
    direct=cfg;direct.DiskBacked=false;inline=wpBuildDesignMeshPlan(scene,id,direct);
    oldEstimate=wpEstimateChannelTime(inline);
    for name=string(fieldnames(estimate)).'
        a=estimate.(name);b=oldEstimate.(name);
        if isnumeric(a),assert(all(abs(a-b)<1e-10|isnan(a)&isnan(b),'all'),'Disk estimate changed exposure timing');
        else,assert(isequal(a,b));end
    end
    scene.addCircle([70 0],10,[0 0]);
    mixed=wpBuildDesignScenePlan(scene,cfg);assert(numel(mixed.Tiles)>1);
    for t=1:numel(mixed.Tiles)
        [p,c]=wpChannelLayerPaths(mixed.Tiles(t),1,true);assert(~isempty(p)&&sum(c)>0);
    end
    store=WPPreparedWaveformStore(false);folder=store.Folder;
    cleanup=onCleanup(@()store.close()); %#ok<NASGU>
    waveform=struct('Vao',zeros(4,2),'positioningVao',[],'stats',struct('N_total',4), ...
        'device','MockDAQ','channels',[0 1]);
    key=wpStrokeKey(paths{1});reference=store.put(key,waveform);
    again=store.put(key,waveform);assert(store.Count==1&&isequal(reference,again));
    longKey=[key wpStrokeKey([80;1000])];
    longRef=store.put(longKey,waveform);
    assert(strlength(string(longRef.WaveformFile))<260&&isequal(wpLoadPreparedWaveform(longRef),waveform));
    assert(isequal(store.put(longKey,waveform),longRef)&&store.Count==2);
    otherRef=store.put([key wpStrokeKey([80;900])],waveform);
    assert(~strcmp(otherRef.WaveformFile,longRef.WaveformFile)&&store.Count==3);
    reopened=WPPreparedWaveformStore(true,folder);
    [diskRef,found]=reopened.lookup(longKey);assert(found&&isequal(diskRef,longRef));
    assert(isequal(wpLoadPreparedWaveform(reference),waveform));
    assert(~isfield(reference,'Vao'),'Waveform arrays leaked into prepared index');
    prepared={cell(1,5)};
    for z=1:5,prepared{1}{z}=struct('waveforms',{{reference}},'counts',15);end
    blanked=true;exposures=0;fail=false;
    ops=struct('blank',@blank,'moveXY',@(~)[],'moveZ',@(~)[],'assertXY',@(~)[],'expose',@expose,'prepared',{prepared});
    result=wpExecuteChannelPlan(plan,ops,@()false,@(~)[]);
    assert(result.completedStrokes==5&&result.completedSegments==75&&exposures==5&&blanked);
    fail=true;
    try,wpExecuteChannelPlan(plan,ops,@()false,@(~)[]);error('Test:Missing','Missing-cache fault was ignored');
    catch ME,assert(strcmp(ME.identifier,'WPScan:CacheMissing'));end
    assert(blanked);
    store.close();assert(~isfolder(folder));
    fprintf('PASS: disk geometry, exact deduplication, metadata estimate, prebuilt disk waveforms, blanked loads, missing-file failure and cleanup\n');
    function blank(),blanked=true;end
    function expose(ref)
        assert(blanked,'Cache load happened with beam on');
        if fail,ref.WaveformFile=[ref.WaveformFile '.missing'];end
        loaded=wpLoadPreparedWaveform(ref);assert(isequal(loaded.Vao,waveform.Vao));
        exposures=exposures+1;blanked=false;
    end
end
