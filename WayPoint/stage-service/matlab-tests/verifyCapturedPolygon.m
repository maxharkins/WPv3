function verifyCapturedPolygon(captureFile)
% Rebuild instrument geometry only; never connects to hardware.
    data=load(captureFile,'capture');old=data.capture.plan;
    scene=WPDesignScene;
    scene.addPolygon(old.DesignObject.Polygon.Vertices,old.DesignObject.ZRange,'Captured polygon');
    scene.setPolygonFill(1,true);
    corrected=wpBuildDesignContourPlan(scene,1,old.Config);
    assert(numel(old.Tiles)==numel(corrected.Tiles));
    oldCounts=[];newCounts=[];checked=0;
    for t=1:numel(corrected.Tiles)
        tile=corrected.Tiles(t);before=old.Tiles(t);
        assert(norm(tile.XY-before.XY)<1e-8&&isequal(tile.Z,before.Z),'Stage or Z locations changed');
        region=polybuffer(translate(scene.Objects{1}.Polygon,-tile.XY),2e-7);
        for z=1:numel(tile.Z)
            original=sortrows(before.Segments{z});current=sortrows(tile.Segments{z});
            assert(isequal(size(original),size(current))&&max(abs(original-current),[],'all')<1e-7,'Raster coverage changed');
            oldCounts(end+1)=numel(before.StrokePaths{z});newCounts(end+1)=numel(tile.StrokePaths{z}); %#ok<AGROW>
            visited=zeros(0,4);
            for k=1:numel(tile.StrokePaths{z})
                path=tile.StrokePaths{z}{k};
                [~,outside]=intersect(region,path);
                assert(~any(vecnorm(diff(outside),2,2)>1e-7),'Exposure leaves captured polygon');
                raster=[path(1:2:end,:) path(2:2:end,:)];
                reverse=raster(:,1)>raster(:,3);raster(reverse,:)=raster(reverse,[3 4 1 2]);
                visited=[visited;raster]; %#ok<AGROW>
                checked=checked+size(path,1)-1;
            end
            visited=sortrows(visited);
            assert(isequal(size(visited),size(current))&&max(abs(visited-current),[],'all')<1e-7,'Raster rows omitted or duplicated');
        end
    end
    report=struct('OldStrokesPerLayer',oldCounts,'NewStrokesPerLayer',newCounts, ...
        'CheckedPathEdges',checked,'OldTotalStrokes',old.Strokes,'NewTotalStrokes',corrected.Strokes);
    outputDir=fileparts(captureFile);
    save(fullfile(outputDir,'polygon-raster-verified.mat'),'corrected','report','-v7.3');
    fig=figure('Visible','off');cleanup=onCleanup(@()close(fig));tiledlayout(fig,1,2);
    for version=1:2
        ax=nexttile;hold(ax,'on');
        if version==1,plan=old;label='Captured plan';else,plan=corrected;label='Corrected plan';end
        paths=plan.Tiles(1).StrokePaths{1};
        for k=1:numel(paths)
            p=paths{k};plot(ax,p(:,1),p(:,2));
            plot(ax,p(1,1),p(1,2),'go');plot(ax,p(end,1),p(end,2),'rx');
        end
        axis(ax,'equal');title(ax,sprintf('%s: %d strokes',label,numel(paths)));
    end
    exportgraphics(fig,fullfile(outputDir,'polygon-raster-comparison.png'),'Resolution',140);
    disp(report);
    disp('PASS: all Z planes, no exterior exposure, no omitted or duplicated raster rows');
end
