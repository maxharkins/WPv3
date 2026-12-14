cd(fileparts(fileparts(mfilename('fullpath'))));addpath(genpath(pwd));
p=fullfile(pwd,'build','pmt-recovery-candidate');addpath(p);
% Status polling cannot grow an existing batch without bound.
c=PmtQueueHarness();for k=1:1000,c.queryStatus();end
assert(c.replyPending&&numel(c.commandQueue)==4&&numel(c.hSerial.Sent)==1);
for k=1:5,c.hSerial.Replies={'0'};c.replyAvailable();end
assert(~c.replyPending&&isempty(c.commandQueue)&&numel(c.hSerial.Sent)==5);
% A reply arriving synchronously during write must not be lost or overwritten.
c=PmtQueueHarness();c.hSerial.OnWrite=@()deliver(c);c.writeCommand('A',[]);c.writeCommand('B',[]);
assert(isequal(c.hSerial.Sent,{'A','B'})&&~c.replyPending&&~c.sendingCommand&&~c.processingReply);
% Callback-enqueued commands wait for the current response processing to finish.
c=PmtQueueHarness();c.writeCommand('A',@(reply)enqueue(c,reply));c.hSerial.Replies={'12'};c.replyAvailable();
assert(isequal(c.hSerial.Sent,{'A','B'})&&strcmp(c.lastCmd,'B')&&c.replyPending);
% A timeout neither flushes serial input nor sleeps/retries an uncertain request.
c=PmtQueueHarness();c.writeCommand('A',[]);c.writeCommand('B',[]);clock=tic;c.TimeoutFcn();
assert(toc(clock)<.1&&~c.replyPending&&isempty(c.commandQueue)&&numel(c.hSerial.Sent)==1&&~isempty(c.errorMsg));
assert(strcmp(c.TimeoutTimer.Running,'off'));
% Disabled receive callbacks fault before any serial write.
c=PmtQueueHarness();c.hSerial.BytesAvailableFcn='';c.writeCommand('A',[]);
assert(isempty(c.hSerial.Sent)&&~isempty(c.errorMsg));
fprintf('PASS: bounded status polling, no callback flush, early/reentrant replies, callback queue ordering, nonblocking timeout, disabled-callback guard\n');
function deliver(c)
c.hSerial.Replies={'12'};c.replyAvailable();
end
function enqueue(c,reply)
assert(strcmp(reply,'12')&&strcmp(c.lastCmd,'A'));
c.writeCommand('B',[]);assert(numel(c.hSerial.Sent)==1);
end
