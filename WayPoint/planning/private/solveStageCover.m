function [centers, stats] = solveStageCover(rectangles, coreSize)
% Native sparse bin incidence + SetCoveringSolver; no MATLAB geometric union.
    root=fileparts(fileparts(fileparts(mfilename('fullpath'))));
    build=fullfile(root,'native','stagecover','build');
    if ispc
        candidates={fullfile(build,'Release','wpstagecover.exe'),fullfile(build,'wpstagecover.exe')};
    else
        candidates={fullfile(build,'wpstagecover')};
    end
    exe='';
    for i=1:numel(candidates)
        if isfile(candidates{i}),exe=candidates{i};break;end
    end
    if isempty(exe)
        error('WPPlan:NotBuilt',['Build the stage covering backend: ', ...
            'cmake -S WayPoint/native/stagecover -B WayPoint/native/stagecover/build -DCMAKE_BUILD_TYPE=Release; ', ...
            'cmake --build WayPoint/native/stagecover/build --config Release --target wpstagecover --parallel']);
    end
    folder=tempname;mkdir(folder);guard=onCleanup(@()rmdir(folder,'s')); %#ok<NASGU>
    input=fullfile(folder,'rectangles.dat');output=fullfile(folder,'fields.dat');
    fid=fopen(input,'w');
    if fid<0,error('WPPlan:File','Cannot create native coverage input.');end
    closeInput=onCleanup(@()fclose(fid));
    % Local search is capped at 50 ms, 10k iterations, or 1k stalled iterations.
    fprintf(fid,'%.17g %.17g %d\n',coreSize,.05,size(rectangles,1));
    fprintf(fid,'%.17g %.17g %.17g %.17g\n',rectangles.');
    clear closeInput;
    [status,message]=system(sprintf('"%s" "%s" "%s" 2>&1',exe,input,output));
    if status~=0,error('WPPlan:Solver','Native covering failed: %s',message);end
    [centers,stats]=readOutput(output);
end

function [centers,stats]=readOutput(output)
% Close the result before the caller removes its directory, including on error.
    fid=fopen(output,'r');
    if fid<0,error('WPPlan:File','Native covering produced no output.');end
    closeOutput=onCleanup(@()fclose(fid)); %#ok<NASGU>
    header=fscanf(fid,'%f',4);
    centers=fscanf(fid,'%f',[2 Inf]).';
    if numel(header)~=4 || size(centers,1)~=header(1) || size(centers,2)~=2 || any(~isfinite(centers),'all')
        error('WPPlan:Solver','Invalid native coverage output.');
    end
    stats=header(2:4);
end
