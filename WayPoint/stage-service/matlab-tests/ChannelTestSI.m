classdef ChannelTestSI < handle
    properties
        acqState='idle'
        hRoiManager
        hStackManager
        hFastZ
        hBeams
        hChannels
        hScan2D
        hMotors
        Fail=false
        hUserFunctions
        GrabCalls=0
        SliceDoneDelay_s=0
        SliceDoneFcn=[]
        BeforeSnapshotFcn=[]
    end
    methods
        function obj=ChannelTestSI()
            names={'hRoiManager','hStackManager','hFastZ','hBeams','hChannels','hScan2D','hMotors'};
            for k=1:numel(names),obj.(names{k})=ChannelTestDevice();end
            obj.hScan2D.hBeams={ChannelTestDevice()};
            obj.hScan2D.hBeams{1}.PowerWriteGuard=@()assert(strcmp(obj.acqState,'idle'), ...
                'Test:ReservedAO','Manual beam AO write during native acquisition');
            obj.hUserFunctions=ChannelTestUserFunctions();
        end
        function startGrab(obj)
            if obj.Fail,error('Test:Grab','Simulated grab failure');end
            obj.GrabCalls=obj.GrabCalls+1;
            assert(obj.hStackManager.enable&&strcmp(obj.hStackManager.stackMode,'slow')&&strcmp(obj.hStackManager.stackActuator,'motor'),'Native motor slow-Z stack required');
            assert(obj.hChannels.loggingEnable,'Saving disabled');
            file=fullfile(obj.hScan2D.logFilePath,sprintf('%s_%05d.tif',obj.hScan2D.logFileStem,obj.hScan2D.logFileCounter));
            tags=struct('ImageLength',8,'ImageWidth',8,'Photometric',Tiff.Photometric.MinIsBlack, ...
                'BitsPerSample',16,'SamplesPerPixel',1,'RowsPerStrip',8, ...
                'PlanarConfiguration',Tiff.PlanarConfiguration.Chunky, ...
                'ImageDescription',sprintf('NativeScanImageZoom=%g',obj.hRoiManager.scanZoomFactor));
            t=Tiff(file,'w');guard=onCleanup(@()t.close());
            obj.acqState='grab';frame=0;stack=obj.hStackManager;
            stack.volumesDone=0;stack.slicesDone=0;
            for v=1:stack.numVolumes
                for zi=1:stack.numSlices
                    if ~wpMosaicContinuation('preserveZ',stack)
                        obj.hMotors.moveSample([NaN NaN stack.arbitraryZs(zi)],false);
                    end
                    if ~isempty(obj.BeforeSnapshotFcn),obj.BeforeSnapshotFcn();end
                    wpMosaicContinuation('snapshot',stack);
                    for f=1:stack.framesPerSlice
                        if frame>0,t.writeDirectory();end
                        frame=frame+1;
                        tags.ImageDescription=sprintf('frameNumbers = %d\nacquisitionNumbers = %d\nNativeScanImageZoom=%g', ...
                            f,(v-1)*stack.numSlices+zi,obj.hRoiManager.scanZoomFactor);
                        t.setTag(tags);t.write(uint16(ones(8)*(v*100+zi)));
                    end
                    stack.volumesDone=v-1;stack.slicesDone=zi;
                    if zi==stack.numSlices,stack.volumesDone=v;stack.slicesDone=0;end
                    if obj.SliceDoneDelay_s>0,pause(obj.SliceDoneDelay_s);end
                    if ~isempty(obj.SliceDoneFcn),obj.SliceDoneFcn();end
                    notify(obj.hUserFunctions,'sliceDone');
                    if strcmp(obj.acqState,'idle'),error('Test:Abort','Native volume mock aborted');end
                    if v<stack.numVolumes||zi<stack.numSlices
                        ready=false;
                        deferred=wpMosaicContinuation('defer',stack,@resumeSlice);
                        while deferred&&~ready
                            if wpMosaicContinuation('pump',stack),obj.abort();error('Test:Abort','Deferred acquisition aborted');end
                            pause(.005);
                        end
                    end
                end
            end
            obj.acqState='idle';clear guard;
            obj.hScan2D.logFileCounter=obj.hScan2D.logFileCounter+1;
            function resumeSlice(),ready=true;end
        end
        function abort(obj),obj.acqState='idle';end
    end
end
