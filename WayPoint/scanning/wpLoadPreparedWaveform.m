function waveform=wpLoadPreparedWaveform(reference)
% Called with the beam blanked; no generation or hardware communication here.
    if ~isfield(reference,'WaveformFile'),waveform=reference;return;end
    if ~isfile(reference.WaveformFile)
        error('WPScan:CacheMissing','Prepared waveform is missing: %s. Run stopped with beam blanked.',reference.WaveformFile);
    end
    if isfield(reference,'ByteOffset')
        file=fopen(reference.WaveformFile,'r','ieee-le');
        assert(file>=0,'WPScan:CacheMissing','Cannot open packed waveform cache.');
        guard=onCleanup(@()fclose(file));
        assert(fseek(file,reference.ByteOffset,'bof')==0,'WPScan:CacheInvalid','Invalid waveform cache offset.');
        [values,count]=fread(file,reference.ArraySize,'*double');
        assert(count==prod(reference.ArraySize),'WPScan:CacheInvalid','Truncated packed waveform cache.');
        waveform=reference.Metadata;waveform.Vao=values;
    else
        data=load(reference.WaveformFile,'waveform');waveform=data.waveform;
    end
    assert(isfield(waveform,'Vao')&&isa(waveform.Vao,'double')&&all(isfinite(waveform.Vao),'all')&& ...
        size(waveform.Vao,1)==waveform.stats.N_total, ...
        'WPScan:CacheInvalid','Invalid prepared waveform. Run stopped with beam blanked.');
end
