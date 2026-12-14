function paths=wpSaveScanSnapshot(snapshot,kind,folder)
% Save full-fidelity MAT and readable JSON before any scan movement/exposure.
% Errors are intentional: a scan must not proceed without its parameters.
    if nargin<3
        ctx=wpEnsureDailyExperimentFolder('Create',true);folder=ctx.subdirs.metadata;
    end
    if ~isfolder(folder),error('WPScan:SnapshotFolder','Scan metadata folder does not exist: %s',folder);end
    [~,unique]=fileparts(tempname(folder));
    name=[kind '-' char(datetime('now','Format','yyyyMMdd-HHmmss-SSS')) '-' unique];
    paths=struct('mat',fullfile(folder,[name '.mat']),'json',fullfile(folder,[name '.json']));
    snapshot.SchemaVersion=1;
    snapshot.SavedAt=char(datetime('now','Format',"yyyy-MM-dd'T'HH:mm:ss.SSSXXX",'TimeZone','local'));
    snapshot.Outputs=paths;
    % MAT retains polyshape geometry and exact numeric arrays. JSON represents
    % polygons by their vertices, and dates/functions by readable strings.
    save(paths.mat,'snapshot','-v7.3','-nocompression');
    text=jsonencode(readable(snapshot),'PrettyPrint',true);
    fid=fopen(paths.json,'w','n','UTF-8');
    if fid<0,error('WPScan:SnapshotWrite','Cannot open scan metadata: %s',paths.json);end
    cleanup=onCleanup(@()closeFile(fid)); %#ok<NASGU>
    count=fwrite(fid,unicode2native(text,'UTF-8'),'uint8');
    if count~=numel(unicode2native(text,'UTF-8'))||fclose(fid)~=0
        error('WPScan:SnapshotWrite','Could not finish writing scan metadata: %s',paths.json);
    end
end
function closeFile(fid)
    % The success path already checked fclose's result. On error, close only
    % this snapshot's descriptor; querying all open files is deprecated.
    try
        name=fopen(fid);
        if ~isempty(name),fclose(fid);end
    catch
        % An already-closed descriptor needs no cleanup.
    end
end
function value=readable(value)
    if (isnumeric(value)||islogical(value)) && numel(value)>4096
        % Exact samples remain in the MAT snapshot. Expanding millions of
        % repeated waveform samples as JSON stalls preparation unnecessarily.
        value=struct('Storage','Exact array in companion MAT snapshot', ...
            'Class',class(value),'Size',size(value),'Elements',numel(value));
    elseif isa(value,'polyshape')
        value=struct('Type','polyshape','Vertices_um',value.Vertices);
    elseif isa(value,'datetime')||isa(value,'duration')
        value=string(value);
    elseif isa(value,'function_handle')
        value=func2str(value);
    elseif isstruct(value)
        names=fieldnames(value);
        for i=1:numel(value)
            for k=1:numel(names),value(i).(names{k})=readable(value(i).(names{k}));end
        end
    elseif iscell(value)
        value=cellfun(@readable,value,'UniformOutput',false);
    end
end
