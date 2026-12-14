function report=wpBenchmarkViolinPreparation(file)
% New cold preparation and warm-cache benchmark. No instrument objects.
    root=fileparts(fileparts(mfilename('fullpath')));
    output=fullfile(root,'build','violin-preparation');if ~isfolder(output),mkdir(output);end
    planFile=fullfile(output,'plan.mat');
    if isfile(planFile)
        saved=load(planFile,'plan','identity');
        info=dir(file);identity=struct('File',file,'Bytes',info.bytes,'Modified',info.datenum,'Objective',wpObjectiveProfile());
        if isequaln(identity,saved.identity),plan=saved.plan;else,plan=[];end
    else,plan=[];end
    if isempty(plan)
        clock=tic;mesh=parseSTLFile(file);v=mesh.xyz;
        v=(v-(min(v,[],1)+max(v,[],1))/2)*(3350/max(max(v,[],1)-min(v,[],1)));
        v(:,3)=v(:,3)-min(v(:,3))-386.3;
        scene=WPDesignScene;scene.addMesh(v,mesh.faces,'Violin 3350 um');scene.setMeshFill(1,true);
        advanced=getpref('WayPointDesign','Ablation',struct('Zoom',1));
        [fov,zoom]=wpAblationFOV(advanced.Zoom);
        cfg=struct('XYResolution_um',.6,'ZStep_um',1.8,'ScanSpeed_mm_s',80,'Power_pct',40, ...
            'BeamWaist_um',.8,'BeamOverlap',0,'FOV_um',fov,'Zoom',zoom,'TileOverlap_um',10, ...
            'DiskBacked',true,'ContinuousFill',true,'AllowUnsyncedBeam',true);
        plan=wpBuildDesignMeshPlan(scene,1,cfg);plan.BenchmarkSlice_s=toc(clock);
        info=dir(file);identity=struct('File',file,'Bytes',info.bytes,'Modified',info.datenum,'Objective',wpObjectiveProfile());
        save(planFile,'plan','identity','-v7.3');
    end
    report=struct('Config',plan.Config,'A',plan.A,'B',plan.B,'Slice_s',plan.BenchmarkSlice_s, ...
        'Tiles',numel(plan.Tiles),'Layers',sum(arrayfun(@(t)numel(t.Z),plan.Tiles)), ...
        'Strokes',plan.Strokes,'Segments',plan.Segments,'Objective',wpObjectiveProfile());
    fprintf('Violin: %d tiles, %d layers, %d strokes; slice %.2f s\n',report.Tiles,report.Layers,report.Strokes,report.Slice_s);
    hx=WaveformPrepareTestScanner(0);hy=WaveformPrepareTestScanner(1);
    beam=ChannelDaqTestResource;beam.deviceName='OtherDAQ';
    store=WPPackedWaveformStore(false);guard=onCleanup(@()store.close());
    report.Fast=prepare();
    report.Warm=prepare();
    save(fullfile(output,'report.mat'),'report');
    fid=fopen(fullfile(output,'report.json'),'w');fprintf(fid,'%s',jsonencode(report,PrettyPrint=true));fclose(fid);
    disp(report);
    function result=prepare()
        cache=store;
        clock=tic;generation=0;writing=0;reading=0;sampling=0;conversion=0;generated=0;hits=0;samples=0;
        preparer=WPWaveformPreparer(hx,hy,1e-5,{'ScanSpeed_mm_s',80,'RasterSpacing_um',.6, ...
            'BeamHandle',beam,'PowerFrac',.4,'AllowUnsyncedBeam',true,'PrepositionSoftwareBeam',true,'OptimizeAO',false});
        for t=1:numel(plan.Tiles)
            tile=plan.Tiles(t);
            for z=1:numel(tile.Z)
                step=tic;[paths,~,~,keys,speeds]=wpChannelLayerPaths(tile,z,true);reading=reading+toc(step);
                for s=1:numel(paths)
                    if isempty(keys),key=wpStrokeKey(paths{s});else,key=keys{s};end
                    if ~isempty(speeds),key=[key wpStrokeKey([speeds{s} zeros(size(speeds{s}))])];end
                    [~,found]=cache.lookup(key);if found,hits=hits+1;continue;end
                    p=wpStageLocalToScanXY(paths{s});
                    edgeSpeeds=[];if ~isempty(speeds),edgeSpeeds=speeds{s};end
                    step=tic;waveform=preparer.prepare(p,edgeSpeeds);generation=generation+toc(step);
                    sampling=sampling+waveform.stats.preparationTiming.Sampling_s;
                    conversion=conversion+waveform.stats.preparationTiming.Conversion_s;
                    step=tic;cache.put(key,waveform);writing=writing+toc(step);
                    samples=samples+size(waveform.Vao,1);generated=generated+1;
                    if mod(generated,250)==0,fprintf('  New preparation: %d waveforms, %.1f s\n',generated,toc(clock));drawnow;end
                end
            end
        end
        step=tic;if isa(cache,'WPPackedWaveformStore'),cache.finish();end;writing=writing+toc(step);
        result=struct('Seconds',toc(clock),'Generated',generated,'CacheHits',hits,'Samples',samples, ...
            'Generation_s',generation,'Writing_s',writing,'ReadingLayers_s',reading, ...
            'Sampling_s',sampling,'Conversion_s',conversion,'CacheBytes',cache.Bytes);
        fprintf('New preparation: %.3f s (%d generated, %d hits), generation %.3f s, disk %.3f s\n', ...
            result.Seconds,generated,hits,generation,writing);
    end
end
