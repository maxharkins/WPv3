classdef WPWaveformPreparer < handle
% Parse/validate invariant options and optical context once per object.
    properties (Access=private)
        X
        Y
        Period
        Arguments
        Context=[]
        TurnBlanking=true
    end
    methods
        function self=WPWaveformPreparer(x,y,period,options)
            self.X=x;self.Y=y;self.Period=period;self.Arguments=options;
            for k=1:2:numel(options)
                if strcmpi(options{k},'BlankSharpTurns'),self.TurnBlanking=options{k+1};end
            end
        end
        function [waveform,model]=prepare(self,xy,edgeSpeeds)
            if nargin<3,edgeSpeeds=[];end
            if isempty(self.Context)
                extra={};if ~isempty(edgeSpeeds),extra={'BlankSharpTurns',false};end
                [waveform,model,self.Context]=playPreexistingPathSIStyle(self.X,self.Y,xy(:,1),xy(:,2),self.Period, ...
                    self.Arguments{:},extra{:},'EdgeSpeeds_mm_s',edgeSpeeds,'PrepareOnly',true);
            else
                self.Context.EdgeSpeeds_mm_s=edgeSpeeds;
                self.Context.BlankSharpTurns=self.TurnBlanking&&isempty(edgeSpeeds);
                [waveform,model]=self.Context.Prepare(self.X,self.Y,xy(:,1),xy(:,2),self.Period,self.Context);
                self.Context.Model=model;
            end
        end
    end
end
