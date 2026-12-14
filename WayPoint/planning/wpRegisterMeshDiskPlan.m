function index=wpRegisterMeshDiskPlan(inputFile,outputFile)
% Register a completed offline build for reuse by the live Slice action.
    input=load(inputFile);result=load(outputFile);
    assert(isfield(result.Tiles,'LayerFiles'),'WPScan:DiskPlan','Expected a completed disk-backed geometry plan.');
    if all([result.Tiles.LayerStrokeCounts]==1)
        files=[result.Tiles.LayerFiles];lengths=[result.Tiles.LayerLength_um];
        [~,uniqueLayers]=unique(files);
        if numel(uniqueLayers)==result.Statistics.unique_strokes
            result.Statistics.unique_exposure_samples=sum(max(2,ceil(lengths(uniqueLayers)/input.spacing)));
        end
    end
    [key,center,source]=wpMeshDiskCacheKey(input.vertices,input.faces,input.spacing,input.zstep,input.fov,input.overlap);
    root=fileparts(fileparts(mfilename('fullpath')));
    folder=fullfile(root,'build','scan-cache','plan-index');if ~isfolder(folder),mkdir(folder);end
    index=fullfile(folder,[key '.mat']);save(index,'result','center','source','-v7');
    fprintf('Registered disk geometry cache: %s\n',index);
end
