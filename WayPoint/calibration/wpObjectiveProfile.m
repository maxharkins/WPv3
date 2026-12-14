function [profile,profiles] = wpObjectiveProfile(id)
% Shared objective selection; empty coefficient means uncalibrated.
    profiles=jsondecode(fileread(fullfile(fileparts(mfilename('fullpath')),'objectives','objective-profiles.json')));
    preferences=struct;
    if ispref('WayPoint'),preferences=getpref('WayPoint');end
    for k=1:numel(profiles)
        key=matlab.lang.makeValidName(['AblationMinZoom_' profiles(k).Id]);
        value=1;if isfield(preferences,key),value=preferences.(key);end
        validateattributes(value,{'numeric'},{'scalar','real','finite','>=',1});
        profiles(k).AblationMinZoom=value;
    end
    if nargin<1
        id='olympus-20x-095w';
        if isfield(preferences,'ObjectiveId'),id=preferences.ObjectiveId;end
    end
    index=find(strcmp({profiles.Id},id),1);
    if isempty(index),error('WPOptics:Objective','Unknown objective: %s',id);end
    profile=profiles(index);
end
