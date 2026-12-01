function record = wpExecuteChannelPlan(plan,ops,cancelled,progress)
% Hardware-independent sequencer. Every exposure is bounded by blanking.
    record=struct('status','running','completedSegments',0,'completedStrokes',0,'tile',0,'layer',0);
    cleanup=onCleanup(@()ops.blank());
    ops.blank();
    try
        for t=1:numel(plan.Tiles)
            checkCancel(); ops.blank(); ops.moveXY(plan.Tiles(t).XY);
            record.tile=t;
            for z=1:numel(plan.Tiles(t).Z)
                checkCancel(); ops.blank(); ops.moveZ(plan.Tiles(t).Z(z)); record.layer=z;
                segments=plan.Tiles(t).Segments{z};
                if isfield(plan,'BlankBetweenSegments')&&plan.BlankBetweenSegments
                    if isfield(plan.Tiles,'StrokePaths')
                        paths=plan.Tiles(t).StrokePaths{z};counts=plan.Tiles(t).StrokeEdges{z};
                    else
                        paths=arrayfun(@(si)[segments(si,1:2);segments(si,3:4)],1:size(segments,1),'UniformOutput',false);
                        counts=ones(1,numel(paths));
                    end
                    for si=1:numel(paths)
                        checkCancel();ops.blank();ops.assertXY(plan.Tiles(t).XY);
                        ops.expose(paths{si});
                        ops.blank();record.completedSegments=record.completedSegments+counts(si);
                        record.completedStrokes=record.completedStrokes+1;
                        progress(record);
                    end
                    continue;
                end
                % Play the entire layer as one continuous serpentine waveform.
                % The convex slice keeps connectors between sweeps inside it.
                count=size(segments,1);
                path=zeros(2*count,2);
                path(1:2:end,:)=segments(:,1:2);
                path(2:2:end,:)=segments(:,3:4);
                even=2:2:count;
                path(2*even-1,:)=segments(even,3:4);
                path(2*even,:)=segments(even,1:2);
                checkCancel(); ops.assertXY(plan.Tiles(t).XY);
                ops.expose(path);
                ops.blank(); record.completedSegments=record.completedSegments+count;
                record.completedStrokes=record.completedStrokes+1;
                progress(record);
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
