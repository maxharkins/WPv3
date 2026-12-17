function testMaskedPathSampling()
    root=fileparts(fileparts(mfilename('fullpath'))); addpath(genpath(root));
    xy=[0 0;10 0;20 0;30 0];
    w=wpSampleMaskedPath(xy,[true;false;true],1,1e-6,Settle_s=0);
    assert(size(w.XY_um,1)==32 && numel(w.LaserOn)==32);
    assert(all(w.LaserOn(2:11)) && ~any(w.LaserOn(12:21)) && all(w.LaserOn(22:31)));
    assert(~w.LaserOn(1) && ~w.LaserOn(end));
    assert(isequal(w.XY_um(1,:),xy(1,:)) && isequal(w.XY_um(end,:),xy(end,:)));
    % Positive lead advances the command, with no wrapping at buffer ends.
    advanced=wpSampleMaskedPath(xy,[true;false;true],1,1e-6, ...
        Settle_s=0,BeamLead_s=1.5e-6);
    assert(abs(advanced.EffectiveBeamLead_s-2e-6)<1e-15);
    assert(isequal(advanced.LaserOn(1:end-2),w.LaserOn));
    assert(~any(advanced.LaserOn(end-1:end)));
    % A dark connector shorter than the sample spacing must survive.
    short=wpSampleMaskedPath([0 0;4.1 0;4.2 0;10 0],[1;0;1],1,1e-6,Settle_s=0);
    assert(~short.LaserOn(6));
    % Zero-length edges do not change mask alignment on subsequent edges.
    repeated=wpSampleMaskedPath([0 0;10 0;10 0;20 0;30 0], ...
        [1;0;0;1],1,1e-6,Settle_s=0);
    assert(isequal(repeated.XY_um,w.XY_um) && isequal(repeated.LaserOn,w.LaserOn));
    % Cornered geometry stays on the original polyline; no smoothing.
    corner=wpSampleMaskedPath([0 0;2 0;2 2],[1;0],1,1e-6,Settle_s=0);
    assert(isequal(corner.XY_um(2:end-1,:),[.5 0;1.5 0;2 .5;2 1.5]));
    mustFail(@()wpSampleMaskedPath(xy,[1;NaN;0],1,1e-6),'WPScan:Segments');
    mustFail(@()wpSampleMaskedPath(xy,[1;0],1,1e-6),'WPScan:Segments');
    mustFail(@()wpSampleMaskedPath(zeros(2),true,1,1e-6),'WPScan:Empty');
    rng(9);
    for trial=1:30
        xy=cumsum(randn(50,2)); xy(11,:)=xy(10,:);
        mask=rand(49,1)>.3;
        native=wpSampleMaskedPath(xy,mask,.13,1e-5,BeamLead_s=1.5e-5);
        reference=wpSampleMaskedPath(xy,mask,.13,1e-5,BeamLead_s=1.5e-5,UseNative=false);
        assert(strcmp(native.Sampler,'C++'));
        assert(max(abs(native.XY_um-reference.XY_um),[],'all')<1e-10);
        assert(isequal(native.LaserOn,reference.LaserOn));
    end
    disp('Masked path sampling passed.');
end
function mustFail(f,id)
    try
        f(); error('Test:Expected','Expected failure.');
    catch err
        assert(strcmp(err.identifier,id),'Expected %s, got %s: %s',id,err.identifier,err.message);
    end
end
