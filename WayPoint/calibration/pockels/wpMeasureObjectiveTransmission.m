function cal = wpMeasureObjectiveTransmission(hSI, objectiveId, saveDir)
% Measure transmission only, retaining the existing shared Pockels response.
    profile=wpObjectiveProfile(objectiveId);
    cleanup=onCleanup(@()blankTransmissionBeam(hSI));
    blankTransmissionBeam(hSI);
    downstream=reading('immediately downstream of the Pockels cell',false);
    objective=reading(['exiting ' profile.Name],true);
    record=struct('ObjectiveId',profile.Id,'Transmission',objective/downstream, ...
        'ReferenceMeasurement',struct('downstreamPower_W',downstream, ...
        'objectivePower_W',objective),'MeasuredAt',char(datetime('now')));
    cal=struct('TransmissionRecord',record);
    if ~isfolder(saveDir), mkdir(saveDir); end
    path=fullfile(saveDir,['pockels_calibration_' char(datetime('now','Format','yyyyMMdd_HHmmss')) '.mat']);
    cal.paths=struct('mat',path);
    PockelsCalibration=cal;
    save(path,'PockelsCalibration');
    function value=reading(location,point)
        reply=input(sprintf('Ready to measure power %s at 100%%? [y/N]: ',location),'s');
        if ~any(strcmpi(strtrim(reply),{'y','yes'}))
            error('WPCal:Cancelled','Transmission measurement cancelled.');
        end
        hSI.hScan2D.hBeams{1}.setPowerFraction(1);
        if point
            hSI.scanPointBeam();
            pointCleanup=onCleanup(@()hSI.abort());
        end
        pause(1);
        value=input('Measured power (W): ');
        blankTransmissionBeam(hSI);
        validateattributes(value,{'numeric'},{'real','finite','scalar','positive'});
    end
end

function blankTransmissionBeam(hSI)
    hSI.hScan2D.hBeams{1}.setPowerFraction(0);
end
