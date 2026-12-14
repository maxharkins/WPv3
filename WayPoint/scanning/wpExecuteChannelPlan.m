function record = wpExecuteChannelPlan(plan,ops,cancelled,progress)
% Hardware-independent sequencer. Every exposure is bounded by blanking.
    record=struct('status','running','completedSegments',0,'completedStrokes',0,'tile',0,'layer',0,'stroke',0);
    resume=[];
    if isfield(ops,'resume'),resume=ops.resume;end
    if ~isempty(resume)
        record.completedSegments=resume.completedSegments;record.completedStrokes=resume.completedStrokes;
    end
    cleanup=onCleanup(@()ops.blank());
    ops.blank();
    contour=isfield(plan,'BlankBetweenSegments')&&plan.BlankBetweenSegments;
    try
        for t=1:numel(plan.Tiles)
            if ~isempty(resume)&&t<resume.tile,continue;end
            checkCancel(); ops.blank(); ops.moveXY(plan.Tiles(t).XY);
            record.tile=t;
            for z=1:numel(plan.Tiles(t).Z)
                if ~isempty(resume)&&t==resume.tile&&z<resume.layer,continue;end
                checkCancel(); ops.blank(); ops.moveZ(plan.Tiles(t).Z(z)); record.layer=z;
                if isfield(ops,'prepared')
                    layer=ops.prepared{t}{z};
                    paths=layer.waveforms;counts=layer.counts;
                else
                    [paths,counts]=wpChannelLayerPaths(plan.Tiles(t),z,contour);
                end
                for si=1:numel(paths)
                    if ~isempty(resume)&&t==resume.tile&&z==resume.layer&&si<=resume.stroke,continue;end
                    record.stroke=si;
                    checkCancel();
                    if contour,ops.blank();end
                    ops.assertXY(plan.Tiles(t).XY);
                    if isfield(ops,'activeWaveform'),ops.activeWaveform(t,z,si);end
                    if isfield(ops,'exposureRecord'),ops.exposureRecord(record);end
                    if isfield(ops,'checkpoint')&&~(isfield(ops,'checkpointAtHardware')&&ops.checkpointAtHardware)
                        ops.checkpoint('exposure_started',record);
                    end
                    ops.expose(paths{si});
                    ops.blank();record.completedSegments=record.completedSegments+counts(si);
                    record.completedStrokes=record.completedStrokes+1;
                    if isfield(ops,'checkpoint'),ops.checkpoint('exposure_completed',record);end
                    progress(record);
                end
            end
        end
        record.status='completed';
        if isfield(ops,'checkpoint'),ops.checkpoint('run_completed',record);end
        progress(record);
    catch ME
        ops.blank(); record.status='failed';
        if isfield(ops,'checkpoint')
            try,ops.checkpoint('run_failed',record);catch logError,warning('WPScan:JournalFailure','%s',logError.message);end
        end
        progress(record); rethrow(ME);
    end
    function checkCancel()
        if isfield(ops,'pause'),ops.blank();ops.pause();end
        if cancelled(), error('WPChannel:Cancelled','Channel ablation cancelled at a layer boundary.'); end
    end
end
