classdef WPDesignController < handle
    properties
        hWindow = []
        DefaultScanSettings = []
    end
    properties (SetAccess=private)
        hScene
        hScanPlan = []
        RunStatus = {}
        PreparedObjects = {}
    end
    properties (Dependent, SetAccess=private)
        PlanIsCurrent
    end
    methods
        function self = WPDesignController(scene)
            if nargin == 0
                scene = WPDesignScene;
            end
            self.hScene = scene;
        end

        function tf = get.PlanIsCurrent(self)
            tf = ~isempty(self.hScanPlan) && self.hScanPlan.Revision == self.hScene.Revision && ...
                isfield(self.hScanPlan,'ObjectiveCalibration') && ...
                isequal(self.hScanPlan.ObjectiveCalibration,wpObjectiveProfile());
        end

        function prepare(self, defaults, optics)
            scene = self.hScene;
            scene.ensureCircleStyles();
            if isempty(scene.Objects)
                error('WPDesign:Selection','Add an object to the scene.');
            end
            revision = scene.Revision;
            queue = cell(size(scene.Objects));
            duration = 0;
            for k = 1:numel(queue)
                object = scene.Objects{k};
                recipe = scene.scanSettings(k,defaults);
                [fov,zoom] = wpAblationFOV(optics.Zoom);
                spacing = recipe.XYResolution_um;
                if ~isfield(optics,'BeamWaist'),optics.BeamWaist=.8;end
                cfg = struct('ZStep_um',recipe.ZStep_um,'BeamWaist_um',optics.BeamWaist, ...
                    'BeamOverlap',0,'XYResolution_um',spacing, ...
                    'ScanSpeed_mm_s',recipe.ScanSpeed_mm_s,'Power_pct',recipe.Power_pct,'FOV_um',fov,'Zoom',zoom, ...
                    'TileOverlap_um',recipe.TileOverlap_um,'AllowUnsyncedBeam',true,'ContinuousFill',true);
                try
                    part = wpBuildDesignScenePlan(scene,cfg,k);
                    if ~optics.DeepFirst
                        for t = 1:numel(part.Tiles)
                            for field = ["Z","Segments","StrokePaths","StrokeEdges","LayerFiles","LayerLength_um","LayerSegmentCounts","LayerStrokeCounts","StrokeSpeeds","StrokeExposureEdges"]
                                if isfield(part.Tiles,field)
                                    part.Tiles(t).(field) = flip(part.Tiles(t).(field));
                                end
                            end
                        end
                    end
                    part.Estimate = wpEstimateChannelTime(part);
                catch ME
                    error('WPDesign:Prepare','Object %d (%s): %s',k,object.Name,ME.message);
                end
                queue{k} = part;
                duration = duration + mean(part.Estimate.AblationRange_s);
            end
            self.hScanPlan = struct('Revision',revision,'Objects',{queue},'Duration_s',duration,'ObjectiveCalibration',wpObjectiveProfile());
            self.RunStatus = repmat({'Pending'},size(queue));
            self.PreparedObjects = scene.Objects;
        end

        function saveScanpath(self,file)
            assert(self.PlanIsCurrent,'WPScan:Stale','Slice the current scene before saving a scanpath.');
            wpSavePreparedScanpath(file,self.hScanPlan,self.hScene.snapshot(),self.DefaultScanSettings);
        end

        function loadScanpath(self,file)
            [queue,scene,defaults]=wpLoadPreparedScanpath(file);
            self.hScene.restore(scene);
            queue.Revision=self.hScene.Revision;
            self.DefaultScanSettings=defaults;
            self.hScanPlan=queue;
            self.PreparedObjects=self.hScene.Objects;
            self.RunStatus=repmat({'Pending'},size(queue.Objects));
        end

        function translateScanpath(self,offset)
            assert(self.PlanIsCurrent,'WPScan:Stale','Prepare or import a scanpath before moving it.');
            validateattributes(offset,{'numeric'},{'size',[1 3],'finite','real'});
            queue=self.hScanPlan;
            for k=1:numel(queue.Objects)
                self.hScene.transform(k,offset,[1 1 1],0);
                part=queue.Objects{k};part.A=part.A+offset;part.B=part.B+offset;
                for t=1:numel(part.Tiles)
                    part.Tiles(t).XY=part.Tiles(t).XY+offset(1:2);
                    part.Tiles(t).Z=part.Tiles(t).Z+offset(3);
                end
                if isfield(part,'RepairedSliceZ_um'),part.RepairedSliceZ_um=part.RepairedSliceZ_um+offset(3);end
                part.DesignObject=self.hScene.Objects{k};
                queue.Objects{k}=part;
            end
            queue.Revision=self.hScene.Revision;self.hScanPlan=queue;
            self.PreparedObjects=self.hScene.Objects;
            self.RunStatus=repmat({'Pending'},size(queue.Objects));
        end

        function reused=updateExecutionSettings(self)
            % Rebind only power/speed edits; all geometry and spacing must match.
            reused=false;queue=self.hScanPlan;objects=self.hScene.Objects;
            if isempty(queue)||numel(objects)~=numel(self.PreparedObjects)|| ...
                    ~isequaln(queue.ObjectiveCalibration,wpObjectiveProfile()),return;end
            for k=1:numel(objects)
                a=objects{k};b=self.PreparedObjects{k};
                for name={'ScanSettings','ScanGroup'}
                    if isfield(a,name{1}),a=rmfield(a,name{1});end
                    if isfield(b,name{1}),b=rmfield(b,name{1});end
                end
                if ~isequaln(a,b),return;end
                recipe=self.hScene.scanSettings(k,self.DefaultScanSettings);
                cfg=queue.Objects{k}.Config;
                for name={'XYResolution_um','ZStep_um','TileOverlap_um'}
                    if recipe.(name{1})~=cfg.(name{1}),return;end
                end
                queue.Objects{k}=wpUpdateScanpathExecution(queue.Objects{k},recipe.ScanSpeed_mm_s,recipe.Power_pct);
                queue.Objects{k}.DesignObject=objects{k};
            end
            queue.Duration_s=sum(cellfun(@(p)mean(p.Estimate.AblationRange_s),queue.Objects));
            queue.Revision=self.hScene.Revision;self.hScanPlan=queue;
            self.PreparedObjects=objects;
            self.RunStatus=repmat({'Pending'},size(queue.Objects));reused=true;
        end

        function clearPlan(self)
            self.hScanPlan = [];
            self.RunStatus = {};
            self.PreparedObjects = {};
        end

        function beginRun(self)
            self.RunStatus(:) = {'Pending'};
        end

        function setRunStatus(self,index,status)
            self.RunStatus{index} = status;
        end
    end
end
