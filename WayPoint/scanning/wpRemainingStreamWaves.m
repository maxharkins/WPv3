function [remaining,indices]=wpRemainingStreamWaves(waves,generated)
% Resume from the last generated sample, not by repeating an exposed layer.
    lengths=cellfun(@(w)w.N_beam,waves); ends=cumsum(lengths);
    indices=find(ends>generated); remaining=waves(indices);
    if isempty(indices), return; end
    consumed=generated-sum(lengths(1:indices(1)-1));
    if consumed<=0, return; end
    w=remaining{1}; source=(consumed+1):w.N_beam;
    xy=w.XY_V(min(source,w.N_total),:); beam=w.Beam_V(source);
    % Pause may have returned the galvos to ScanImage ownership. Reposition
    % at the first remaining sample with the calibrated beam OFF before resume.
    hold=max(2,ceil(.002*w.Fs_Hz)); off=w.Beam_V(end);
    w.XY_V=[repmat(xy(1,:),hold,1);xy];
    w.Beam_V=[repmat(off,hold,1);beam(:)];
    w.N_total=size(w.XY_V,1); w.N_beam=numel(w.Beam_V);
    w.LaserOn=[false(hold,1);reshape(w.LaserOn(source),[],1)];
    w.duration_s=w.N_beam/w.Fs_Hz; remaining{1}=w;
end
