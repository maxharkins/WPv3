function testRotateImportPreview()
% GUI regression only: no stage, laser or ScanImage handles are used.
    titleText='WP rotation preview regression';
    timerHandle=timer('ExecutionMode','fixedSpacing','Period',.2, ...
        'TimerFcn',@acceptPreview);
    guard=onCleanup(@()cleanupPreview(timerHandle,titleText));
    cases={zeros(3,3),[0 0 0;10 0 0;10 10 0]};
    for k=1:numel(cases)
        start(timerHandle);
        [coords,applied]=rotate3DGui(cases{k},'Title',titleText);
        stop(timerHandle);
        assert(applied&&all(isfinite(coords),'all'));
        assert(isequal(size(coords),size(cases{k})));
    end
    try
        rotate3DGui([0 0 NaN]);
        error('Test:ExpectedError','Nonfinite geometry should have been rejected.');
    catch err
        assert(~strcmp(err.identifier,'Test:ExpectedError'));
    end
    clear guard;
    fprintf('testRotateImportPreview passed\n');
    function acceptPreview(~,~)
        f=findall(groot,'Type','figure','Name',titleText);
        if isempty(f),return;end
        b=findall(f,'Type','uibutton','Text','Apply');
        if isempty(b),return;end
        callback=b(1).ButtonPushedFcn;callback(b(1),[]);
    end
end
function cleanupPreview(timerHandle,titleText)
    stop(timerHandle);delete(timerHandle);
    f=findall(groot,'Type','figure','Name',titleText);delete(f);
end
