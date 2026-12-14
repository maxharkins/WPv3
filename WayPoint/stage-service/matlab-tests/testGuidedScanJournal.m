function testGuidedScanJournal()
% Durable before/after exposure boundaries and verified no-repeat recovery.
    root=fileparts(fileparts(fileparts(mfilename('fullpath'))));
    folder=fullfile(root,'build',['journal-test-' char(java.util.UUID.randomUUID)]);mkdir(folder);
    journal=WPScanJournal(folder);guard=onCleanup(@()journal.close()); %#ok<NASGU>
    paths={ {[1 0;1 1],[2 0;2 1]}, {[3 0;3 1],[4 0;4 1]} };
    tile=struct('XY',[0 0],'Z',[0 1],'Segments',{{[1 0 1 1;2 0 2 1],[3 0 3 1;4 0 4 1]}}, ...
        'StrokePaths',{paths},'StrokeEdges',{{[1 1],[1 1]}});
    plan=struct('Tiles',tile,'BlankBetweenSegments',true);
    blanked=true;seen=[];checks=0;failBeforeSecond=true;
    ops=struct('blank',@blank,'moveXY',@(~)[],'moveZ',@(~)[],'assertXY',@assertXY, ...
        'expose',@expose,'checkpoint',@(event,record)journal.checkpoint(event,record));
    try,wpExecuteChannelPlan(plan,ops,@()false,@(~)[]);error('Test:Missing','Injected pre-exposure failure ignored');
    catch ME,assert(strcmp(ME.identifier,'Test:BeforeExposure'));end
    assert(blanked&&isequal(seen,1));journal.close();
    journal=WPScanJournal(folder);resume=journal.resumePoint();
    ops.checkpoint=@(event,record)journal.checkpoint(event,record);
    assert(resume.completedStrokes==1&&resume.stroke==1);
    failBeforeSecond=false;ops.resume=resume;
    result=wpExecuteChannelPlan(plan,ops,@()false,@(~)[]);
    assert(isequal(seen,1:4)&&result.completedStrokes==4&&strcmp(journal.State.Phase,'Completed'));
    journal.close();
    uncertain=WPScanJournal(fullfile(folder,'uncertain'));uncertainGuard=onCleanup(@()uncertain.close()); %#ok<NASGU>
    uncertain.checkpoint('exposure_started',struct('tile',1,'layer',1,'stroke',1));
    uncertain.close();uncertain=WPScanJournal(fullfile(folder,'uncertain'));
    try,uncertain.resumePoint();error('Test:Missing','Uncertain exposure was allowed to repeat');
    catch ME,assert(strcmp(ME.identifier,'WPScan:UncertainExposure'));end
    uncertain.close();
    policy=struct('ArmedDate','2026-12-07','SampleFrame',eye(4),'DeepLimitAbsolute',[0 0 8252.15],'ZBounds',[-3550 0]);
    wpValidateGuideZ(policy,'olympus-10x-030',[0 -3550 0 -3550],93.23,eye(4),[0 0 8252.15],'2026-12-07');
    expectGuard(@()wpValidateGuideZ(policy,'olympus-20x-095w',[0 -3550],0,eye(4),[0 0 8252.15],'2026-12-07'));
    expectGuard(@()wpValidateGuideZ(policy,'olympus-10x-030',[0 -3550],0,eye(4),[0 0 8252.15],'2026-12-08'));
    expectGuard(@()wpValidateGuideZ(policy,'olympus-10x-030',[0 -3551],0,eye(4),[0 0 8252.15],'2026-12-07'));
    heartbeat=fullfile(folder,'supervisor-heartbeat.txt');fid=fopen(heartbeat,'w');fprintf(fid,'test');fclose(fid);
    assert(wpGuideHeartbeatFresh(folder));
    nowUtc=System.DateTime.UtcNow;System.IO.File.SetLastWriteTimeUtc(heartbeat,nowUtc.AddSeconds(-181));
    assert(~wpGuideHeartbeatFresh(folder),'Expired supervision heartbeat was accepted');
    policyFile=fullfile(folder,'periodic-health-checks.json');
    periodic=struct('Mode','periodic-health-checks','JobFolder',folder,'IntervalMinutes',20);
    fid=fopen(policyFile,'w');fwrite(fid,jsonencode(periodic),'char');fclose(fid);
    assert(wpGuideHeartbeatFresh(folder),'Explicit periodic monitoring still requires a continuous heartbeat');
    fprintf('PASS: durable no-repeat resume, uncertain exposure rejection, daily/10x/Z-envelope scope and blanked failure\n');
    function blank(),blanked=true;end
    function assertXY(~)
        checks=checks+1;if failBeforeSecond&&checks==2,error('Test:BeforeExposure','Injected stage check failure');end
    end
    function expose(path)
        assert(blanked);seen(end+1)=path(1,1);blanked=false;
    end
end
function expectGuard(fn)
    try,fn();error('Test:Missing','Expected Z guard failure');catch ME,assert(strcmp(ME.identifier,'WPChannel:ZGuard'));end
end
