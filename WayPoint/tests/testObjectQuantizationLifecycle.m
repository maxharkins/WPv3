function testObjectQuantizationLifecycle()
% Ownership only: no native slicer, Slice-button callback, or acquisition.
    root = fileparts(fileparts(mfilename('fullpath')));
    addpath(fullfile(root,'models'),fullfile(root,'app','helpers'));
    object = WPScene.createObject('pointcloud','Original','Points',[0 0 0;1 2 3]);
    scene = WPScene(object);
    guard = onCleanup(@()delete(scene)); %#ok<NASGU>
    first = attachJob(scene,1);
    assert(isfile(first) && ~scene.hObjects{1}.QuantizationDirty);
    assert(isequal(scene.hObjects{1}.Quantization.Header.Size,[1 1 1]));
    copyIndex = scene.duplicateObject(1);
    assert(isempty(scene.hObjects{copyIndex}.Quantization) && scene.hObjects{copyIndex}.QuantizationDirty);
    assert(isfile(first));
    scene.moveObject(1,2);
    replacement = attachJob(scene,2);
    assert(~isfile(first) && isfile(replacement));
    invalidCleanup = onCleanup(@()[]);
    try
        scene.setObjectQuantization(2,struct('FilePath',[tempname,'.wps']),invalidCleanup);
        error('Test:MissingError','Expected invalid result rejection');
    catch err
        assert(strcmp(err.identifier,'WPScene:QuantizationFile'));
    end
    assert(isfile(replacement));
    scene.removeObject(2);assert(~isfolder(fileparts(replacement)));
    standalone = attachJob(scene,1);scene.clearObjectQuantization(1);
    assert(~isfolder(fileparts(standalone)) && isempty(scene.hObjects{1}.Quantization));

    app.UIFigure = uifigure('Visible','off');app.hScene = scene;
    figureGuard = onCleanup(@()deleteFigure(app.UIFigure)); %#ok<NASGU>
    setupSceneCleanup(app);setupSceneCleanup(app);
    closing = attachJob(scene,1);
    delete(app.UIFigure);
    assert(isvalid(scene) && ~isfolder(fileparts(closing)));
    assert(isempty(scene.hObjects{1}.Quantization) && scene.hObjects{1}.QuantizationDirty);
    last = attachJob(scene,1);delete(scene);
    assert(~isfolder(fileparts(last)));
    clear guard;
    fprintf('Quantization ownership, duplication, replacement, deletion, and app-close cleanup checks passed\n');
end

function path = attachJob(scene,index)
    folder = tempname;mkdir(folder);
    cleanup = onCleanup(@()rmdir(folder,'s'));
    path = fullfile(folder,'masks.wps');
    fid = fopen(path,'w');fwrite(fid,uint8(1));fclose(fid);
    quantization = struct('FilePath',path,'Header',struct('Size',[1 1 1]));
    scene.setObjectQuantization(index,quantization,cleanup);
    % Local cleanup reference disappears here; the scene retains ownership.
end

function deleteFigure(figure)
    if isgraphics(figure),delete(figure);end
end
