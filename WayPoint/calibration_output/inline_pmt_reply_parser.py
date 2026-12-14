from pathlib import Path
p=Path('build/pmt-recovery-candidate/PMTController.m');s=p.read_text(encoding='utf-8')
a=s.index('        function [ready,reply]=readBufferedReply(obj)');b=s.index('        function communicationFault(',a)
reader=s[a:b]
body=reader[reader.index("            ready=false;"):reader.rfind('        end')]
body=body.replace("obj.hSerial.UserData=struct('WpPmtRxBuffer',buffer);return;", "obj.hSerial.UserData=struct('WpPmtRxBuffer',buffer);return;")
# Keep parsing in the existing callback: no newly introduced class method is required.
s=s[:a]+s[b:]
old='                [ready,reply]=obj.readBufferedReply();\n                if ~ready,return;end'
assert old in s
s=s.replace(old,'\n'.join('    '+line for line in body.splitlines())+'\n                if ~ready,return;end',1)
p.write_bytes(s.encode('utf-8'))
# Build an exact-method harness of the inlined candidate for regression.
import re
names=['queryStatus','TimeoutFcn','writeCommand','sendNextCmd','replyAvailable','communicationFault','resetCommunication','finishSending','finishReply'];blocks=[]
for name in names:
 m=re.search(r'^        function (?:(?:\[[^\]]*\]|\w+)=)?'+re.escape(name)+r'\b',s,re.M);assert m,name
 nxt=re.search(r'^        function ',s[m.end():],re.M);end=m.end()+nxt.start() if nxt else len(s);block=s[m.start():end]
 if name=='queryStatus':block=block[:block.rfind('        end')+len('        end')]
 blocks.append(block)
h=Path('build/pmt-recovery-candidate/PmtQueueHarness.m');header=h.read_text(encoding='utf-8').split('        function queryStatus')[0]
h.write_bytes((header+'\n'.join(blocks)+'\nend\nend\n').encode('utf-8'))
assert 'readBufferedReply' not in s
print('Existing replyAvailable now contains the bounded parser; no readBufferedReply method remains.')
