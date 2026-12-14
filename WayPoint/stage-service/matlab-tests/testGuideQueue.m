function testGuideQueue()
    fig=figure('Visible','off');guard=onCleanup(@()delete(fig)); %#ok<NASGU>
    app=struct('UIFigure',fig);
    a=struct('Points',[1 2 3;4 5 6],'Faces',[1 2 1]);b=a;b.Points=b.Points+10;
    digest=@(o)wpStrokeKey([o.Points(:);double(o.Faces(:))]);
    queue=struct('MeshDigest',{digest(a),digest(b)},'Folder',{'object-1','object-2'});
    setappdata(fig,'WPGuideQueue',queue);
    one=wpGuideForPlan(app,struct('DesignObject',a));two=wpGuideForPlan(app,struct('DesignObject',b));
    assert(strcmp(one.Folder,'object-1')&&strcmp(two.Folder,'object-2'));
    changed=a;changed.Points(1)=changed.Points(1)+1;
    try,wpGuideForPlan(app,struct('DesignObject',changed));error('Test:Missing','Changed mesh accepted');
    catch ME,assert(strcmp(ME.identifier,'WPScan:JobChanged'));end
    rmappdata(fig,'WPGuideQueue');setappdata(fig,'WPGuideJob',queue(1));
    one=wpGuideForPlan(app,struct('DesignObject',a));assert(strcmp(one.Folder,'object-1'));
    fprintf('PASS: queue objects receive separate exact-geometry recovery scopes.\n');
end
