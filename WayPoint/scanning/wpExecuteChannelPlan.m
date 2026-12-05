function record = wpExecuteChannelPlan(plan,ops,cancelled,progress)
% Hardware-independent sequencer. Every exposure is bounded by blanking.
    record=struct('status','running','completedSegments',0,'completedStrokes',0,'tile',0,'layer',0);
    cleanup=onCleanup(@()ops.blank());
    ops.blank();
    contour=isfield(plan,'BlankBetweenSegments')&&plan.BlankBetweenSegments;
    try
        for t=1:numel(plan.Tiles)
            checkCancel(); ops.blank(); ops.moveXY(plan.Tiles(t).XY);
            record.tile=t;
            for z=1:numel(plan.Tiles(t).Z)
                checkCancel(); ops.blank(); ops.moveZ(plan.Tiles(t).Z(z)); record.layer=z;
                if isfield(ops,'prepared')
                    layer=ops.prepared{t}{z};
                    paths=layer.waveforms;counts=layer.counts;
                else
                    [paths,counts]=wpChannelLayerPaths(plan.Tiles(t),z,contour);
                end
                for si=1:numel(paths)
                    checkCancel();
                    if contour,ops.blank();end
                    ops.assertXY(plan.Tiles(t).XY);
                    if isfield(ops,'activeWaveform'),ops.activeWaveform(t,z,si);end
                    ops.expose(paths{si});
                    ops.blank();record.completedSegments=record.completedSegments+counts(si);
                    record.completedStrokes=record.completedStrokes+1;
                    progress(record);
                end
            end
        end
        record.status='completed'; progress(record);
    catch ME
        ops.blank(); record.status='failed'; progress(record); rethrow(ME);
    end
    function checkCancel()
        if isfield(ops,'pause'),ops.blank();ops.pause();end
        if cancelled(), error('WPChannel:Cancelled','Channel ablation cancelled at a layer boundary.'); end
    end
end
