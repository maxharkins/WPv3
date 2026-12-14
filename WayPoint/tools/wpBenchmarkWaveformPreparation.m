function report=wpBenchmarkWaveformPreparation(plan,onDisk)
% Uses actual ScanImage waveform math with offline scanner stand-ins only.
% Never starts ScanImage, creates a DAQ task, or accesses instrument resources.
    hx=WaveformPrepareTestScanner(0);hy=WaveformPrepareTestScanner(1);
    beam=ChannelDaqTestResource;beam.deviceName='OtherDAQ';
    if nargin<2,onDisk=false;end
    store=[];
    if onDisk,store=WPPreparedWaveformStore(false);guard=onCleanup(@()store.close());end %#ok<NASGU>
    model=[];prepared=0;samples=0;previous={};started=tic;
    for t=1:numel(plan.Tiles)
        previous={};
        for zi=1:numel(plan.Tiles(t).Z)
            [paths,~]=wpChannelLayerPaths(plan.Tiles(t),zi,true);
            if isequal(paths,previous),continue;end
            previous=paths;
            for k=1:numel(paths)
                key=wpStrokeKey(paths{k});
                if onDisk
                    [~,found]=store.lookup(key);if found,continue;end
                end
                scan=wpStageLocalToScanXY(paths{k});
                [waveform,model]=playPreexistingPathSIStyle(hx,hy,scan(:,1),scan(:,2),1e-5, ...
                    'ScanSpeed_mm_s',plan.Config.ScanSpeed_mm_s,'RasterSpacing_um',plan.Sampling_um, ...
                    'BeamHandle',beam,'PowerFrac',.6,'AllowUnsyncedBeam',true, ...
                    'PrepositionSoftwareBeam',true,'OptimizeAO',false,'Model',model,'PrepareOnly',true);
                prepared=prepared+1;samples=samples+size(waveform.Vao,1);
                if onDisk,reference=store.put(key,waveform);loaded=wpLoadPreparedWaveform(reference);assert(isequal(loaded.Vao,waveform.Vao));clear loaded waveform;end
            end
        end
    end
    report=struct('Seconds',toc(started),'Waveforms',prepared,'TotalSamples',samples);
    if onDisk,report.UniqueStored=store.Count;report.CacheBytes=store.Bytes;end
    disp(report);
end
