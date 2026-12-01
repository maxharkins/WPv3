function testStageReadbackTarget()
% No controller/serial/TCP access. Use a cached fake client only.
    app=StageTestApp(); guard=onCleanup(@()delete(app));
    client=MosaicMemoryStageClient(); setappdata(app.UIFigure,'WPStageClient',client);
    client.Latest.config=struct('resolution_um',1);
    planned=[-7682.4 -17191.2];
    client.Latest.reported_xy_um=[-7680 -17191];
    assert(isequal(wpStageReadbackTarget(planned,client.Latest),[-7682;-17191]));
    wpAssertStageAt(app,planned); % 2 um from rounded target is permitted.
    for xy={[-7682.5 -17191.5],[7682.5 17191.5]}
        target=wpStageReadbackTarget(xy{1},client.Latest);
        assert(isequal(target,sign(xy{1}(:)).*[7683;17192]));
    end
    % A genuine excess, wrong tile, or invalid readback still aborts.
    for actual={[-7679.999 -17191],[-8000 -17191],[NaN -17191]}
        client.Latest.reported_xy_um=actual{1};
        failed=false;
        try, wpAssertStageAt(app,planned);
        catch err
            failed=strcmp(err.identifier,'WPStage:PositionChanged');
            if all(isfinite(actual{1})), assert(contains(err.message,'controller target=')); end
        end
        assert(failed,'Invalid position authorized acquisition');
    end
    client.Latest.config.resolution_um=.1;
    target=wpStageReadbackTarget([-7682.44 -17191.23],client.Latest);
    assert(max(abs(target-[-7682.4;-17191.2]))<1e-9);
    % No mutation of planned stage centers or tile-local beam coordinates.
    assert(isequal(planned,[-7682.4 -17191.2]));
    fprintf('PASS: resolution-aligned XY guard, exact 2 um boundary, actual drift rejection\n');
end
