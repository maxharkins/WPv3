function file=wpCaptureControllerMachine(app,file)
% Capture numeric machine/session evidence. Does not acquire or move hardware.
% This is an input to adapter implementation/commissioning, not authorization
% for output. Never infer physical blanking or clock alignment from this file.
    if nargin<2
        file=fullfile(app.Config.WorkspaceDir,'native','scancontroller','machine-session.local.json');
    end
    assert(~isempty(app.hSI),'WPScan:Machine','A live ScanImage session is required for capture.');
    assert(~isempty(app.hScanPlan),'WPScan:Machine','Slice the representative job first.');
    signature=wpScanImageIO(app,app.hScanPlan.Execution.ScanSettings,true);
    hardware=signature.Signature;
    output=rmfield(hardware,{'X','Y','Beam'});
    names={'X','Y','Beam'};
    for k=1:numel(names)
        resource=hardware.(names{k}); daq=resource.hAOControl.hDAQ;
        output.([names{k} 'Device'])=struct('Name',daq.name,'Serial',daq.serial, ...
            'ProductType',daq.productType,'Simulated',daq.simulated);
    end
    stage=app.Stage;
    xy=struct('SessionID',stage.SessionID,'CoordinateReferenceID',stage.CoordinateReferenceID, ...
        'ZeroOffset_um',stage.ZeroOffset,'Position_um',stage.Position, ...
        'PositionValid',stage.PositionValid,'HardwareInfo',stage.HardwareInfo,'Settings',stage.Settings);
    motors=app.hSI.hMotors;
    z=struct('AxisMap',motors.motorAxisXYZ,'StepsPerMicron',100);
    if isprop(motors,'scaleXYZ'), z.ScaleXYZ=motors.scaleXYZ; end
    systems={'hCSSampleRelative','hCSSampleAbsolute','hCSCoordinateSystem', ...
        'hCSMicron','hCSAlignment','hCSRotation','hCSAxesScaling'};
    for k=1:numel(systems)
        name=systems{k};
        if isprop(motors,name), z.(name)=motors.(name).toParentAffine; end
    end
    config=getenv('WAYPOINT_Z_CONFIG');
    assert(isfile(config),'WPScan:Machine','WAYPOINT_Z_CONFIG is not a readable file.');
    z.WorkerConfiguration=jsondecode(fileread(config));
    record=struct('Version',1,'CapturedAt',char(datetime('now','Format','yyyy-MM-dd''T''HH:mm:ss')), ...
        'ObjectiveId',app.hScanPlan.Execution.ObjectiveId, ...
        'ScanSettings',app.hScanPlan.Execution.ScanSettings,'Outputs',output,'XY',xy,'Z',z, ...
        'Commissioning',struct('ClockRouteVerified',false,'PhysicalOutputTimingVerified',false, ...
            'MinimumPowerVerified',false,'CrashOutputVerified',false));
    assert(~isfile(file),'WPScan:Machine','Capture already exists: %s. Choose a new filename.',file);
    temporary=[tempname(fileparts(file)) '.partial'];
    cleanup=onCleanup(@()removePartial(temporary)); %#ok<NASGU>
    [fid,message]=fopen(temporary,'w','n','UTF-8');
    assert(fid>=0,'WPScan:Machine','Cannot save capture: %s',message);
    closeFile=onCleanup(@()fclose(fid));
    fprintf(fid,'%s\n',jsonencode(record,PrettyPrint=true));
    [message,number]=ferror(fid);
    assert(number==0,'WPScan:Machine','Cannot finish capture: %s',message);
    clear closeFile
    [ok,message]=movefile(temporary,file);
    assert(ok,'WPScan:Machine','Cannot publish capture: %s',message);
    fprintf('Saved machine/session evidence: %s\n',file);
end
function removePartial(file)
    if isfile(file), delete(file); end
end
