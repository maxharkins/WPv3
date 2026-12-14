classdef WaveformPrepareTestScanner < handle
% Read-only linear scanner stand-in; no DAQ task or instrument access.
    properties
        name='Offline scanner'
        travelRange=[-20 20]
        parkPosition=0
        hAOControl
    end
    methods
        function obj=WaveformPrepareTestScanner(channel)
            obj.hAOControl=struct('deviceName','MockDAQ','channelID',channel,'outputRange_V',[-20 20]);
        end
        function volts=position2Volts(~,position),volts=position;end
        function position=volts2Position(~,volts),position=volts;end
    end
end
