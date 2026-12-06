function testDesignWorkspace()
% Hardware-free geometry, file roundtrip, ingestion, UI and planner handoff.
    scene=WPDesignScene;
    index=scene.addChannel([0 0 100],[100 0 120],20);assert(index==1);
    [v,f]=scene.mesh(1);assert(size(v,2)==3&&all(f(:)<=size(v,1)));
    assert(isempty(scene.section(1,200))&&~isempty(scene.section(1,110)));
    original=scene.Objects{1};scene.transform(1,[10 -20 3],[2 2 2],90);
    assert(abs(scene.Objects{1}.Diameter-40)<1e-9);
    assert(abs(norm(diff(scene.Objects{1}.Points))-2*norm(diff(original.Points)))<1e-8);
    before=scene.snapshot();
    expect(@()scene.transform(1,[0 0 0],[2 1 1],0),'WPDesign:Scale');
    assert(isequal(scene.Objects,before.Objects),'Rejected scale changed the scene');
    scene.addPolygon([0 0;50 0;50 50;30 50;30 20;0 20],[90 130],'Concave');
    assert(strcmp(scene.Objects{2}.Name,'Concave'));
    [v,f]=scene.mesh(2);t=triangulation(f,v);assert(isempty(freeBoundary(t)),'Extrusion is not closed');
    assert(~isempty(scene.section(2,100))&&isempty(scene.section(2,140)));
    scene.transform(2,[5 7 3],[2 1 1.5],30);assert(isequal(scene.Objects{2}.ZRange,[83 143]));
    scene.addMesh([0 0 0;10 0 0;0 10 0;0 0 10],[1 3 2;1 2 4;2 3 4;3 1 4],'Tetrahedron');
    assert(~isempty(scene.section(3,5)));
    scene.addTile(uint16(ones(8)*50),[10 20 100],[80 80],'first');
    scene.addTile(uint16(ones(8)*80),[10 20 105],[80 80],'first');
    assert(numel(scene.Tiles)==1&&scene.Tiles{1}.XYZ(3)==105);
    scene.ViewZ=105;designScene=scene.snapshot();file=[tempname '.mat'];save(file,'designScene');guard=onCleanup(@()remove(file));
    data=load(file);copy=WPDesignScene;copy.restore(data.designScene);
    assert(numel(copy.Objects)==3&&copy.ViewZ==105&&isequal(copy.Tiles,scene.Tiles));
    assert(max(abs(copy.Objects{2}.Polygon.Vertices-scene.Objects{2}.Polygon.Vertices),[],'all')<1e-8);
    holes=WPDesignScene;holes.addPolygon([0 0;20 0;20 20;0 20;NaN NaN;5 5;5 15;15 15;15 5],[0 10],'Ring');
    holeCopy=WPDesignScene;holeCopy.restore(holes.snapshot());assert(abs(area(holeCopy.Objects{1}.Polygon)-300)<1e-8);
    saved=copy.snapshot();bad=saved;bad.Version=2;expect(@()copy.restore(bad),'WPDesign:Scene');assert(copy.Revision==1);
    svg=[tempname '.svg'];svgGuard=onCleanup(@()remove(svg));
    write(svg,'<svg xmlns="http://www.w3.org/2000/svg"><path d="M0 0 h10 v10 h-10 z"/><polygon points="20,0 30,0 30,10 20,10"/></svg>');
    outlines=wpReadDesignSVG(svg);assert(numel(outlines)==2&&isequal(outlines{1},[0 0;10 0;10 10;0 10]));
    write(svg,'<svg><path d="M0 0 C1 1 2 2 3 3 Z"/></svg>');expect(@()wpReadDesignSVG(svg),'WPDesign:SVG');
    write(svg,'<svg><g transform="translate(1 2)"><rect width="10" height="10"/></g></svg>');expect(@()wpReadDesignSVG(svg),'WPDesign:SVG');
    write(svg,'<svg><path d="M0 0L10 0L10 10"/></svg>');expect(@()wpReadDesignSVG(svg),'WPDesign:SVG');
    win=wpOpenDesignWorkspace([]);windowGuard=onCleanup(@()deleteIfValid(win));
    uiScene=getappdata(win,'Scene');uiScene.restore(scene.snapshot());refresh=getappdata(win,'Refresh');refresh();
    select=getappdata(win,'Select');select(1);drawnow;
    list=findobj(win,'Tag','DesignObjects');assert(numel(list.Data.Names)==3);
    z=findobj(win,'Tag','DesignZ');assert(z.Value==105);
    bottom=findobj(win,'Tag','DesignField_bottom');assert(strcmp(bottom.Visible,'off'));
    select(2);assert(strcmp(bottom.Visible,'on'));
    z.Value=112;z.ValueChangedFcn(z,[]);assert(uiScene.ViewZ==112);
    select(1);diameter=findobj(win,'Tag','DesignField_diameter');diameter.Value=45;
    diameter.ValueChangedFcn(diameter,[]);assert(uiScene.Objects{1}.Diameter==45);
    click(win,'Duplicate');assert(numel(uiScene.Objects)==4);
    click(win,'Undo');assert(numel(uiScene.Objects)==3);
    click(win,'Redo');assert(numel(uiScene.Objects)==4);
    click(win,'Delete');assert(numel(uiScene.Objects)==3);
    click(win,'3D');assert(strcmp(findobj(win,'Text','XY').Text,'XY'));click(win,'XY');
    click(win,'Fit');xyAxes=findobj(win,'Tag','DesignXY');
    assert(xyAxes.ZLim(1)<=0&&xyAxes.ZLim(2)>=0,'Fit clipped XY overlays at a nonzero sample Z');
    circles=WPDesignScene;circles.addCircle([20 30],40,[100 130]);
    [cv,cf]=circles.mesh(1);assert(isempty(freeBoundary(triangulation(cf,cv))));
    assert(~isempty(circles.section(1,115))&&isempty(circles.section(1,140)));
    circles.transform(1,[10 -5 2],[2 2 3],45);
    assert(isequal(circles.Objects{1}.Points,[30 25 117])&&circles.Objects{1}.Diameter==80);
    assert(isequal(circles.Objects{1}.ZRange,[72 162]));
    expect(@()circles.transform(1,[0 0 0],[1 2 1],0),'WPDesign:Scale');
    restoredCircle=WPDesignScene;restoredCircle.restore(circles.snapshot());
    assert(isequal(restoredCircle.Objects{1}.Points,circles.Objects{1}.Points));
    circleIndex=uiScene.addCircle([20 30],40,[100 130]);select(circleIndex);
    assert(strcmp(diameter.Visible,'on')&&strcmp(bottom.Visible,'on'));
    diameter.Value=60;diameter.ValueChangedFcn(diameter,[]);assert(uiScene.Objects{circleIndex}.Diameter==60);
    bottom.Value=95;bottom.ValueChangedFcn(bottom,[]);assert(uiScene.Objects{circleIndex}.ZRange(1)==95);
    click(win,'Duplicate');assert(strcmp(uiScene.Objects{end}.Kind,'circle'));
    click(win,'Undo');assert(numel(uiScene.Objects)==circleIndex);
    dropdown=findobj(win,'Tag','DesignTool');assert(ismember('Circle',dropdown.Items));
    flat=WPDesignScene;flat.addCircle([0 0],40,[125 125]);
    flat.addPolygon([0 0;40 0;40 40;0 40],[125 125],'Plane');
    for fi=1:2
        [fv,ff]=flat.mesh(fi);assert(all(fv(:,3)==125));
        assert(all(vecnorm(cross(fv(ff(:,2),:)-fv(ff(:,1),:),fv(ff(:,3),:)-fv(ff(:,1),:),2),2,2)>0));
        assert(~isempty(flat.section(fi,125))&&isempty(flat.section(fi,126)));
    end
    assert(size(flat.section(2,125),1)==4,'Planar polygon showed triangulation diagonals');
    roundtrip=WPDesignScene;roundtrip.restore(flat.snapshot());assert(isequal(roundtrip.Objects{1}.ZRange,[125 125]));
    select(circleIndex);bottom=findobj(win,'Tag','DesignField_bottom');top=findobj(win,'Tag','DesignField_top');
    bottom.Value=top.Value;bottom.ValueChangedFcn(bottom,[]);
    assert(diff(uiScene.Objects{circleIndex}.ZRange)==0,'Inspector rejected a single-plane circle');
    select(2);bottom.Value=top.Value;bottom.ValueChangedFcn(bottom,[]);
    assert(diff(uiScene.Objects{2}.ZRange)==0,'Inspector rejected a single-plane polygon');
    % A fake app with only a UIFigure is sufficient for capture ingestion.
    host=uifigure('Visible','off');hostGuard=onCleanup(@()deleteIfValid(host));app=struct('UIFigure',host);
    imageFile=[tempname '.tif'];imageGuard=onCleanup(@()remove(imageFile));
    imwrite(uint16(ones(8)),imageFile);imwrite(uint16(ones(8)*2),imageFile,'WriteMode','append');
    md=struct('xyz_um',[100 200 110],'fov_um',[80 80]);md2=md;md2.xyz_um(3)=115;
    cap=struct('files',{{imageFile}},'metadata',md,'planeMetadata',{{md md2}},'pageIndex',[1 1 1 1 1;1 2 2 2 1]);
    wpDesignAcceptCapture(app,cap,'before');ingested=getappdata(host,'WPDesignScene');
    assert(numel(ingested.Tiles)==2&&ingested.Tiles{2}.XYZ(3)==115);
    wpDesignAcceptCapture(app,cap,'before');assert(numel(ingested.Tiles)==2);
    wpOpenChannelPlanner(app,scene.Objects{1});planner=getappdata(host,'WPChannelPlanner');pg=onCleanup(@()deleteIfValid(planner));
    assert(isgraphics(planner));loadSeed=getappdata(planner,'WPDesignLoadChannel');
    setappdata(planner,'WPChannelRunning',true);expect(@()loadSeed(scene.Objects{1}),'WPDesign:Busy');
    fprintf('PASS: design geometry, transforms, extrusion, persistence, SVG validation, capture planes, UI, channel handoff\n');
end
function expect(action,id)
    try,action();catch ME,assert(strcmp(ME.identifier,id),'Unexpected error: %s',ME.message);return;end
    error('Test:Expected','Expected %s',id);
end
function write(file,value),fid=fopen(file,'w');guard=onCleanup(@()fclose(fid));fprintf(fid,'%s',value);end
function remove(file),if isfile(file),delete(file);end,end
function deleteIfValid(handle),if isgraphics(handle),delete(handle);end,end
function click(win,text)
    button=findobj(win,'Text',text);assert(isscalar(button));button.ButtonPushedFcn(button,[]);drawnow;
end
