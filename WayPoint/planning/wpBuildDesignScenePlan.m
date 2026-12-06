function plan=wpBuildDesignScenePlan(scene,cfg,indices)
% Plan every object in scene order using one exposure recipe.
    if isempty(scene.Objects)
        error('WPDesign:Selection','Add an object to the scene.');
    end
    if nargin < 3, indices = 1:numel(scene.Objects); end
    objectPlans = cell(size(indices));
    for i = 1:numel(indices)
        index = indices(i);
        object = scene.Objects{index};
        if strcmp(object.Kind,'channel')
            channelCfg=cfg;
            channelCfg.Diameter_um=object.Diameter;
            objectPlan=wpBuildChannelPlan(object.Points(1,:),object.Points(2,:),channelCfg);
            objectPlan.DesignObject=object;
        else
            objectPlan=wpBuildDesignContourPlan(scene,index,cfg);
        end
        objectPlans{i}=objectPlan;
    end
    plan=objectPlans{1};
    if isscalar(objectPlans),return;end

    % Store each raster layer as one continuous path, just as in a
    % standalone channel plan. Separate objects retain separate strokes.
    tileGroups=cell(size(objectPlans));
    for i=1:numel(objectPlans)
        part=objectPlans{i};
        tiles=part.Tiles(:);
        if ~isfield(tiles,'StrokePaths')
            for t=1:numel(tiles)
                for z=1:numel(tiles(t).Z)
                    [paths,counts]=wpChannelLayerPaths(tiles(t),z,false);
                    tiles(t).StrokePaths{z}=paths;
                    tiles(t).StrokeEdges{z}=counts;
                end
            end
        end
        tileGroups{i}=tiles;
    end
    bounds=cellfun(@(p)[p.A;p.B],objectPlans,'UniformOutput',false);
    bounds=vertcat(bounds{:});
    plan.A=min(bounds,[],1);
    plan.B=max(bounds,[],1);
    plan.Config=cfg;
    plan.Tiles=vertcat(tileGroups{:});
    plan.Segments=sum(cellfun(@(p)p.Segments,objectPlans));
    plan.Length_um=sum(cellfun(@(p)p.Length_um,objectPlans));
    plan.ExposedLength_um=sum(cellfun(@(p)p.ExposedLength_um,objectPlans));
    plan.Strokes=sum(cellfun(@(p)p.Strokes,objectPlans));
    plan.BlankBetweenSegments=true;
    plan.Description='Design scene exposure in object order';
    plan=rmfield(plan,'DesignObject');
    plan.DesignObjects=cellfun(@(p)p.DesignObject,objectPlans,'UniformOutput',false);
end
