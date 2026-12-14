function testChannelPlanner()
% Pure geometry and fake hardware only: no TCP, motors, DAQ, or laser access.
    cfg=struct('Diameter_um',20,'BeamWaist_um',2,'ZStep_um',2, ...
        'FOV_um',150,'Dwell_s',1e-5,'Power_pct',10,'TileOverlap',.1,'BeamOverlap',.5);
    calibrated=cfg;calibrated.FOV_um=1646.3;
    single=wpBuildChannelPlan([0 0 0],[1100 0 0],calibrated);
    assert(numel(single.Tiles)==1,'Calibrated field should cover the channel in one tile');
    calibrated.FOV_um=900;
    split=wpBuildChannelPlan([0 0 0],[1100 0 0],calibrated);
    assert(numel(split.Tiles)==2,'Smaller calibrated field should split the channel');
    for b={[8500 -8700 115],[8500 -8700 85],[8500 -9000 100],[8000 -8500 100],[8010 -9000 100]}
        p=wpBuildChannelPlan([8000 -9000 100],b{1},cfg);
        assert(p.Segments>0);
        for t=1:numel(p.Tiles)
            for z=1:numel(p.Tiles(t).Z)
                seg=p.Tiles(t).Segments{z};
                assert(all(abs(seg)<=cfg.FOV_um/2,'all'));
                points=[seg(:,1:2);seg(:,3:4)]+p.Tiles(t).XY;
                world=[points,repmat(p.Tiles(t).Z(z),size(points,1),1)];
                checkInside(p,world);
            end
        end
        if numel(p.Tiles)>1
            span=cfg.FOV_um-cfg.Diameter_um-10;
            centers=vertcat(p.Tiles.XY);
            assert(all(vecnorm(diff(centers),2,2)<=span*(1-cfg.TileOverlap)+1e-8));
        end
    end
    lengthwise=cfg;lengthwise.TileOverlap_um=15;
    tilted=wpBuildChannelPlan([0 0 10],[160 60 42],lengthwise);
    direction=tilted.B(1:2)-tilted.A(1:2);
    for tile=tilted.Tiles(:).'
        for zi=1:numel(tile.Z)
            seg=tile.Segments{zi};
            delta=seg(:,3:4)-seg(:,1:2);
            assert(all(abs(delta*[-direction(2);direction(1)])<1e-7));
            path=wpChannelRasterPath(seg);
            checkInside(tilted,[path+tile.XY,repmat(tile.Z(zi),size(path,1),1)]);
        end
    end
    cfg.Dwell_s=.001; % Layers exceed the former 0.2 s / 64-sweep limits.
    p=wpBuildChannelPlan([0 0 10],[160 60 16],cfg);
    log=wpNewChannelRunRecord(p);
    for k=1:3
        log.xyMoves(end+1)=struct('target_um',[k k],'reported_um',[k k], ...
            'session','simulated','moveId',num2str(k),'time',datetime('now'));
        log.zMoves(end+1)=struct('target_um',k,'reported_um',k,'time',datetime('now'));
    end
    assert(numel(log.xyMoves)==3&&numel(log.zMoves)==3,'Move record append regression');
    saved=[tempname '.mat'];save(saved,'log');loaded=load(saved);delete(saved);
    assert(isequal(loaded.log.xyMoves,log.xyMoves)&&isequal(loaded.log.zMoves,log.zMoves));
    blanked=true; xy=[];zNow=NaN;exposures=0;cancel=false;failed=false;
    ops=struct('blank',@blank,'moveXY',@moveXY,'moveZ',@moveZ,'assertXY',@assertXY,'expose',@expose);
    result=wpExecuteChannelPlan(p,ops,@()cancel,@(~)[]);
    assert(strcmp(result.status,'completed')&&result.completedSegments==p.Segments&&blanked);
    expectedLayers=sum(arrayfun(@(t)numel(t.Z),p.Tiles));
    assert(exposures==expectedLayers,'Each tile layer must use one continuous exposure');
    preparedOps=ops;
    preparedOps.prepared=cell(size(p.Tiles));
    for ti=1:numel(p.Tiles)
        for zi=1:numel(p.Tiles(ti).Z)
            [paths,counts]=wpChannelLayerPaths(p.Tiles(ti),zi,false);
            preparedOps.prepared{ti}{zi}=struct('waveforms',{paths},'counts',counts);
        end
    end
    exposures=0;
    preparedRun=wpExecuteChannelPlan(p,preparedOps,@()cancel,@(~)[]);
    assert(isequal(result,preparedRun)&&exposures==expectedLayers,'Prepared playback changed layer order or counts');
    actionLog=[tempname '.jsonl'];logCleanup=onCleanup(@()delete(actionLog));
    wpAppendChannelLog(actionLog,{struct('operation','move_z','seconds',.001)});
    wpAppendChannelLog(actionLog,{struct('operation','exposure','seconds',.02)});
    lines=readlines(actionLog,'EmptyLineRule','skip');
    first=jsondecode(lines(1));second=jsondecode(lines(2));
    assert(numel(lines)==2&&strcmp(first.operation,'move_z')&&strcmp(second.operation,'exposure'));
    hx=ChannelDaqTestResource(0);hy=ChannelDaqTestResource(1);
    beam=ChannelDaqTestResource;task=ChannelDaqTestResource;
    waveform=struct('Vao',zeros(8,2),'positioningVao',zeros(2,2),'device','MockDAQ', ...
        'channels',[0 1],'stats',struct('Fs_Hz',1000,'N_total',8,'beamMode','software_fallback'));
    runTask=WPChannelDaqTask(hx,hy,waveform,@()task);
    assert(~hx.reserved&&~hy.reserved);
    for count=[8 12]
        waveform.stats.N_total=count;waveform.Vao=zeros(count,2);
        playPreexistingPathSIStyle(hx,hy,[],[],.001,'BeamHandle',beam,'PowerFrac',.5, ...
            'PreparedWaveform',waveform,'RunTask',runTask);
    end
    assert(task.configured==1&&task.starts==4&&isequal(task.counts,[2 8 2 12])&&beam.power==0);
    runTask.close();
    assert(task.closed&&hx.reserved&&hy.reserved);
    rejectedTask=ChannelDaqTestResource;rejectedBeam=ChannelDaqTestResource;rejectedBeam.FailPositivePower=true;
    rejectedRun=WPChannelDaqTask(hx,hy,waveform,@()rejectedTask);
    try
        playPreexistingPathSIStyle(hx,hy,[],[],.001,'BeamHandle',rejectedBeam,'PowerFrac',.5, ...
            'PreparedWaveform',waveform,'RunTask',rejectedRun);
        error('Test:Missing','Beam enable failure was swallowed');
    catch ME,assert(strcmp(ME.identifier,'Test:BeamEnable'));end
    rejectedRun.close();assert(rejectedTask.starts==1&&rejectedBeam.power==0,'Exposure started after beam-enable failure');
    exposures=0;cancel=false;failed=true;
    try wpExecuteChannelPlan(p,ops,@()cancel,@(~)[]); error('Test:Expected','Missing exposure error');
    catch ME,assert(strcmp(ME.identifier,'Test:Exposure'));end
    assert(blanked,'Failure left beam enabled');
    failed=false;cancel=true;exposures=0;
    try wpExecuteChannelPlan(p,ops,@()cancel,@(~)[]); error('Test:Expected','Missing cancel');
    catch ME,assert(strcmp(ME.identifier,'WPChannel:Cancelled'));end
    assert(blanked&&exposures==0);
    try wpBuildChannelPlan([0 0 0],[0 0 1],cfg);error('Test:Expected','Zero XY accepted');
    catch ME,assert(strcmp(ME.identifier,'WPChannel:Length'));end
    bad=cfg;bad.Diameter_um=150;
    try wpBuildChannelPlan([0 0 0],[100 0 0],bad);error('Test:Expected','Oversized FOV accepted');
    catch ME,assert(strcmp(ME.identifier,'WPChannel:FOV'));end
    fprintf('PASS: tilted/level/reversed axes geometry, overlap coverage, bounded FOV, blanked motion, continuous layer exposure, failure cleanup, cancellation\n');
    function blank(),blanked=true;end
    function moveXY(target),assert(blanked);xy=target;zNow=NaN;end
    function moveZ(target),assert(blanked);zNow=target;end
    function assertXY(target),assert(isequal(xy,target));end
    function expose(path)
        assert(blanked&&isfinite(zNow));blanked=false;exposures=exposures+1;
        tile=find(arrayfun(@(t)isequal(t.XY,xy),p.Tiles),1);
        layer=find(p.Tiles(tile).Z==zNow,1);
        seg=p.Tiles(tile).Segments{layer};
        assert(size(path,1)==2*size(seg,1),'Exposure omitted part of the layer');
        assert(isequal(path(1:4:end,:),seg(1:2:end,1:2)));
        assert(isequal(path(2:4:end,:),seg(1:2:end,3:4)));
        assert(isequal(path(3:4:end,:),seg(2:2:end,3:4)));
        assert(isequal(path(4:4:end,:),seg(2:2:end,1:2)));
        checkInside(p,[path+xy,repmat(zNow,size(path,1),1)]);
        if failed,error('Test:Exposure','Simulated waveform failure');end
    end
end
function checkInside(plan,world)
    direction=plan.B-plan.A; lengthUm=norm(direction);unit=direction/lengthUm;
    relative=world-plan.A; axial=relative*unit.';
    radial=relative-axial*unit;
    assert(all(axial>=-1e-7 & axial<=lengthUm+1e-7));
    assert(all(vecnorm(radial,2,2)<=plan.Config.Diameter_um/2+1e-7));
end
