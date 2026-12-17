function id=moveButtonPressed(app,direction,magnitude)
    wpAssertManualMotionAllowed(app);
    validateattributes(magnitude,{'numeric'},{'scalar','real','finite','positive'});
    id='';
    switch direction
        case 'up', jogZ(app,-magnitude);
        case 'down', jogZ(app,magnitude);
        case {'left','right','backward','forward'}
            directions=struct('left',[-1 0],'right',[1 0],'backward',[0 -1],'forward',[0 1]);
            stage=wpRequireStage(app); id=stage.moveBy(magnitude*directions.(direction));
        otherwise, error('WPStage:Direction','Unknown movement direction.');
    end
end

function jogZ(app,delta)
    app.isCancelled=false;
    z=wpGetZController(app);
    moveZaxis_fast(app.hSI,delta,'Type','relative','Blocking',false, ...
        'Controller',z,'ServiceFcn',@service,'Timeout',z.Timeout_s);
    function service()
        app.Stage.service(); drawnow;
        if ~isvalid(app) || ~isgraphics(app.UIFigure) || app.isCancelled
            error('WPStage:Cancelled','Z jog cancelled.');
        end
    end
end
