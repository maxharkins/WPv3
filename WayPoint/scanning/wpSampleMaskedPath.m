function waveform=wpSampleMaskedPath(xy,laserOn,spacing_um,period_s,options)
% One clock grid for a polyline and its categorical, per-edge beam mask.
% Positive BeamLead_s advances the command. Delay is quantized to the output
% clock; EffectiveBeamLead_s reports the implemented compensation.
    arguments
        xy (:,2) double {mustBeReal,mustBeFinite}
        laserOn
        spacing_um (1,1) double {mustBePositive,mustBeFinite}
        period_s (1,1) double {mustBePositive,mustBeFinite}
        options.BeamLead_s (1,1) double {mustBeNonnegative,mustBeFinite} = 0
        options.Settle_s (1,1) double {mustBeNonnegative,mustBeFinite} = .002
    end
    if size(xy,1)<2 || ~(isnumeric(laserOn)||islogical(laserOn)) || ...
            ~isreal(laserOn) || ~isvector(laserOn) || ...
            numel(laserOn)~=size(xy,1)-1 || ...
            any(~isfinite(laserOn(:))) || any(laserOn(:)~=0 & laserOn(:)~=1)
        error('WPScan:Segments','Supply one finite binary beam state per path edge.');
    end
    lengths=vecnorm(diff(xy),2,2);
    keep=lengths>0;
    starts=xy(1:end-1,:); ends=xy(2:end,:);
    starts=starts(keep,:); ends=ends(keep,:);
    lengths=lengths(keep); laserOn=logical(laserOn(:)); laserOn=laserOn(keep);
    if isempty(lengths), error('WPScan:Empty','Path has no length.'); end
    edges=[0;cumsum(lengths)]; total=edges(end);
    n=max(2,ceil(total/spacing_um)); step=total/n;
    s=((0:n-1)'+.5)*step;
    bins=discretize(s,edges);
    fraction=(s-edges(bins))./lengths(bins);
    sampledXY=starts(bins,:)+(ends(bins,:)-starts(bins,:)).*fraction;
    % Mark every sample interval that intersects a dark edge. This preserves
    % jumps shorter than one sample instead of losing them during resampling.
    mask=laserOn(bins);
    dark=find(~laserOn);
    for k=reshape(dark,1,[])
        first=max(1,floor(edges(k)/step)+1);
        last=min(n,ceil(edges(k+1)/step));
        mask(first:last)=false;
    end
    leadSamples=round(options.BeamLead_s/period_s);
    holdSamples=max(1,ceil(options.Settle_s/period_s));
    nLead=holdSamples+leadSamples;
    nTail=holdSamples;
    sampledXY=[repmat(xy(1,:),nLead,1);sampledXY;repmat(xy(end,:),nTail,1)];
    mask=[false(nLead,1);mask;false(nTail,1)];
    mask=[mask(leadSamples+1:end);false(leadSamples,1)];
    waveform=struct('XY_um',sampledXY,'LaserOn',mask,'Fs_Hz',1/period_s, ...
        'TotalLength_um',total,'SpacingEffective_um',step, ...
        'RequestedBeamLead_s',options.BeamLead_s, ...
        'EffectiveBeamLead_s',leadSamples*period_s);
end
