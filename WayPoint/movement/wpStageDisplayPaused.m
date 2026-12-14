function tf=wpStageDisplayPaused(app)
% Temporary crash mitigation: suspend optional XY display work during scans.
% The stage client, move confirmation, and telemetry freshness checks remain active.
    tf=isequal(getappdata(app.UIFigure,'WPStageScanActive'),true);
    if tf,return;end
    if isprop(app,'hSI') && isobject(app.hSI) && isscalar(app.hSI) && isvalid(app.hSI) && isprop(app.hSI,'acqState')
        tf=~strcmpi(app.hSI.acqState,'idle');
    end
end
