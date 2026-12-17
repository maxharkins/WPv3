function io=wpMosaicScanImageIO(app,openLoop)
% ScanImage grabs at each mosaic XY/Z target; motion policy matches scans.
    z=wpGetZController(app);
    assert(strcmpi(app.hSI.acqState,'idle'),'WPMosaic:Busy','Stop ScanImage before starting a mosaic.');
    io=struct('ReadZ',@()z.read(@serviceStage),'MoveZ',@moveZ, ...
        'AwaitZ',@(token,service)z.await(token,service),'StopZ',@()z.stop(), ...
        'Capture',@capture,'Blank',@blank,'Close',@closeIO);
    function token=moveZ(target)
        result=moveZaxis_fast(app.hSI,target,'Type','absolute','Blocking',false, ...
            'QueryBefore',false,'QueryAfter',false,'AssumePosition',openLoop, ...
            'Controller',z,'ServiceFcn',@serviceStage,'Timeout',z.Timeout_s);
        token=result.Token;
    end
    function serviceStage()
        app.Stage.service(); drawnow;
        if app.isCancelled, error('WPStage:Cancelled','Mosaic cancelled.'); end
    end
    function blank()
        if strcmpi(app.hSI.acqState,'idle'), app.hSI.hScan2D.hBeams{1}.setPowerFraction(0); end
    end
    function capture(~,~,~,service,beforeCapture)
        beforeCapture();
        app.hSI.startGrab(); started=tic;
        while ~strcmpi(app.hSI.acqState,'idle')
            service(); z.healthy();
            if toc(started)>600
                error('WPMosaic:GrabTimeout','Mosaic grab wait failed at wpMosaicScanImageIO.capture: elapsed %.3f s > timeout 600.000 s.',toc(started));
            end
            pause(.01);
        end
    end
    function closeIO()
        if ~strcmpi(app.hSI.acqState,'idle'), app.hSI.abort(); end
    end
end
