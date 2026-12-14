function wpValidateAblationPaths(paths)
% Reject previously prepared/imported legacy paths outside the chosen cutoff.
% Runs before motion; paths are nested cells of tile-local micron coordinates.
    profile=wpObjectiveProfile();
    if profile.AblationMinZoom<=1,return;end
    half=zoom2microns(profile.AblationMinZoom)/2;
    check(paths);
    function check(value)
        if iscell(value)
            for k=1:numel(value),check(value{k});end
        elseif isnumeric(value)&&~isempty(value)
            xy=value(:,1:2);
            if any(abs(xy(:))>half+1e-8)
                error('WPOptics:AblationField', ...
                    'A path exceeds the %s minimum-zoom-%g ablation field. Rebuild the paths with the current objective and cutoff.', ...
                    profile.Name,profile.AblationMinZoom);
            end
        end
    end
end
