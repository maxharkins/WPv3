classdef FastWaveformCalibrationScanner < WaveformPrepareTestScanner
% Nonidentity calibration fixture; no resource manager or hardware access.
    properties
        voltsPerDistance=.7
        distanceVoltsOffset=.15
        positionLUT=[-20 -20;-10 -10.1;0 0;10 10.1;20 20]
    end
    methods
        function self=FastWaveformCalibrationScanner(channel)
            self@WaveformPrepareTestScanner(channel);
        end
        function volts=position2Volts(self,position)
            position=interp1(self.positionLUT(:,1),self.positionLUT(:,2),position,'linear','extrap');
            volts=position*self.voltsPerDistance+self.distanceVoltsOffset;
        end
        function position=volts2Position(self,volts)
            position=(volts-self.distanceVoltsOffset)/self.voltsPerDistance;
            position=interp1(self.positionLUT(:,2),self.positionLUT(:,1),position,'linear','extrap');
        end
    end
end
