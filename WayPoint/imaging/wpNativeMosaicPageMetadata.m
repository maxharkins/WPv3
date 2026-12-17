function md=wpNativeMosaicPageMetadata(description,settings,base)
% ScanImage's own frame counters map saved channels/frames to configured Z.
% Native configured Z is provenance, not a measured position for each plane.
    series=settings.ZSeries_um;
    md=base;
    if numel(unique(series))==1
        zi=1; value=series(1);
    else
        frame=number(description,'frameNumberAcquisition');
        if ~isfinite(frame), frame=number(description,'frameNumbers'); end
        acquisition=number(description,'acquisitionNumbers');
        if strcmpi(settings.StackMode,'slow')
            assert(isfinite(acquisition),'WPMosaic:FrameMapping','Saved slow-Z page has no native acquisition counter.');
            % Each slow-Z slice is an acquisition; channels share these counters.
            index=mod(acquisition-1,numel(series)/settings.FramesPerSlice)*settings.FramesPerSlice+1;
        else
            assert(isfinite(frame),'WPMosaic:FrameMapping','Saved stack page has no native frame counter.');
            index=mod(frame-1,settings.FramesPerVolumeWithFlyback)+1;
            if index>numel(series)
                md.z_index=0; md.z_um=NaN; md.xyz_um(3)=NaN;
                md.z_verified_by_readback=false;
                md.z_position_source='Native ScanImage flyback frame; no imaging Z assigned';
                return;
            end
        end
        assert(index==fix(index) && index>=1 && index<=numel(series), ...
            'WPMosaic:FrameMapping','Cannot map native TIFF counters to configured Z.');
        value=series(index);
        levels=unique(series,'stable'); zi=find(abs(levels-value)<1e-8,1);
    end
    md.z_index=zi; md.z_um=value; md.xyz_um=[base.xyz_um(1:2) value];
    md.requested_xyz_um=[base.requested_xyz_um(1:2) value];
    md.z_verified_by_readback=false;
    md.z_position_source='Native ScanImage configured Z series; no per-plane readback';
    md.position_verified=false;
end
function value=number(description,name)
    token=regexp(description,[name '["\s]*[:=]\s*(\d+)'],'tokens','once');
    value=NaN; if ~isempty(token), value=str2double(token{1}); end
end
