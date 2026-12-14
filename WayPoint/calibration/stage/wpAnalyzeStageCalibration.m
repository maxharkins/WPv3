function fit = wpAnalyzeStageCalibration(samples,center,radius)
% Empirical stage -> feature image mapping. Does not calibrate laser playback.
% Row convention: deltaPixels = deltaStage_um * StageToImage_px_per_um.
    s=samples;offset=(s.Target_um-center)/radius;
    % Grid visits carry spatial calibration; center returns measure hysteresis.
    use=strcmp(s.Kind,'grid');
    if nnz(use)<6,error('WPCal:Data','At least six grid observations required.');end
    q=offset(use,:);p=s.Feature_px(use,:);t=s.Time_s(use);
    t0=mean(t);ts=max(max(t)-min(t),1);tau=(t-t0)/ts;
    affine=[ones(size(q,1),1),q,tau];
    cubic=[basis(q),tau];
    if rank(affine)<size(affine,2),error('WPCal:Rank','Grid does not support the affine/drift fit.');end
    hasCubic=nnz(use)>=20 && rank(cubic)==size(cubic,2);
    ba=affine\p;bc=[];
    if hasCubic,bc=cubic\p;end
    % Leave-one-grid-location-out prediction checks whether curvature generalizes.
    ea=zeros(size(p));ec=nan(size(p));
    for k=1:size(q,1)
        train=any(abs(q-q(k,:))>1e-9,2);
        ea(k,:)=p(k,:)-affine(k,:)*(affine(train,:)\p(train,:));
        if hasCubic,ec(k,:)=p(k,:)-cubic(k,:)*(cubic(train,:)\p(train,:));end
    end
    A=ba(2:3,:)/radius;
    if rcond(A)<1e-5,error('WPCal:Singular','Measured XY mapping is nearly singular. Check feature tracking.');end
    fit=struct('Center_um',center,'Radius_um',radius, ...
        'StageToImage_px_per_um',A,'ImageToStage_um_per_px',inv(A), ...
        'AffineCoefficients',ba,'CubicCoefficients',bc,'TimeOrigin_s',t0,'TimeScale_s',ts, ...
        'AffineCV_RMS_px',sqrt(mean(sum(ea.^2,2))), ...
        'CubicCV_RMS_px',sqrt(mean(sum(ec.^2,2))), ...
        'Drift_px_per_s',ba(4,:)/ts, ...
        'Scope','Stage-to-image only; no ablation-galvo calibration is applied.');
    allTau=(s.Time_s-t0)/ts;
    pred=[ones(height(s),1),offset,allTau]*ba;
    fit.Residual_um=(s.Feature_px-pred)/A;
    fit.Residuals=s;fit.Residuals.Residual_um=fit.Residual_um;
    labels=unique(s.Approach,'stable');summary=table();
    for k=1:numel(labels)
        idx=strcmp(s.Kind,'return') & strcmp(s.Approach,labels{k});
        if ~any(idx),continue;end
        v=fit.Residual_um(idx,:);
        row=table(labels(k),nnz(idx),mean(v,1),std(v,0,1), ...
            'VariableNames',{'Approach','N','MeanReturnError_um','ReturnSD_um'});
        summary=[summary;row]; %#ok<AGROW>
    end
    fit.Returns=summary;
    early=find(strcmp(s.Kind,'return'));late=find(strcmp(s.Kind,'return-late'));
    if numel(early)==numel(late)&&all(late==early+1)
        creep=(s.Feature_px(late,:)-s.Feature_px(early,:))/A;
        fit.Settling=table(s.Approach(early),s.Time_s(late)-s.Time_s(early),creep, ...
            'VariableNames',{'Approach','Elapsed_s','ImageEquivalentMotion_um'});
    end
    fit.AxisScale_px_per_um=vecnorm(A,2,2).';
    fit.AxisAngle_deg=acosd(max(-1,min(1,dot(A(1,:),A(2,:))/(norm(A(1,:))*norm(A(2,:))))));
    fit.CurvaturePreferred=fit.CubicCV_RMS_px<.8*fit.AffineCV_RMS_px;
end
function b=basis(q)
    x=q(:,1);y=q(:,2);b=[ones(size(x)),x,y,x.^2,x.*y,y.^2,x.^3,x.^2.*y,x.*y.^2,y.^3];
end
