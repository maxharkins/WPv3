function result=goToStagePath(app,stagePath,pathIdx,expectedGeneration)
% Tile coordinates contain XY only; the coordinator owns Z sequencing.
    validateattributes(stagePath,{'numeric'},{'2d','real','finite'});
    if size(stagePath,2)<2, error('WPStage:Path','Stage path must contain XY.'); end
    stage=wpRequireStage(app);
    if nargin>=4
        id=stage.moveTo(stagePath(pathIdx,1:2)+stage.ZeroOffset,expectedGeneration);
    else
        id=stage.moveTo(stagePath(pathIdx,1:2)+stage.ZeroOffset);
    end
    result=wpWaitForStageMove(app,id);
end
