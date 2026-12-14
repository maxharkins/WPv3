function [downstream_mW, objective_mW] = wpPowerAtPercent(state, percent, objectiveId)
% Shared response followed by the selected objective's transmission.
    validateattributes(percent,{'numeric'},{'real','finite','>=',0,'<=',100});
    c=state.Response;
    downstream_mW=1000*(c.A.*sin(c.omega.*percent+c.phi).^2+c.D);
    objective_mW=NaN(size(downstream_mW));
    idx=find(strcmp({state.Transmissions.ObjectiveId},objectiveId),1);
    if ~isempty(idx)
        objective_mW=downstream_mW*state.Transmissions(idx).Transmission;
    end
end
