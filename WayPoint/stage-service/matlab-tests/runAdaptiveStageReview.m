function runAdaptiveStageReview()
% Offline comparison using the repository's sinusoid STL and zoom calibration.
    mesh=stlread(fullfile(pwd,'designs','sinusoid-strip.stl'));
    fov=zoom2microns(5); offset=[-8382 -18648];
    app=AdaptiveStageTestApp();
    app.Settings=struct('FOVSize_um',fov,'BeamWaistDiameter_um',.8,'QuantFactorZ_um',100);
    app.hMask=struct('Position',[offset 0],'hTri',struct('BasePoints',mesh.Points,'ConnectivityList',mesh.ConnectivityList));
    app.hStage=struct('Position',[offset 0]); app.Tile_Overlap_Edit_Field=struct('Value',0);
    app.aPath=Path();
    old=getStagePath([],mesh.Points,fov,'ablation');
    app.aPath.Coordinates=old+[offset 0];
    stack=Stacks(); stack.StagePath=app.aPath.Coordinates;
    stack.isMeshScan=true; stack.MeshEdgeLayers=struct('z',0);
    tic; wpBuildMeshScanPaths(stack,app); seconds=toc;
    newer=stack.StagePath(:,1:2)-offset;
    fprintf('SINUSOID: %d rectangular stops -> %d adaptive stops; total build %.3f s; FOV %.3f um\n', ...
        size(old,1),size(newer,1),seconds,fov);
    fig=figure('Visible','off','Position',[100 100 1400 650]); guard=onCleanup(@()close(fig));
    tiledlayout(fig,2,1,'TileSpacing','compact');
    for k=1:2
        nexttile; hold on;
        for z=1:numel(stack.MeshEdgeLayers)
            for c=1:numel(stack.MeshEdgeLayers(z).contours)
                xy=stack.MeshEdgeLayers(z).contours{c};
                fill(xy(:,1),xy(:,2),[1 .65 .65],'EdgeColor','none');
            end
        end
        if k==1, centers=old(:,1:2); label='Existing rectangular stage grid';
        else, centers=newer; label='Adaptive ablation fields'; end
        for j=1:size(centers,1)
            rectangle('Position',[centers(j,:)-fov/2 fov fov],'EdgeColor',[.3 .45 .7]);
            text(centers(j,1),centers(j,2),num2str(j),'FontSize',8);
        end
        plot(centers(:,1),centers(:,2),'k.-','LineWidth',1);
        title(sprintf('%s: %d stops',label,size(centers,1)));
        axis equal; grid on; xlabel('Mask-local X (um)'); ylabel('Y (um)');
    end
    output=fullfile(pwd,'build');
    if ~isfolder(output), mkdir(output); end
    exportgraphics(fig,fullfile(output,'adaptive-stage-preview.png'),'Resolution',130);
end
