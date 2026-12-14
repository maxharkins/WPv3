from pathlib import Path
p=Path('calibration_output/prepare_pmt_fix.py');s=p.read_text(encoding='utf-8')
# Preserve the first inspected source; later candidate generation must not overwrite the original backup.
s=s.replace("(p/'PMTController.original.m').write_text(s,encoding='utf-8')", "if not (p/'PMTController.original.m').exists():(p/'PMTController.original.m').write_text(s,encoding='utf-8')\ns=(p/'PMTController.original.m').read_text(encoding='utf-8')")
s=s.replace("            if ~obj.replyPending,return;end\n            % A timeout", "            if ~obj.replyPending||obj.processingReply||obj.sendingCommand,return;end\n            obj.replyAvailable(); % Consume an already-buffered complete reply without waiting.\n            if ~obj.replyPending||~isempty(obj.errorMsg),return;end\n            % A timeout",1)
s=s.replace("                stop(obj.TimeoutTimer);\n                reply=fgetl(obj.hSerial); % Invoked only for a complete terminator event.", "                [ready,reply]=obj.readBufferedReply();\n                if ~ready,return;end\n                stop(obj.TimeoutTimer);",1)
s=s.replace("        function communicationFault(obj,detail)","""        function [ready,reply]=readBufferedReply(obj)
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

        function communicationFault(obj,detail)""",1)
s=s.replace("            obj.sendingCommand=false;obj.processingReply=false;\n        end\n        function finishSending", "            obj.sendingCommand=false;obj.processingReply=false;\n            if ~isempty(obj.hSerial)&&isvalid(obj.hSerial),obj.hSerial.UserData=[];end\n        end\n        function finishSending",1)
s=s.replace("'communicationFault','resetCommunication'", "'readBufferedReply','communicationFault','resetCommunication'")
p.write_bytes(s.encode('utf-8'))
