function testNanoRectangles()
root=fileparts(fileparts(mfilename('fullpath')));addpath(fullfile(root,'geometry','slicing'));
object.is3DBase=true;object.Faces=[1 3 2;1 2 4;1 4 3;2 3 4];
object.Points=[0 0 0;4 0 0;0 4 0;0 0 4];
object.ScanSettings=struct('slice_xy_resolution_um',.25,'slice_z_resolution_um',.5);
[quantization,cleanup]=quantize3DObject(object);
folder=fileparts(quantization.FilePath);
assert(strcmp(quantization.Header.Format,'rectangles'));
assert(isequal(quantization.Header.Size,uint64([16 16 8])));
count=0;occupied=0;
readQuantizedRectangles(quantization.FilePath,@consume);
assert(count==8 && occupied>0);
clear cleanup;assert(~isfolder(folder));
fprintf('MATLAB NanoVDB wrapper, rectangle streaming, coordinates, and cleanup passed\n');
function consume(layer,rects)
 assert(layer.Index==uint64(count));count=count+1;
 assert(size(rects,2)==4);
 occupied=occupied+sum(double(rects(:,3)).*double(rects(:,4)));
end
end
