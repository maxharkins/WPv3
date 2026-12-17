classdef MosaicSaveTestSI < handle
    properties
        acqState='idle'
        hRoiManager=struct('scanZoomFactor',2)
        hStackManager=struct('enable',true,'stackMode','slow','zs',[3 5], ...
            'framesPerSlice',1,'numVolumes',1)
        hFastZ=struct('enable',true)
        hChannels=struct('loggingEnable',false,'channelSave',[1 2])
        hScan2D
        hBeams=struct('powers',[7 8])
        hMotors=struct('samplePosition',[0 0 999])
        Fail=false
        StayActive=false
        AbortCount=0
        Power=0
        Grabs=0
    end
    methods
        function obj=MosaicSaveTestSI()
            obj.hScan2D=struct('logFilePath',tempdir,'logFileStem','previous', ...
                'logFileCounter',42,'scanPixelTimeMean',1e-6,'hBeams',{{obj}});
        end
        function startGrab(obj)
            assert(obj.hChannels.loggingEnable && obj.hStackManager.enable && obj.hFastZ.enable);
            assert(isequal(obj.hBeams.powers,[7 8]));
            if obj.Fail, error('Test:Grab','Synthetic grab failure.'); end
            obj.Grabs=obj.Grabs+1;
            file=fullfile(obj.hScan2D.logFilePath,sprintf('%s_%05d.tif',obj.hScan2D.logFileStem,obj.hScan2D.logFileCounter));
            for page=1:4
                data=uint16([1 2;3 4]+4*(page-1));
                if page==1, imwrite(data,file);
                else, imwrite(data,file,'WriteMode','append'); end
            end
            tif=Tiff(file,'r+');
            for page=1:4
                tif.setDirectory(page);
                native=sprintf('frameNumbers = %d\nacquisitionNumbers = %d',ceil(page/2),ceil(page/2));
                tif.setTag('ImageDescription',native); tif.rewriteDirectory();
            end
            tif.close();
            if obj.StayActive, obj.acqState='grab'; end
        end
        function abort(obj), obj.AbortCount=obj.AbortCount+1; obj.acqState='idle'; end
        function setPowerFraction(obj,value), obj.Power=value; end
        function value=read(~,~), value=3; end
        function healthy(~), end
        function stop(~), end
    end
end
