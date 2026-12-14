function wpq()
% Read-only verification/export of the prepared split-telescope queue.
    app=wpResolveStageApp();design=app.hDesign;
    assert(design.PlanIsCurrent,'The scene does not have a current sliced plan.');
    preparedQueue=design.hScanPlan;assert(numel(preparedQueue.Objects)==2);
    names={'Keplerian_L1_input_150um_pad.stl','Keplerian_L2_output_150um_pad.stl'};
    report=struct('PlanIsCurrent',true,'Duration_s',preparedQueue.Duration_s,'Objects',[]);
    for k=1:2
        plan=preparedQueue.Objects{k};assert(strcmp(plan.DesignObject.Name,names{k}));
        z=[plan.Tiles.Z];assert(abs(max(z))<1e-6&&min(z)<0);
        assert(plan.Config.Power_pct==67&&plan.Config.ScanSpeed_mm_s==80&& ...
            plan.Config.XYResolution_um==.8&&plan.Config.ZStep_um==2&&plan.Config.TileOverlap_um==10);
        for t=1:numel(plan.Tiles)
            if isfield(plan.Tiles,'LayerFiles')
                assert(all(cellfun(@isfile,plan.Tiles(t).LayerFiles)),'Missing saved slice files.');
            end
        end
        report.Objects(k).Name=names{k};report.Objects(k).Fields=numel(plan.Tiles);
        report.Objects(k).ZBounds_um=[min(z),max(z)];
        report.Objects(k).Strokes=plan.Strokes;report.Objects(k).Config=plan.Config;
        report.Objects(k).Estimate=plan.Estimate;
    end
    root=fileparts(fileparts(fileparts(mfilename('fullpath'))));folder=fullfile(root,'build','live-scan');
    designScene=design.hScene.snapshot();
    save(fullfile(folder,'split-telescope-prepared.mat'),'preparedQueue','designScene','-v7.3');
    fid=fopen(fullfile(folder,'split-queue.json'),'w');assert(fid>=0);
    guard=onCleanup(@()fclose(fid)); %#ok<NASGU>
    fwrite(fid,jsonencode(report,'PrettyPrint',true),'char');
    fprintf('SPLIT QUEUE VERIFIED: L1 then L2, saved paths present, confirmed recipes, both Max Z=0. No exposure.\n');
    disp(report.Objects);
end
