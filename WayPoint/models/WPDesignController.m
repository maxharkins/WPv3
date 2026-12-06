classdef WPDesignController < handle
    properties
        hWindow = []
        DefaultScanSettings = []
    end
    properties (SetAccess=private)
        hScene
        hScanPlan = []
        RunStatus = {}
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
            tf = ~isempty(self.hScanPlan) && self.hScanPlan.Revision == self.hScene.Revision;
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
                    'TileOverlap_um',recipe.TileOverlap_um,'AllowUnsyncedBeam',false);
                try
                    part = wpBuildDesignScenePlan(scene,cfg,k);
                    if ~optics.DeepFirst
                        for t = 1:numel(part.Tiles)
                            for field = ["Z","Segments","StrokePaths","StrokeEdges"]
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
            self.hScanPlan = struct('Revision',revision,'Objects',{queue},'Duration_s',duration);
            self.RunStatus = repmat({'Pending'},size(queue));
        end

        function clearPlan(self)
            self.hScanPlan = [];
            self.RunStatus = {};
        end

        function beginRun(self)
            self.RunStatus(:) = {'Pending'};
        end

        function setRunStatus(self,index,status)
            self.RunStatus{index} = status;
        end
    end
end
