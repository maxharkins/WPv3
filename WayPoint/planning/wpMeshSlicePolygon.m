function [ring,repaired]=wpMeshSlicePolygon(xy)
% Detect MATLAB's geometry repair without emitting one stack trace per ring.
% Restore the caller's warning state even if polygon construction fails.
    id='MATLAB:polyshape:repairedBySimplify';
    state=warning('query',id);
    guard=onCleanup(@()warning(state));
    warning('error',id);
    repaired=false;
    try
        ring=polyshape(xy(:,1),xy(:,2),'Simplify',true);
    catch err
        if ~strcmp(err.identifier,id),rethrow(err);end
        repaired=true;
        warning('off',id);
        ring=polyshape(xy(:,1),xy(:,2),'Simplify',true);
    end
end
