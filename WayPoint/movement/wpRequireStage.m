function stage=wpRequireStage(app)
% Physical XY state is owned only by VirtualStage, never by scene graphics.
    stage=app.Stage;
    if ~isa(stage,'VirtualStage') || ~isvalid(stage)
        error('WPStage:Unavailable','Connect the XY stage before moving or scanning.');
    end
end
