function handled=wpMosaicContinuation(action,owner,callback,nativeResume)
% Bridge native slow-Z continuation to WP's outer acquisition service loop.
% The ScanImage hook only enqueues a continuation; it never waits for motion.
    persistent stack defer service preserveZ resume snapshot
    handled=false;
    switch action
        case 'register'
            if ~isempty(stack)&&isvalid(stack),error('WPImaging:Busy','A mosaic continuation is already registered.');end
            stack=owner;defer=callback;preserveZ=false;handled=true;
            resume=[];if nargin>=4,resume=nativeResume;end
        case 'clear'
            if isequal(stack,owner),stack=[];defer=[];service=[];preserveZ=false;resume=[];snapshot=[];end
        case 'protectZ'
            if isequal(stack,owner),preserveZ=true;end
        case 'preserveZ'
            handled=isequal(stack,owner)&&isequal(preserveZ,true);
        case 'service'
            if isequal(stack,owner),service=callback;end
        case 'snapshot'
            if isequal(stack,owner)
                if nargin>=3,snapshot=callback;
                elseif ~isempty(snapshot),snapshot();end
            end
        case 'pump'
            if isequal(stack,owner)&&~isempty(service),handled=service();end
        case 'defer'
            if ~isempty(stack)&&isvalid(stack)&&isequal(stack,owner)
                % Real hardware uses a pre-created standalone continuation.
                % Never retain a closure from the DAQ notification workspace.
                if isempty(resume),defer(callback);else,defer(resume);end
                handled=true;
            end
    end
end
