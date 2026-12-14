cd(fileparts(fileparts(mfilename('fullpath'))));addpath(genpath(pwd));addpath(fullfile(pwd,'build','pmt-recovery-candidate'));
c=dabs.scientifica.PMTController();si=PmtGuardSIStub(c);wpAssertPmtCommunication(si);
c.hSerial.BytesAvailableFcn='';expect(@()wpAssertPmtCommunication(si));c.hSerial.BytesAvailableFcn=@()[];
c.commandQueue=repmat({{'A',[]}},1,33);expect(@()wpAssertPmtCommunication(si));c.commandQueue={};
c.replyPending=true;expect(@()wpAssertPmtCommunication(si));c.replyPending=false;
c.errorMsg='Communication uncertain';expect(@()wpAssertPmtCommunication(si));c.errorMsg='';
wpAssertPmtCommunication(si);assert(isempty(c.hSerial.Sent),'Guard issued PMT commands');
fprintf('PASS: PMT startup guard rejects disabled receive, backlog, stopped retry and controller faults without issuing commands\n');
for file={'scanning/wpRunChannelPlan.m','scanning/wpChannelPause.m','app/helpers/wpDesignAblationPanel.m'}
 messages=checkcode(file{1},'-id');
 bad=contains({messages.message},'Parse error')|contains({messages.message},'Invalid expression');assert(~any(bad),'Changed MATLAB file did not parse');
end
testObjectiveSettings;
close all force;
function expect(fn)
try,fn();catch ME,assert(strcmp(ME.identifier,'WPChannel:PmtCommunication'));return;end
error('Test:MissingError','Faulted PMT was accepted');
end
