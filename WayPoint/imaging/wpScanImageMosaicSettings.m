function settings=wpScanImageMosaicSettings(si)
% Read native acquisition configuration without writing image/stack settings.
    stack=si.hStackManager;
    settings=struct('StackEnabled',logical(stack.enable),'ZSeries_um',[], ...
        'FramesPerSlice',1,'StackMode','none','NumVolumes',1,'Powers',si.hBeams.powers, ...
        'Channels',si.hChannels.channelSave);
    if stack.enable
        settings.FramesPerSlice=double(stack.framesPerSlice);
        settings.StackMode=char(stack.stackMode);
        settings.NumVolumes=double(stack.numVolumes);
        if isobject(stack) && isprop(stack,'hZs') && ~isempty(stack.hZs)
            points=stack.hZs(1).transform(si.hCoordinateSystems.hCSSampleRelative);
            settings.ZSeries_um=reshape(points.points(:,3),1,[]);
        else
            settings.ZSeries_um=reshape(stack.zs,1,[]);
        end
    else
        position=si.hMotors.samplePosition;
        settings.ZSeries_um=double(position(3));
    end
    settings.FramesPerVolumeWithFlyback=numel(settings.ZSeries_um);
    if stack.enable && isobject(stack) && isprop(stack,'numFramesPerVolumeWithFlyback')
        settings.FramesPerVolumeWithFlyback=double(stack.numFramesPerVolumeWithFlyback);
    end
    validateattributes(settings.ZSeries_um,{'numeric'},{'vector','nonempty','real','finite'});
    validateattributes(settings.FramesPerSlice,{'numeric'},{'scalar','integer','positive','finite'});
    validateattributes(settings.NumVolumes,{'numeric'},{'scalar','positive','integer','finite'});
end
