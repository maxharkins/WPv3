function data=wpReadScanLayer(tile,layer)
% Read one immutable geometry layer; retain at most one layer in memory.
    persistent lastFile lastData
    file=char(tile.LayerFiles{layer});
    if ~isfile(file),error('WPScan:CacheMissing','Scan path cache is missing: %s. Slice again.',file);end
    if isempty(lastFile)||~strcmp(file,lastFile)
        data=load(file,'segments','paths','counts','pathKeys','length_um');
        assert(iscell(data.paths)&&numel(data.paths)==numel(data.counts)&&sum(data.counts)==size(data.segments,1), ...
            'WPScan:CacheInvalid','Invalid cached geometry layer. Slice again.');
        lastFile=file;lastData=data;
    else
        data=lastData;
    end
end
