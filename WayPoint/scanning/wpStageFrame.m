function frame=wpStageFrame(stage)
    frame=struct('SessionID',stage.SessionID,'ReferenceID',stage.CoordinateReferenceID, ...
        'ZeroOffset',stage.ZeroOffset,'SettingsRevision',stage.SettingsRevision);
end
