from pathlib import Path
p=Path('calibration_output/prepare_pmt_fix.py');s=p.read_text(encoding='utf-8')
s=s.replace('            obj.replyAvailable(); % Consume an already-buffered complete reply without waiting.\n            if ~obj.replyPending||~isempty(obj.errorMsg),return;end','            processed=obj.replyAvailable(); % Consume buffered data without waiting.\n            if processed||~obj.replyPending||~isempty(obj.errorMsg),return;end',1)
s=s.replace('        function replyAvailable(obj,~,~)\n            if obj.processingReply','        function processed=replyAvailable(obj,~,~)\n            processed=false;\n            if obj.processingReply',1)
s=s.replace("                obj.replyPending=false;obj.lastCmd='';obj.asyncCallback=[];\n            catch ME", "                obj.replyPending=false;obj.lastCmd='';obj.asyncCallback=[];processed=true;\n            catch ME",1)
s=s.replace("r'^        function (?:\\[[^\\]]*\\]=)?'", "r'^        function (?:(?:\\[[^\\]]*\\]|\\w+)=)?'")
p.write_bytes(s.encode('utf-8'))
p=Path('calibration_output/test_pmt_buffer_and_hidden.m');s=p.read_text(encoding='utf-8');s=s.replace("c=PmtQueueHarness();c.writeCommand('A',[]);c.hSerial.Raw=uint8('1');", "c=PmtQueueHarness();c.writeCommand('A',[]);c.writeCommand('B',[]);c.hSerial.Replies={'12'};c.TimeoutFcn();\nassert(isempty(c.errorMsg)&&c.replyPending&&strcmp(c.lastCmd,'B'),'Timeout handler faulted a newly dispatched command');\nc=PmtQueueHarness();c.writeCommand('A',[]);c.hSerial.Raw=uint8('1');",1);p.write_bytes(s.encode('utf-8'))
