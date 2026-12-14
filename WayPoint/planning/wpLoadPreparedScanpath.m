function [queue,scene,defaults]=wpLoadPreparedScanpath(file)
% Restore reusable geometry, never recorded hardware waveforms or run state.
    value=load(file,'scanpath');
    assert(isfield(value,'scanpath'),'WPScan:Format','This file contains no saved scanpath.');
    s=value.scanpath;
    assert(isstruct(s)&&isscalar(s)&&all(isfield(s,{'Format','Version','Queue','Scene','Defaults'}))&& ...
        strcmp(s.Format,'WayPoint prepared scanpath')&&s.Version==1,'WPScan:Format','Unsupported scanpath file.');
    queue=s.Queue;scene=s.Scene;defaults=wpDesignScanRecipe(s.Defaults);
    assert(isstruct(queue)&&isscalar(queue)&&all(isfield(queue,{'Objects','ObjectiveCalibration'}))&& ...
        iscell(queue.Objects)&&~isempty(queue.Objects),'WPScan:Format','Invalid scanpath queue.');
    assert(isequaln(queue.ObjectiveCalibration,wpObjectiveProfile()),'WPScan:Calibration', ...
        'Saved scanpath uses a different objective or calibration. Select the original calibration or rebuild the scanpath.');
    checked=WPDesignScene;checked.restore(scene);
    assert(numel(queue.Objects)==numel(checked.Objects),'WPScan:Format','Scene and scanpath object counts differ.');
    folder='';files={};
    keys=containers.Map('KeyType','char','ValueType','char');
    duration=0;
    try
    for k=1:numel(queue.Objects)
        part=queue.Objects{k};
        assert(isstruct(part)&&all(isfield(part,{'A','B','Config','Tiles','DesignObject'})), ...
            'WPScan:Format','Invalid scanpath object.');
        validateattributes([part.A part.B],{'numeric'},{'size',[1 6],'finite','real'});
        assert(isequaln(part.DesignObject,scene.Objects{k}),'WPScan:Format','Scene and scanpath geometry differ.');
        for t=1:numel(part.Tiles)
            tile=part.Tiles(t);
            validateattributes(tile.XY,{'numeric'},{'size',[1 2],'real','finite'});
            validateattributes(tile.Z,{'numeric'},{'vector','real','finite','nonempty'});
            if isfield(tile,'LayerFiles')&&~isempty(tile.LayerFiles)
                assert(numel(tile.LayerFiles)==numel(tile.Z),'WPScan:Format','Layer index does not match Z planes.');
                for z=1:numel(tile.LayerFiles)
                    key=char(tile.LayerFiles{z});
                    assert(~isempty(regexp(key,'^layer_[0-9]{8}$','once')),'WPScan:Format','Invalid embedded layer name.');
                    if ~isKey(keys,key)
                        entry=load(file,key);assert(isfield(entry,key),'WPScan:Format','Missing embedded geometry layer.');
                        data=entry.(key);validateLayer(data,part.Config.FOV_um);
                        if isempty(folder),folder=tempname;mkdir(folder);end
                        target=fullfile(folder,[key '.mat']);files{end+1}=target; %#ok<AGROW>
                        save(target,'-struct','data','-v7');keys(key)=target;
                    end
                    part.Tiles(t).LayerFiles{z}=keys(key);
                end
            else
                contour=isfield(part,'BlankBetweenSegments')&&part.BlankBetweenSegments;
                for z=1:numel(tile.Z)
                    [paths,counts,segments]=wpChannelLayerPaths(tile,z,contour);
                    validateLayer(struct('paths',{paths},'counts',counts,'segments',segments),part.Config.FOV_um);
                end
            end
        end
        part=wpUpdateScanpathExecution(part,part.Config.ScanSpeed_mm_s,part.Config.Power_pct);
        queue.Objects{k}=part;duration=duration+mean(part.Estimate.AblationRange_s);
    end
    queue.Duration_s=duration;
    catch failure
        for n=1:numel(files),if isfile(files{n}),delete(files{n});end,end
        if ~isempty(folder)&&isfolder(folder),rmdir(folder);end
        rethrow(failure);
    end
end
function validateLayer(data,fov)
    assert(isstruct(data)&&all(isfield(data,{'paths','counts','segments'}))&&iscell(data.paths)&& ...
        numel(data.paths)==numel(data.counts),'WPScan:Format','Invalid saved geometry layer.');
    validateattributes(data.segments,{'numeric'},{'2d','ncols',4,'real','finite'});
    validateattributes(data.counts,{'numeric'},{'vector','integer','positive','finite'});
    assert(sum(data.counts)==size(data.segments,1),'WPScan:Format','Saved segment counts differ.');
    for k=1:numel(data.paths)
        validateattributes(data.paths{k},{'numeric'},{'2d','ncols',2,'real','finite','nonempty'});
        assert(size(data.paths{k},1)>=2,'WPScan:Format','A stroke needs at least two points.');
        assert(all(abs(data.paths{k})<=fov/2+1e-6,'all'),'WPScan:FOV','Saved path exceeds its calibrated field.');
    end
    assert(all(abs(data.segments)<=fov/2+1e-6,'all'),'WPScan:FOV','Saved segments exceed their calibrated field.');
end
