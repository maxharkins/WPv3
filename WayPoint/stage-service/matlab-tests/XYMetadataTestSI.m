classdef XYMetadataTestSI < handle
    % Fixed-plane capture fake. Any motor metadata access is counted and fails.
    properties
        acqState='idle'
        hRoiManager=struct('scanZoomFactor',2)
        hScan2D
        hChannels=struct('loggingEnable',true)
        hStackManager=struct('enable',false,'framesPerSlice',1)
        MotorAccesses=0
        Fail=false
    end
    properties (Dependent)
        hMotors
    end
    methods
        function obj=XYMetadataTestSI(folder)
            obj.hScan2D=struct('logFilePath',folder,'logFileStem','xy-test', ...
                'logFileCounter',1,'scanPixelTimeMean',2e-6);
        end
        function value=get.hMotors(obj) %#ok<STOUT>
            obj.MotorAccesses=obj.MotorAccesses+1;
            error('Test:MotorAccess','XY capture must not access motors.');
        end
        function startGrab(obj)
            if obj.Fail,error('Test:Grab','Injected capture failure');end
            file=fullfile(obj.hScan2D.logFilePath,sprintf('%s_%05d.tif', ...
                obj.hScan2D.logFileStem,obj.hScan2D.logFileCounter));
            imwrite(uint16(reshape(1:256,16,16)),file);
            obj.hScan2D.logFileCounter=obj.hScan2D.logFileCounter+1;
        end
        function abort(obj),obj.acqState='idle';end
    end
end
