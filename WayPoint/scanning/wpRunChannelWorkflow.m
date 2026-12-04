function result=wpRunChannelWorkflow(app,plan,cancelled,progress)
    if isequal(getappdata(app.UIFigure,'WPStageScanActive'),true),error('WPChannel:Busy','A WP scan is already active.');end
    client=wpGetStageClient(app);client.waitForFresh(10,cancelled);client.assertReady();wpCheckChannelBounds(plan,client.Latest.software_bounds_um);
    plan.Config.RunId=char(datetime('now','Format','yyyyMMdd-HHmmss-SSS'));
    setappdata(app.UIFigure,'WPStageScanActive',true);guard=onCleanup(@()release(app));
    result=struct('runId',plan.Config.RunId);
    ctx=wpEnsureDailyExperimentFolder('Create',true);folder=fullfile(ctx.dayDir,'log');if ~isfolder(folder),mkdir(folder);end
    file=fullfile(folder,['channel-' plan.Config.RunId '-workflow.mat']);
    result.status='running';
    result.planSummary=struct('A',plan.A,'B',plan.B,'tiles',numel(plan.Tiles),'segments',plan.Segments);
    save(file,'result');
    try
        wpExecuteChannelWorkflow(plan.Config,@runPhase,cancelled);
        result.status='completed';save(file,'result');
    catch ME
        result.status='failed';result.error=ME.message;save(file,'result');rethrow(ME);
    end
    function runPhase(phase)
        if strcmp(phase,'ablation')
            run=wpRunChannelPlan(app,plan,cancelled,progress,true);
            result.ablation=struct('status',run.status,'logFile',run.logFile);
        else
            result.(phase)=wpRunChannelMosaic(app,plan,phase,cancelled,progress,true);
        end
        save(file,'result');
    end
end
function release(app)
    if isvalid(app),setappdata(app.UIFigure,'WPStageScanActive',false);wpSetChannelPaused(app,false);end
end
