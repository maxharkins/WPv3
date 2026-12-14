function testFastWaveformPreparation()
% New direct/context preparation, calibration, and storage; never creates DAQ.
    hx=FastWaveformCalibrationScanner(0);hy=FastWaveformCalibrationScanner(1);
    beam=ChannelDaqTestResource;beam.deviceName='OtherDAQ';
    paths={[0 0;100 0],[0 0;.01 .02],[-10 -20;-10 -20;40 60;100 -20], ...
        [0 0;50 0;50 .6;0 .6;0 1.2;50 1.2]};
    maxError=0;model=[];
    for k=1:numel(paths)
        xy=paths{k};
        for spacing=[.4 .6 1.6]
            for variable=[false true]
                args={'BeamHandle',beam,'PowerFrac',.4,'ScanSpeed_mm_s',80, ...
                    'RasterSpacing_um',spacing,'PrepositionSoftwareBeam',true,'OptimizeAO',false};
                speeds=[];
                if variable
                    speeds=repmat(80,size(xy,1)-1,1);speeds(2:2:end)=1000;
                end
                [a,model]=playPreexistingPathSIStyle(hx,hy,xy(:,1),xy(:,2),1e-5,args{:},'Model',model, ...
                    'EdgeSpeeds_mm_s',speeds,'BlankSharpTurns',~variable,'PrepareOnly',true);
                preparer=WPWaveformPreparer(hx,hy,1e-5,args);
                preparer.prepare(xy,speeds);
                b=preparer.prepare(xy,speeds);
                assert(b.stats.preparationTiming.Direct);
                if variable
                    assert(~b.stats.turnBlanking);
                    expected=sum(vecnorm(diff(xy),2,2)./(1000*speeds));
                    expected=max(expected,2/(1000*min(speeds)/spacing));
                    assert(abs(b.stats.traversalDuration_s-expected)<1e-12);
                end
                assert(isequal(size(a.Vao),size(b.Vao))&&a.stats.Fs_Hz==b.stats.Fs_Hz&&a.stats.duration_s==b.stats.duration_s);
                err=max(abs(a.Vao-b.Vao),[],'all');maxError=max(maxError,err);
                assert(err==0,'Reused preparation context changed the AO.');
                assert(max(abs(a.positioningVao-b.positioningVao),[],'all')<2e-6);
                for field={'preparationTiming'}
                    a.stats=rmfield(a.stats,field{1});b.stats=rmfield(b.stats,field{1});
                end
                assert(isequaln(a.stats,b.stats));
            end
        end
    end
    % Packed I/O is bit-exact, deduplicated, reusable, and detects truncation.
    store=WPPackedWaveformStore(true);folder=store.Folder;
    cleanup=onCleanup(@()store.close());
    ref=store.put('first',a);assert(isequal(ref,store.put('first',a))&&store.Count==1);
    ref2=store.put('second',b);store.finish();
    assert(isequaln(wpLoadPreparedWaveform(ref),a)&&isequaln(wpLoadPreparedWaveform(ref2),b));
    files=dir(fullfile(folder,'*.bin'));assert(numel(files)==1);
    bad=ref;bad.ByteOffset=store.Bytes+8;failed=false;
    try,wpLoadPreparedWaveform(bad);catch e,failed=strcmp(e.identifier,'WPScan:CacheInvalid');end
    assert(failed);
    ref3=store.put('third',a);store.finish();
    assert(ref3.ByteOffset==ref2.ByteOffset+8*prod(ref2.ArraySize));
    assert(isequaln(wpLoadPreparedWaveform(ref3),a));
    store.close();
    reopened=WPPackedWaveformStore(false,folder);
    reopenedCleanup=onCleanup(@()reopened.close());
    [again,found]=reopened.lookup('first');assert(found&&isequaln(wpLoadPreparedWaveform(again),a));
    % Placement and software power reuse XY; timing and exact LUT changes do not.
    plan=struct('Config',struct('ScanSpeed_mm_s',80,'Power_pct',40),'A',[0 0 0],'B',[1 1 1]);
    sig=wpWaveformCacheSignature(plan,hx,hy,beam,false,struct());
    plan.A=plan.A+100;plan.Config.Power_pct=20;
    assert(isequaln(sig,wpWaveformCacheSignature(plan,hx,hy,beam,false,struct())));
    plan.Config.ScanSpeed_mm_s=40;
    assert(~isequaln(sig,wpWaveformCacheSignature(plan,hx,hy,beam,false,struct())));
    plan.Config.ScanSpeed_mm_s=80;hx.positionLUT(2,2)=-10.2;
    assert(~isequaln(sig,wpWaveformCacheSignature(plan,hx,hy,beam,false,struct())));
    fprintf('PASS: new context, timing, packed storage, reuse, calibration invalidation, and truncation guard; max error %.3g V\n',maxError);
end
