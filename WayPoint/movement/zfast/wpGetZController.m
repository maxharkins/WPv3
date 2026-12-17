function z=wpGetZController(app)
% One Z coordinator per WayPoint window; no separate port or position cache.
    key='WPZController'; z=[];
    if isappdata(app.UIFigure,key), z=getappdata(app.UIFigure,key); end
    motor=app.hSI.hMotors.hMotorXYZ{3};
    if isempty(z) || ~isvalid(z) || ~isequal(z.Motor,motor)
        z=WPZController(app.hSI); setappdata(app.UIFigure,key,z);
    end
end
