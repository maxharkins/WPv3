from pathlib import Path
import re
source=Path(r'C:\Users\SCIENTIFICA\Documents\MaxHarkins\ScanImage (Sandbox)\+dabs\+scientifica\PMTController.m')
s=source.read_text(encoding='utf-8');p=Path('build/pmt-recovery-candidate');p.mkdir(exist_ok=True)
if not (p/'PMTController.original.m').exists():(p/'PMTController.original.m').write_text(s,encoding='utf-8')
s=(p/'PMTController.original.m').read_text(encoding='utf-8')
s=s.replace("            obj.writeTrace('DEINIT','begin');","            obj.resetCommunication();\n            obj.writeTrace('DEINIT','begin');",1)
s=s.replace("'Terminator', obj.SERIAL_TERMINATOR);","'Terminator', obj.SERIAL_TERMINATOR, 'Timeout', obj.SERIAL_TIMEOUT);",1)
s=s.replace('        replyPending = false;','        sendingCommand = false;\n        processingReply = false;\n        replyPending = false;',1)
s=s.replace("        function queryStatus(obj)\n", "        function queryStatus(obj)\n            if ~isempty(obj.errorMsg)||obj.replyPending||obj.sendingCommand||obj.processingReply||~isempty(obj.commandQueue),return;end\n",1)
a=s.index('        function TimeoutFcn(');b=s.index('        function writeCommand(',a)
s=s[:a]+'''        function TimeoutFcn(obj, ~,~)
            if ~obj.replyPending||obj.processingReply||obj.sendingCommand,return;end
            processed=obj.replyAvailable(); % Consume buffered data without waiting.
            if processed||~obj.replyPending||~isempty(obj.errorMsg),return;end
            % A timeout is uncertain communication, not permission to keep
            % draining stale requests. Never sleep, flush, or retry here.
            obj.communicationFault(sprintf('Timed out waiting for PMT reply to %s. Reinitialize this resource before use.',obj.lastCmd));
        end

'''+s[b:]
a=s.index('        function sendNextCmd(');b=s.index('        function startTrace(',a)
s=s[:a]+'''        function sendNextCmd(obj)
            if obj.sendingCommand||obj.processingReply||obj.replyPending||isempty(obj.commandQueue)||~isempty(obj.errorMsg),return;end
            if isempty(obj.hSerial)||~isvalid(obj.hSerial)||~strcmp(obj.hSerial.Status,'open')||isempty(obj.hSerial.BytesAvailableFcn)
                obj.communicationFault('PMT serial receive callback is disabled or the port is closed. Reinitialize this resource before use.');return;
            end
            obj.sendingCommand=true;guard=onCleanup(@()obj.finishSending());
            next=obj.commandQueue{1};obj.commandQueue(1)=[];
            obj.lastCmd=next{1};obj.asyncCallback=next{2};
            obj.replyPending=true;stop(obj.TimeoutTimer);
            try
                obj.writeTrace('SEND',sprintf('cmd="%s" queued=%d',obj.lastCmd,numel(obj.commandQueue)));
                % Do not flush the serial input from a receive callback.
                fprintf(obj.hSerial,obj.lastCmd);
                if strcmp(next{1},'RESTART')
                    obj.replyPending=false;pause(5.5);
                elseif obj.replyPending
                    start(obj.TimeoutTimer);
                end
            catch ME
                obj.communicationFault(ME.message);rethrow(ME);
            end
            clear guard;
            if ~obj.replyPending,obj.sendNextCmd();end
        end

        function processed=replyAvailable(obj,~,~)
            processed=false;
            if obj.processingReply||~obj.replyPending||~isempty(obj.errorMsg),return;end
            obj.processingReply=true;guard=onCleanup(@()obj.finishReply());
            try
                [ready,reply]=obj.readBufferedReply();
                if ~ready,return;end
                stop(obj.TimeoutTimer);
                obj.writeTrace('REPLY',sprintf('cmd="%s" reply="%s" queued=%d',obj.lastCmd,reply,numel(obj.commandQueue)));
                callback=obj.asyncCallback;
                % Keep lastCmd stable and dispatch inhibited throughout callbacks.
                if ~isempty(callback),callback(reply);end
                obj.replyPending=false;obj.lastCmd='';obj.asyncCallback=[];processed=true;
            catch ME
                obj.communicationFault(ME.message);
            end
            clear guard;
            obj.sendNextCmd();
        end

        function [ready,reply]=readBufferedReply(obj)
            ready=false;reply='';buffer='';data=obj.hSerial.UserData;
            if isstruct(data)&&isfield(data,'WpPmtRxBuffer'),buffer=data.WpPmtRxBuffer;end
            n=obj.hSerial.BytesAvailable;
            if n>0
                bytes=fread(obj.hSerial,n,'uint8');buffer=[buffer char(bytes(:).')];
            end
            if numel(buffer)>4096,error('WPScientificPmt:ReplyOverflow','PMT receive buffer exceeded its bound.');end
            ending=find(buffer==char(13),1);
            if isempty(ending)
                obj.hSerial.UserData=struct('WpPmtRxBuffer',buffer);return;
            end
            reply=strtrim(buffer(1:ending-1));remaining=buffer(ending+1:end);
            if ~isempty(strtrim(remaining))
                error('WPScientificPmt:UnexpectedReply','Received extra PMT data without a matching command.');
            end
            obj.hSerial.UserData=[];ready=true;
        end

        function communicationFault(obj,detail)
            obj.resetCommunication();
            obj.errorMsg=detail;
            if ~isempty(obj.hSerial)&&isvalid(obj.hSerial),obj.hSerial.BytesAvailableFcn='';end
            obj.writeTrace('COMM FAULT',detail);
        end
        function resetCommunication(obj)
            if ~isempty(obj.TimeoutTimer)&&isvalid(obj.TimeoutTimer),stop(obj.TimeoutTimer);end
            obj.replyPending=false;obj.commandQueue={};obj.asyncCallback=[];obj.lastCmd='';
            obj.sendingCommand=false;obj.processingReply=false;
            if ~isempty(obj.hSerial)&&isvalid(obj.hSerial),obj.hSerial.UserData=[];end
        end
        function finishSending(obj),obj.sendingCommand=false;end
        function finishReply(obj),obj.processingReply=false;end

'''+s[b:]
s=s.replace('            obj.commandQueue{end + 1} = {cmd, callback};',"            if numel(obj.commandQueue)>=64\n                obj.communicationFault('PMT command queue exceeded its bound. Reinitialize this resource before use.');\n                error('WPScientificPmt:QueueOverflow','%s',obj.errorMsg);\n            end\n            obj.commandQueue{end + 1} = {cmd, callback};",1)
s=s.replace('        function startTrace(obj)\n            obj.stopTrace();',"        function startTrace(obj)\n            obj.stopTrace();\n            if ~getpref('ScanImage','ScientificaPmtTraceEnabled',false),return;end",1)
(p/'PMTController.m').write_text(s,encoding='utf-8')
# Execute the exact candidate queue methods in a hardware-free harness.
names=['queryStatus','TimeoutFcn','writeCommand','sendNextCmd','replyAvailable','readBufferedReply','communicationFault','resetCommunication','finishSending','finishReply']
blocks=[]
for name in names:
 m=re.search(r'^        function (?:(?:\[[^\]]*\]|\w+)=)?'+re.escape(name)+r'\b',s,re.M);assert m,name
 nxt=re.search(r'^        function ',s[m.end():],re.M);end=m.end()+nxt.start() if nxt else len(s)
 block=s[m.start():end]
 # queryStatus is last in a methods block; retain only through its function end.
 if name=='queryStatus':block=block[:block.rfind('        end')+len('        end')]
 blocks.append(block)
header='''classdef PmtQueueHarness < handle
properties
hSerial
TimeoutTimer
errorMsg=''
sendingCommand=false
processingReply=false
replyPending=false
commandQueue={}
asyncCallback=[]
lastCmd=''
end
methods
function obj=PmtQueueHarness()
obj.hSerial=PmtSerialFake();obj.TimeoutTimer=PmtTimerFake();
end
function assertNoError(obj),assert(isempty(obj.errorMsg),'PmtTest:Fault','%s',obj.errorMsg);end
function writeTrace(~,~,~),end
function processPMTUpdate(~,~),end
'''
(p/'PmtQueueHarness.m').write_text(header+'\n'.join(blocks)+'\nend\nend\n',encoding='utf-8')
print('Prepared bounded, nonblocking PMT queue candidate and exact-method test harness.')
