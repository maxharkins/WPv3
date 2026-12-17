function testNativeSlicer()
% Exercise MATLAB discovery, DLL loading, binary STL input and rectangle output.
    root=fileparts(fileparts(mfilename('fullpath')));
    addpath(fullfile(root,'models'),fullfile(root,'geometry','slicing'));
    points=[0 0 0;10 0 0;10 10 0;0 10 0;0 0 10;10 0 10;10 10 10;0 10 10];
    faces=[1 3 2;1 4 3;5 6 7;5 7 8;1 2 6;1 6 5; ...
        2 3 7;2 7 6;3 4 8;3 8 7;4 1 5;4 5 8];
    object=WPScene.createObject('mesh','CPU slicer check','Points',points,'Faces',faces);
    [slices,cleanup]=slice3DObject(object);
    assert(isequal(slices.Header.Size,uint64([10 10 10])));
    layers=0; pixels=0;
    readSliceRectangles(slices.FilePath,@consume);
    assert(layers==10 && pixels==1000);
    folder=fileparts(slices.FilePath);
    clear cleanup;
    assert(~isfolder(folder));
    fprintf('testNativeSlicer passed: %s\n',findSlicerExecutable());
    function consume(~,rectangles)
        layers=layers+1;
        pixels=pixels+sum(double(rectangles(:,3)).*double(rectangles(:,4)));
    end
end
