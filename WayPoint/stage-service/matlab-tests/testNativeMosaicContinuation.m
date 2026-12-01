function testNativeMosaicContinuation()
% Exercise the real standalone continuation using no ScanImage/DAQ resources.
    device=NativeMosaicTestDevice;device.hScan2D=device;
    resume=@()wpResumeNativeMosaicSlice(device,device);
    wpMosaicContinuation('register',device,@device.defer,resume);
    guard=onCleanup(@()wpMosaicContinuation('clear',device));
    wpMosaicContinuation('protectZ',device);
    wpMosaicContinuation('snapshot',device,@()device.record('snapshot'));
    assert(wpMosaicContinuation('defer',device,@()error('Test:CallbackWorkspace','Retained hardware callback closure')));
    assert(isempty(device.Events),'Hardware callback executed acquisition work instead of queueing');
    device.Deferred();
    assert(isequal(device.Events,{'updateAO','snapshot','trigger'}));
    assert(device.ZMoves==0&&device.Triggers==1);
    device.active=false;device.Deferred();assert(device.Triggers==1,'Inactive acquisition was retriggered');
    device.hScan2D=[];
    fprintf('PASS: standalone native continuation, no retained DAQ closure, snapshot before trigger, fixed Z and inactive guard\n');
end
