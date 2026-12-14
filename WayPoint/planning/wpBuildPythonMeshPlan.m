function plan=wpBuildPythonMeshPlan(scene,index,cfg)
% Isolated Python geometry process; calibration and playback stay in MATLAB.
    root=fileparts(fileparts(mfilename('fullpath')));
    python=fullfile(root,'build','python-slicer-env','Scripts','python.exe');
    if ~isfile(python)
        error('WPDesign:PythonSlicer','Python slicer environment is missing. Run tools/setupPythonSlicer.ps1.');
    end
    script=fullfile(root,'tools','python-slicer','slice_mesh.py');
    [~,jobName]=fileparts(tempname);
    folder=fullfile(tempdir,['wp-slicer-' jobName]);mkdir(folder);
    folderGuard=onCleanup(@()removeJobFolder(folder)); %#ok<NASGU>
    inputFile=fullfile(folder,'input.mat');outputFile=fullfile(folder,'output.mat');
    statusFile=fullfile(folder,'status.txt');
    object=scene.Objects{index};vertices=object.Points;faces=object.Faces;
    spacing=cfg.BeamWaist_um*(1-cfg.BeamOverlap);
    if isfield(cfg,'XYResolution_um'),spacing=cfg.XYResolution_um;end
    zstep=cfg.ZStep_um;fov=cfg.FOV_um;overlap=0;
    if isfield(cfg,'TileOverlap_um'),overlap=cfg.TileOverlap_um;end
    dimensions=max(vertices,[],1)-min(vertices,[],1);
    maxRows=(ceil(dimensions(3)/zstep)+1)*max(1,ceil(dimensions(2)/spacing))*max(1,ceil(dimensions(1)/max(eps,fov-overlap)));
    diskBacked=maxRows>1e6;
    if isfield(cfg,'DiskBacked'),diskBacked=logical(cfg.DiskBacked);end
    started=tic;cacheFolder='';
    result=[];cacheIndex='';cacheCenter=[];
    if diskBacked
        [key,cacheCenter,source]=wpMeshDiskCacheKey(vertices,faces,spacing,zstep,fov,overlap);
        cacheIndex=fullfile(root,'build','scan-cache','plan-index',[key '.mat']);
        if isfile(cacheIndex)
            cached=load(cacheIndex,'result','center','source');candidate=cached.result;
            same=isfield(cached,'source')&&isfield(cached.source,'Parameters')&&all(abs(cached.source.Parameters-source.Parameters)<=1e-9)&& ...
                isequal(cached.source.Faces,source.Faces)&& ...
                isequal(size(cached.source.Vertices),size(source.Vertices))&&all(abs(cached.source.Vertices-source.Vertices)<1e-7,'all');
            if same&&all(arrayfun(@(tile)all(cellfun(@isfile,tile.LayerFiles)),candidate.Tiles))
                result=candidate;delta=cacheCenter-cached.center;
                for ti=1:numel(result.Tiles)
                    result.Tiles(ti).XY=result.Tiles(ti).XY+delta(1:2);result.Tiles(ti).Z=result.Tiles(ti).Z+delta(3);
                end
                result.A=result.A+delta;result.B=result.B+delta;
                result.RepairedSliceZ_um=result.RepairedSliceZ_um+delta(3);
                if ~isempty(result.ProbeOffsets_um),result.ProbeOffsets_um(:,1)=result.ProbeOffsets_um(:,1)+delta(3);end
                cacheFolder=fileparts(result.Tiles(1).LayerFiles{1});
                fprintf('[WP Python slicer] Reusing completed disk geometry cache.\n');
            end
        end
        if isempty(result)&&isfield(cfg,'RequireDiskCache')&&cfg.RequireDiskCache
            error('WPScan:CacheMiss','No matching completed disk cache; verification refuses to rebuild.');
        end
        if isempty(result),cacheFolder=fullfile(root,'build','scan-cache','paths',jobName);mkdir(cacheFolder);end
    end
    cacheHit=~isempty(result);
    if isempty(result)
    save(inputFile,'vertices','faces','spacing','zstep','fov','overlap','-v7');
    process=System.Diagnostics.Process();process.StartInfo.FileName=python;
    process.StartInfo.Arguments=sprintf('"%s" --input "%s" --output "%s" --status "%s"',script,inputFile,outputFile,statusFile);
    if diskBacked,process.StartInfo.Arguments=[char(process.StartInfo.Arguments) sprintf(' --cache-dir "%s"',cacheFolder)];end
    process.StartInfo.UseShellExecute=false;process.StartInfo.CreateNoWindow=true;
    process.StartInfo.RedirectStandardError=true;
    process.Start();processGuard=onCleanup(@()closeWorker(process)); %#ok<NASGU>
    fprintf('[WP Python slicer] Started: %s\n',object.Name);
    last='';lastRead=tic;
    while ~process.HasExited
        pause(.05);
        if toc(lastRead)>.5&&isfile(statusFile)
            try
                current=fileread(statusFile);
                if ~strcmp(current,last)&&~isempty(current)
                    fprintf('[WP Python slicer] %s\n',current);last=current;
                end
            catch
                % Worker may be replacing this progress-only file.
            end
            lastRead=tic;
        end
    end
    if process.ExitCode~=0||~isfile(outputFile)
        details=char(process.StandardError.ReadToEnd());message=details;
        if isfile(statusFile)
            message=fileread(statusFile);
            fprintf(2,'[WP Python slicer details]\n%s\n',details);
        end
        if contains(message,'closed manifold'),id='WPDesign:OpenMesh';else,id='WPDesign:PythonSlicer';end
        error(id,'Python STL slicing failed: %s',message);
    end
    result=load(outputFile);
    if diskBacked
        cacheDir=fileparts(cacheIndex);if ~isfolder(cacheDir),mkdir(cacheDir);end
        center=cacheCenter;save(cacheIndex,'result','center','source','-v7');
    end
    end
    result.Statistics.CacheHit=cacheHit;
    if ~isstruct(result.Tiles)||isempty(result.Tiles)||~all(isfinite([result.A result.B]))
        error('WPDesign:PythonSlicer','Invalid Python slicer output.');
    end
    checkedSegments=0;checkedStrokes=0;
    for ti=1:numel(result.Tiles)
        tile=result.Tiles(ti);
        validateattributes(tile.XY,{'numeric'},{'size',[1 2],'finite','real'});
        validateattributes(tile.Z,{'numeric'},{'vector','finite','real'});
        if isfield(tile,'LayerFiles')
            assert(iscell(tile.LayerFiles)&&numel(tile.LayerFiles)==numel(tile.Z),'WPDesign:PythonSlicer','Mismatched disk layer index.');
            assert(all(cellfun(@isfile,tile.LayerFiles)),'WPDesign:PythonSlicer','A disk geometry layer was not written.');
            validateattributes(tile.LayerLength_um,{'numeric'},{'vector','finite','nonnegative'});
            validateattributes(tile.LayerSegmentCounts,{'numeric'},{'vector','integer','positive','finite'});
            validateattributes(tile.LayerStrokeCounts,{'numeric'},{'vector','integer','positive','finite'});
            assert(numel(tile.LayerLength_um)==numel(tile.Z)&&numel(tile.LayerSegmentCounts)==numel(tile.Z)&&numel(tile.LayerStrokeCounts)==numel(tile.Z), ...
                'WPDesign:PythonSlicer','Mismatched disk layer metadata.');
            checkedSegments=checkedSegments+sum(tile.LayerSegmentCounts);checkedStrokes=checkedStrokes+sum(tile.LayerStrokeCounts);
            continue;
        end
        assert(numel(tile.Z)==numel(tile.Segments)&&numel(tile.Z)==numel(tile.StrokePaths)&&numel(tile.Z)==numel(tile.StrokeEdges),'WPDesign:PythonSlicer','Mismatched layer arrays.');
        for zi=1:numel(tile.Z)
            seg=tile.Segments{zi};paths=tile.StrokePaths{zi};counts=tile.StrokeEdges{zi};
            validateattributes(seg,{'numeric'},{'2d','ncols',4,'finite','real'});
            assert(iscell(paths)&&numel(paths)==numel(counts)&&sum(counts)==size(seg,1),'WPDesign:PythonSlicer','Invalid returned stroke counts.');
            validateattributes(counts,{'numeric'},{'vector','integer','positive','finite'});
            points=vertcat(paths{:});
            validateattributes(points,{'numeric'},{'2d','ncols',2,'finite','real'});
            assert(all(abs([seg(:);points(:)])<=fov/2+1e-7),'WPDesign:PythonSlicer','Returned paths exceed calibrated field.');
            checkedSegments=checkedSegments+size(seg,1);checkedStrokes=checkedStrokes+numel(paths);
        end
    end
    assert(checkedSegments==result.Segments&&checkedStrokes==result.Strokes,'WPDesign:PythonSlicer','Returned plan totals do not match paths.');
    result.Statistics.RoundTrip_s=toc(started);
    plan=struct('Version',1,'A',result.A,'B',result.B,'Config',cfg,'Tiles',result.Tiles, ...
        'Segments',double(result.Segments),'Length_um',result.Length_um,'ExposedLength_um',result.Length_um, ...
        'Sampling_um',spacing,'BlankBetweenSegments',true,'Strokes',double(result.Strokes), ...
        'Description','Filled STL volume; Python Trimesh/Shapely; blanked between independent raster paths', ...
        'DesignObject',object,'RepairedSliceZ_um',result.RepairedSliceZ_um, ...
        'SliceProbeOffsets_um',result.ProbeOffsets_um,'SlicerStatistics',result.Statistics);
    plan.PathCacheFolder=cacheFolder;
    if ~isempty(result.RepairedSliceZ_um)
        warning('WPDesign:MeshSliceRepair', ...
            'Python repaired %d slice planes; maximum removed zero-area line length per plane %.6g um. Review the filled slice preview before playback.', ...
            numel(result.RepairedSliceZ_um),result.Statistics.max_removed_dangling_um);
    end
    fprintf('[WP Python slicer] Complete: %d planes, %d fields, %d segments; %.2f s including transfer/startup\n', ...
        result.Statistics.planes,numel(result.Tiles),result.Segments,result.Statistics.RoundTrip_s);
    plan=wpEnableContinuousPlan(plan);
end
function closeWorker(process)
    try
        if ~process.HasExited,process.Kill();process.WaitForExit();end
        process.Dispose();
    catch
    end
end
function removeJobFolder(folder)
    base=char(System.IO.Path.GetFullPath(tempdir));
    target=char(System.IO.Path.GetFullPath(folder));
    base=[regexprep(base,'[\\/]+$','') filesep];
    [~,name]=fileparts(target);
    assert(startsWith(target,base,'IgnoreCase',true)&&startsWith(name,'wp-slicer-'), ...
        'WPDesign:PythonSlicer','Refusing cleanup outside the slicer temporary directory.');
    if isfolder(target),rmdir(target,'s');end
end
