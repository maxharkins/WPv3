function z = sceneObjectZReferences(object)
% Increasing Z is deeper, matching scan execution order.
    if ismember(object.Kind,{'circle','polygon'})
        bounds = object.ZRange;
    elseif strcmp(object.Kind,'image')
        bounds = object.XYZ(3);
    else
        bounds = object.Points(:,3);
    end
    z = [min(bounds) (min(bounds)+max(bounds))/2 max(bounds)];
end
