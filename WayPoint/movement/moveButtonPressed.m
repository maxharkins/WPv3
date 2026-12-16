function id=moveButtonPressed(app,direction,magnitude)
    wpAssertManualMotionAllowed(app);
    validateattributes(magnitude,{'numeric'},{'scalar','real','finite','positive'});
    id='';
    switch direction
        case 'up', moveZaxis_fast(app.hSI,-magnitude,'Type','relative','QueryBefore',true,'QueryAfter',true);
        case 'down', moveZaxis_fast(app.hSI,magnitude,'Type','relative','QueryBefore',true,'QueryAfter',true);
        case {'left','right','backward','forward'}
            directions=struct('left',[-1 0],'right',[1 0],'backward',[0 -1],'forward',[0 1]);
            stage=wpRequireStage(app); id=stage.moveBy(magnitude*directions.(direction));
        otherwise, error('WPStage:Direction','Unknown movement direction.');
    end
end
