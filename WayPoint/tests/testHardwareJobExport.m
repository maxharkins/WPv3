function testHardwareJobExport()
% Offline checks: reference binding, calibrated settings and atomic rejection.
    root=fileparts(fileparts(mfilename('fullpath')));
    addpath(fullfile(root,'scanning'));
    folder=tempname; mkdir(folder);
    cleanup=onCleanup(@()rmdir(folder,'s')); %#ok<NASGU>
    settings=struct('scan_hatch_spacing_um',1,'scan_speed_mm_s',100);
    plan.Execution=struct('ScanSettings',settings,'ObjectiveId','test');
    plan.Tiles=struct('XY',[0 0],'Z',0,'PathsXY_um',{{[0 0;1 0]}}, ...
        'PathInfo',{{struct('LaserOn',true)}});
    h=struct('stageReference','live-reference','scanSettings',settings,'objectiveId','test', ...
        'sampleRateHz',100000,'leadSamples',2,'blankGuardFrames',100);
    file=fullfile(folder,'small.wpjob');
    wpWriteSimulationJob(plan,file,h);
    text=fileread(file);
    assert(contains(text,'SETTINGS live-reference 100000 1 2 100'));
    assert(contains(text,'LAYER 1 1 0 0 0 0 0'));
    bad=h; bad.sampleRateHz=200000;
    reject(bad); bad=h; bad.stageReference=sprintf('bad\nreference'); reject(bad);
    bad=h; bad.objectiveId='other'; reject(bad);
    bad=h; bad.scanSettings.power_pct=20; reject(bad);
    disp('Hardware job export checks passed without hardware access');
    function reject(manifest)
        target=fullfile(folder,'rejected.wpjob'); caught=false;
        try, wpWriteSimulationJob(plan,target,manifest); catch, caught=true; end
        assert(caught && ~isfile(target));
        assert(isempty(dir(fullfile(folder,'*.partial'))));
    end
end
