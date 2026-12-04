function wpResumeNativeMosaicSlice(stack,si)
% Resume native slow-Z outside the hardware callback, without retaining its
% nested workspace. Only public StackManager/Scan2D methods are used.
    if ~si.active,return;end
    wpMosaicHardwareTrace('native_resume_enter',struct('volumesDone',double(stack.volumesDone),'slicesDone',double(stack.slicesDone)));
    index=mod(double(stack.slicesDone)*double(stack.framesPerSlice),numel(stack.hZs.points))+1;
    nextZ=stack.hZs.subset(index);
    if ~isempty(stack.enablePMTZs)
        points=nextZ.transform(si.hCoordinateSystems.hCSSampleRelative);
        for k=1:nextZ.numPoints
            if any(abs(stack.enablePMTZs-points.points(k,3))<1e-6)
                si.hPmts.powersOn=ones(size(si.hPmts.powersOn));
            elseif any(si.hPmts.powersOn)
                si.hPmts.powersOn=zeros(size(si.hPmts.powersOn));
            end
        end
    end
    actuator=char(stack.stackActuator);
    if strcmpi(actuator,'motor')||(strcmpi(actuator,'fastZ')&&~si.hFastZ.outputActive)
        wpMosaicHardwareTrace('native_focus_begin');
        stack.setFocusPosition(nextZ,stack.stackActuator); % Fixed-Z guard remains in force.
        wpMosaicHardwareTrace('native_focus_end');
    end
    delays=stack.timeBetweenSlices_s;
    if ~isempty(delays)
        delay=delays(min(stack.getCurrentSliceIndex(),numel(delays)));
        if delay>0,pause(delay);end
    end
    wpMosaicHardwareTrace('native_update_AO_begin');
    stack.updateStackData(nextZ);
    wpMosaicHardwareTrace('native_update_AO_end');
    wpMosaicHardwareTrace('position_snapshot_begin');
    wpMosaicContinuation('snapshot',stack); % Measured metadata before trigger, outside DAQ callback.
    wpMosaicHardwareTrace('position_snapshot_end');
    if stack.closeShutterBetweenSlices
        wpMosaicHardwareTrace('native_shutter_open_begin');
        si.hScan2D.startShuttersTransition(true);
        wpMosaicHardwareTrace('native_shutter_wait_begin');
        si.hScan2D.waitShuttersTransitionComplete();
        wpMosaicHardwareTrace('native_shutter_wait_return');
    end
    if si.active
        wpMosaicHardwareTrace('software_trigger_begin');
        si.hScan2D.trigIssueSoftwareAcq();
        wpMosaicHardwareTrace('software_trigger_return');
    end
    wpMosaicHardwareTrace('native_resume_return');
end
