function wpWriteSimulationJob(plan,file)
% Save the simulated playback input from the finished WayPoint geometry.
    assert(~isfile(file),'WPScan:JobFile','Job already exists: %s',file);
    folder=fileparts(file);
    if isempty(folder), folder=pwd; end
    partial=[tempname(folder) '.partial'];
    cleanup=onCleanup(@()removePartial(partial)); %#ok<NASGU>
    spacing=plan.Execution.ScanSettings.scan_hatch_spacing_um;
    rate=plan.Execution.ScanSettings.scan_speed_mm_s*1000/spacing;
    validateattributes(rate,{'numeric'},{'scalar','positive','finite','<=',1e7});
    validateattributes(spacing,{'numeric'},{'scalar','positive','finite'});
    settle=max(1,ceil(.002*rate));
    [fid,message]=fopen(partial,'wt');
    if fid<0, error('WPScan:JobFile','Cannot save simulation job: %s',message); end
    closeFile=onCleanup(@()fclose(fid));
    fprintf(fid,'WP_SCAN_JOB 1\nSETTINGS simulation %.17g %.17g 0 %d\n',rate,spacing,settle);
    layers=0;
    for t=1:numel(plan.Tiles)
        tile=plan.Tiles(t);
        validateattributes(tile.XY,{'numeric'},{'numel',2,'finite','real'});
        for k=1:numel(tile.Z)
            xy=tile.PathsXY_um{k};
            validateattributes(xy,{'numeric'},{'2d','ncols',2,'finite','real'});
            validateattributes(tile.Z(k),{'numeric'},{'scalar','finite','real'});
            mask=tile.PathInfo{k}.LaserOn(:);
            if size(xy,1)<2 || numel(mask)~=size(xy,1)-1 || any(mask~=0 & mask~=1)
                error('WPScan:JobPath','Tile %d layer %d needs a path and one beam state per edge.',t,k);
            end
            fprintf(fid,'LAYER %d %d %.17g %.17g %.17g %.17g %.17g\n',t,k,tile.XY(1), ...
                tile.XY(2),tile.Z(k),xy(1,1),xy(1,2));
            for first=1:4096:numel(mask)
                last=min(first+4095,numel(mask));
                fprintf(fid,'EDGE %.17g %.17g %d\n',[xy(first+1:last+1,:),double(mask(first:last))].');
            end
            fprintf(fid,'END_LAYER\n');
            layers=layers+1;
        end
    end
    if layers==0, error('WPScan:JobEmpty','The simulation job has no layers.'); end
    fprintf(fid,'END_JOB\n');
    [message,number]=ferror(fid);
    if number~=0, error('WPScan:JobFile','Cannot finish simulation job: %s',message); end
    clear closeFile
    [ok,message]=movefile(partial,file);
    if ~ok, error('WPScan:JobFile','Cannot publish simulation job: %s',message); end
end
function removePartial(file)
    if isfile(file), delete(file); end
end
