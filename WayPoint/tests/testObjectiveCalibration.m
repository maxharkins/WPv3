function testObjectiveCalibration()
% Hardware-free checks for both objective scales and relocated entry points.
    root=fileparts(fileparts(mfilename('fullpath')));
    addpath(genpath(fullfile(root,'calibration')));
    hadPreference=ispref('WayPoint','ObjectiveId');
    previous=[];if hadPreference,previous=getpref('WayPoint','ObjectiveId');end
    guard=onCleanup(@()restore(hadPreference,previous)); %#ok<NASGU>
    [~,profiles]=wpObjectiveProfile();
    for k=1:numel(profiles)
        setpref('WayPoint','ObjectiveId',profiles(k).Id);
        z=[1 1.3 2 4 8 16 40];
        [x,y]=zoom2microns(z);[zx,zy]=microns2zoom(x,y);
        assert(max(abs(zx-z))<1e-10 && max(abs(zy-z))<1e-10);
        [angle,~]=micronsToDegrees([0 50 100],[0 50 100]);
        expected=[0 50 100]*(20.0998*.9/profiles(k).Coefficient_um);
        assert(max(abs(angle-expected))<1e-10);
        folder=fullfile(root,'calibration','objectives',profiles(k).Id);
        measurements=readtable(fullfile(folder,'measurements.csv'));
        if ismember('distance_um',measurements.Properties.VariableNames)
            c=mean(measurements.zoom.*measurements.image_width_px.*measurements.distance_um./measurements.distance_px);
        else
            c=mean(measurements.zoom.*measurements.measured_fov_um);
        end
        assert(abs(c-profiles(k).Coefficient_um)<1e-7);
    end
    assert(contains(which('pockelsCellPowerCalibration'),[filesep 'pockels' filesep]));
    assert(contains(which('wpAnalyzeStageCalibration'),[filesep 'stage' filesep]));
    try,zoom2microns(0);error('Test:ExpectedFailure','Zero zoom accepted');
    catch ME,assert(~strcmp(ME.identifier,'Test:ExpectedFailure'));end
    disp('PASS: objective measurements, zoom round trips, galvo scales and calibration paths');
end

function restore(hadPreference,previous)
        if hadPreference,setpref('WayPoint','ObjectiveId',previous);
        elseif ispref('WayPoint','ObjectiveId'),rmpref('WayPoint','ObjectiveId');end
    end
