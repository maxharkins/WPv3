function testLayFlatImport()
% Geometry and GUI regression; does not use hardware.
    box = [0 0 0;4 0 0;4 2 0;0 2 0;0 0 1;4 0 1;4 2 1;0 2 1];
    angle = .23;
    tilt = [1 0 0;0 cos(angle) -sin(angle);0 sin(angle) cos(angle)];
    source = box*tilt';
    [flat,R] = layFlatGeometry(source);
    assert(norm(R*R'-eye(3),'fro') < 1e-12 && det(R) > 0);
    assert(max(abs(flat-source*R'),[],'all') < 1e-12);
    assert(sum(abs(flat(:,3)-max(flat(:,3))) < 1e-10) >= 3);
    assert(abs(range(flat(:,3))-1) < 1e-10);
    planar = layFlatGeometry(source(1:4,:));
    assert(range(planar(:,3)) < 1e-10);
    % A small level foot at one end cannot support the heavy body alone.
    overhang = [box; 6 0 2;6 .2 2;6.2 0 2];
    [settled,settleR] = layFlatGeometry(overhang);
    assert(norm(settleR-eye(3),'fro') > .01, ...
        'The unstable horizontal foot must not be selected.');
    contacts = abs(settled(:,3)-max(settled(:,3))) < 1e-9;
    assert(any(contacts(1:8)) && any(contacts(9:end)), ...
        'Settling must bring both the body and the protrusion onto the floor.');
    try
        layFlatGeometry(zeros(3,3));
        error('Test:ExpectedError','Expected degenerate geometry rejection.');
    catch err
        assert(strcmp(err.identifier,'WayPoint:LayFlatDegenerate'));
    end
    results = cell(1,3);
    for scenario = 1:3
        titleText = sprintf('WP lay flat regression %d',scenario);
        timerHandle = timer('ExecutionMode','fixedSpacing','Period',.2, ...
            'TimerFcn',@operatePreview);
        guard = onCleanup(@()cleanupPreview(timerHandle,titleText));
        start(timerHandle);
        [results{scenario},applied,finalR] = rotate3DGui(source,'Title',titleText);
        assert(applied);
        assert(norm(results{scenario}-source*finalR','fro') < 1e-10);
        clear guard;
    end
    assert(norm(results{1}-source,'fro') < 1e-12,'Unchecking must restore the source.');
    assert(norm(results{2}-results{3},'fro') < 1e-12,'Toggle/rotation order must not matter.');
    fprintf('testLayFlatImport passed\n');

    function operatePreview(~,~)
        fig = findall(groot,'Type','figure','Name',titleText);
        if isempty(fig), return; end
        check = findall(fig,'Type','uicheckbox','Text','Lay flat');
        rotate = findall(fig,'Type','uibutton','Text','X +90');
        apply = findall(fig,'Type','uibutton','Text','Apply');
        if isempty(check) || isempty(rotate) || isempty(apply), return; end
        stop(timerHandle);
        if scenario == 2, rotate.ButtonPushedFcn(rotate,[]); end
        check.Value = true;
        check.ValueChangedFcn(check,[]);
        if scenario == 1
            check.Value = false;
            check.ValueChangedFcn(check,[]);
        elseif scenario == 3
            rotate.ButtonPushedFcn(rotate,[]);
        end
        apply.ButtonPushedFcn(apply,[]);
    end
end

function cleanupPreview(timerHandle,titleText)
    stop(timerHandle);
    delete(timerHandle);
    delete(findall(groot,'Type','figure','Name',titleText));
end
