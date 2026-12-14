function [xy,Fs,duration]=wpSampleVariableSpeedPath(points,speeds,spacing)
% Fixed-clock samples from piecewise constant commanded edge velocities.
    validateattributes(speeds,{'numeric'},{'column','finite','positive','numel',size(points,1)-1});
    lengths=vecnorm(diff(points),2,2);keep=lengths>0;
    starts=points(1:end-1,:);ends=points(2:end,:);
    starts=starts(keep,:);ends=ends(keep,:);speeds=speeds(keep);lengths=lengths(keep);
    assert(~isempty(lengths),'WPScan:Empty','Path has no length.');
    dt=lengths./(1000*speeds);
    edges=[0;cumsum(dt)];keep=diff(edges)>0;
    starts=starts(keep,:);ends=ends(keep,:);speeds=speeds(keep);
    edges=edges([true;keep]);dt=diff(edges);duration=edges(end);
    % Preserve machining sampling; connectors use fewer samples at the same clock.
    Fs=1000*min(speeds)/spacing;
    n=max(2,ceil(duration*Fs));
    requestedDuration=duration;
    if duration*Fs<2
        % Two interpolation samples must not force an extreme DAQ clock.
        duration=n/Fs;
    else
        Fs=n/duration;
    end
    t=((0:n-1)'+.5)/n*requestedDuration;
    bins=discretize(t,edges);fraction=(t-edges(bins))./dt(bins);
    xy=starts(bins,:)+(ends(bins,:)-starts(bins,:)).*fraction;
end

