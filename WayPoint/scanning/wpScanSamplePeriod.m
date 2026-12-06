function period=wpScanSamplePeriod(length_um,samples,speed_mm_s)
% Commanded traversal time distributed over uniform arc-length samples.
    validateattributes(length_um,{'numeric'},{'scalar','real','finite','positive'});
    validateattributes(samples,{'numeric'},{'scalar','integer','positive','finite'});
    validateattributes(speed_mm_s,{'numeric'},{'scalar','real','finite','positive'});
    period=length_um/(samples*1000*speed_mm_s);
end
