from pathlib import Path
p=Path('build/pmt-recovery-candidate/+dabs/+scientifica/PMTController.m');p.write_text('''classdef PMTController < PmtQueueHarness
methods
function reinit(obj)
obj.resetCommunication();obj.errorMsg='';obj.hSerial.BytesAvailableFcn=@()[];
obj.hSerial.OnWrite=@()obj.deliverFake();obj.queryStatus();
end
function deliverFake(obj)
obj.hSerial.Replies={'0'};obj.replyAvailable();
end
end
end
''',encoding='utf-8')
p=Path('build/pmt-recovery-candidate/PmtGuardSIStub.m');s=p.read_text(encoding='utf-8').replace('hPmts\n','hPmts\nacqState=\'idle\'\n',1);p.write_bytes(s.encode('utf-8'))
