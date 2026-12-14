function quantizeSTLVolume(stlPath, outPath, resXY_um, resZ_um)
    exe = findQuantizerExecutable();

    % C++ volume quantizer
    cmd = sprintf( ...
        '"%s" "%s" --xy %.17g --z %.17g --backend auto --out "%s"', ...
        exe, stlPath, resXY_um, resZ_um, outPath);
    
    [status, message] = system([cmd ' 2>&1']);
    
    if status ~= 0
        error('WPQuantizer:Failed', '%s', message);
    end

end
