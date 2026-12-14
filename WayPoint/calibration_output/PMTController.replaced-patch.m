classdef PMTController < dabs.resources.Device & dabs.resources.configuration.HasConfigPage & most.HasMachineDataFile
    properties (SetAccess=protected,Hidden)
        ConfigPageClass = 'dabs.resources.configuration.resourcePages.ScientificaPmtControllerPage';
    end
    
    methods (Static)
        function names = getDescriptiveNames()
            names = {'Scientifica\Scientifica PMT Controller' 'PMT\Scientifica PMT Controller'};
        end
    end
    %%% Abstract property realizations (most.HasMachineDataFile)
    properties (Constant, Hidden)
        %Value-Required properties
        mdfClassName = mfilename('class');
        mdfHeading = 'Scientifica PMT Controller';
        
        %Value-Optional properties
        mdfDependsOnClasses; %#ok<MCCPI>
        mdfDirectProp; %#ok<MCCPI>
        mdfPropPrefix; %#ok<MCCPI>
        
        mdfDefault = defaultMdfSection();
    end
    
 %% User Props    
    %% CLASS-SPECIFIC PROPERTIES
    properties (Constant,Hidden)
        SERIAL_BAUD_RATE   = 9600;
        SERIAL_TERMINATOR  = 'CR';
        SERIAL_TIMEOUT     = 0.5;
    end
    
    %%% ABSTRACT PROPERTY REALIZATIONS (scaniamge.interfaces.PmtController)
    properties (Constant, Hidden)
        numPmts = 2;                    % [numerical] number of PMTs managed by the PMT controller -- THis needs to be 2
    end
    
    properties (SetObservable)
        hCOM = dabs.resources.Resource.empty();
    end
    
    properties (SetObservable, Dependent)
        autoOn
        wavelength_nm
    end

    %% Internal Properties
    properties (SetAccess = private, Hidden)
        hSerial = [];
        hPMTs = dabs.scientifica.pmtcontroller.PMT.empty();
        TimeoutTimer = [];
        traceFileId = -1;
        traceFilePath = '';
        traceStartTime = [];
        
        sendingCommand = false;
        processingReply = false;
        replyPending = false;
        commandQueue = {};
        asyncCallback;
        lastCmd = '';
        
        model = '';
        manufacturer = '';
        serialNumber = '';
        firmware = '';
        UID = '';
        desc = '';
        mode = [];
    end
    
    %% Lifecycle
    methods
        function obj = PMTController(name)
            obj@dabs.resources.Device(name);
            obj@most.HasMachineDataFile(true);
            
            for pmtNum = 1:obj.numPmts
                obj.hPMTs(pmtNum) = dabs.scientifica.pmtcontroller.PMT(obj,pmtNum);
            end
            
            obj.deinit();
            obj.loadMdf();
            obj.reinit();
        end
        
        function delete(obj)
            obj.deinit();
            obj.saveCalibration();     
            
            most.idioms.safeDeleteObj(obj.hPMTs);
            obj.hPMTs = dabs.scientifica.pmtcontroller.PMT.empty();
        end
    end
    
    methods
        function loadMdf(obj)
            success = true;
            success = success & obj.safeSetPropFromMdf('hCOM', 'comPort');
            
            success = success & obj.loadCalibration();
            
            if ~success
                obj.errorMsg = 'Error loading config';
            end
        end
        
        function success = loadCalibration(obj)
            success = true;
            success = success & obj.safeSetPropFromMdf('autoOn', 'autoOn');
            success = success & obj.safeSetPropFromMdf('wavelength_nm', 'wavelength_nm');
        end
        
        function saveMdf(obj)
            obj.safeWriteVarToHeading('comPort', obj.hCOM);
            obj.saveCalibration();
        end
        
        function saveCalibration(obj)
            obj.safeWriteVarToHeading('autoOn', obj.autoOn);
            obj.safeWriteVarToHeading('wavelength_nm', obj.wavelength_nm);
        end
    end
    
    methods
        function deinit(obj)
            obj.resetCommunication();
            obj.writeTrace('DEINIT','begin');
            obj.errorMsg = 'Uninitialized';
            
            for pmtNum = 1:numel(obj.hPMTs)
                hPMT = obj.hPMTs(pmtNum);
                if most.idioms.isValidObj(hPMT)
                    hPMT.deinit();
                end
            end
            
            most.idioms.safeDeleteObj(obj.TimeoutTimer);
            obj.TimeoutTimer = [];
            
            if most.idioms.isValidObj(obj.hSerial)
                fclose(obj.hSerial);
            end
            most.idioms.safeDeleteObj(obj.hSerial);
            obj.hSerial = [];
            
            obj.hCOM.unreserve(obj);
            obj.stopTrace();
        end
        
        function reinit(obj)
            obj.deinit();
            obj.startTrace();
            obj.writeTrace('REINIT','begin');
            
            try
                assert(most.idioms.isValidObj(obj.hCOM),'No serial port is specified');                
                obj.hCOM.reserve(obj);
                
                obj.hSerial = serial(obj.hCOM.name, 'BaudRate',obj.SERIAL_BAUD_RATE, 'Terminator', obj.SERIAL_TERMINATOR, 'Timeout', obj.SERIAL_TIMEOUT);
                obj.hSerial.BytesAvailableFcnMode = 'terminator';
                obj.hSerial.BytesAvailableFcn = @obj.replyAvailable;
                fopen(obj.hSerial);
                obj.TimeoutTimer = timer('Name','Scientifica MDU: Async Cmd Timout Timer');
                obj.TimeoutTimer.ExecutionMode = 'singleShot';
                obj.TimeoutTimer.StartDelay = obj.SERIAL_TIMEOUT;
                obj.TimeoutTimer.TimerFcn = @obj.TimeoutFcn;
                
                try
                    obj.writeTrace('DIRECT SEND','SCIENTIFICA');
                    fprintf(obj.hSerial, 'SCIENTIFICA');
                    response = fgetl(obj.hSerial);
                    obj.writeTrace('DIRECT REPLY',response);
                catch
                    response = [];
                    obj.writeTrace('DIRECT ERROR','SCIENTIFICA');
                end
                
                if ~isempty(response) && strcmp(response, 'Y519')
                    fprintf(1,'Done!\n');
                    obj.model = response;
                    obj.manufacturer = 'SCIENTIFICA';
                elseif ~isempty(response) && strcmp(response, 'E,1')
                    fprintf(1,'\nIntitialization Error! Handshake Failed. Device may or may not have initialized properly.\n');
                else
                    error('\nInitialization Failed! This not a Scientifica PMT Controller or it is not powered on.');
                end
                
                try
                    obj.writeTrace('DIRECT SEND','SERIAL');
                    fprintf(obj.hSerial, 'SERIAL');
                    obj.serialNumber = fgetl(obj.hSerial);
                    obj.writeTrace('DIRECT REPLY',obj.serialNumber);
                catch
                    obj.serialNumber = [];
                    obj.writeTrace('DIRECT ERROR','SERIAL');
                    warning('Failed to get MDU Serial #. Device connection suspect!');
                end
                
                try
                    obj.writeTrace('DIRECT SEND','VER');
                    fprintf(obj.hSerial, 'VER');
                    obj.firmware = fgetl(obj.hSerial);
                    obj.writeTrace('DIRECT REPLY',obj.firmware);
                catch
                    obj.firmware = [];
                    obj.writeTrace('DIRECT ERROR','VER');
                    warning('Failed to get MDU Firmware Ver. Device connection suspect!');
                end
                
                try
                    obj.writeTrace('DIRECT SEND','UID');
                    fprintf(obj.hSerial, 'UID');
                    obj.UID = fgetl(obj.hSerial);
                    obj.writeTrace('DIRECT REPLY',obj.UID);
                catch
                    obj.UID = [];
                    obj.writeTrace('DIRECT ERROR','UID');
                    warning('Failed to get MDU UID. Device connection suspect!');
                end
                
                try
                    obj.writeTrace('DIRECT SEND','DESC');
                    fprintf(obj.hSerial, 'DESC');
                    obj.desc = fgetl(obj.hSerial);
                    obj.writeTrace('DIRECT REPLY',obj.desc);
                catch
                    obj.desc = [];
                    obj.writeTrace('DIRECT ERROR','DESC');
                    warning('Failed to get MDU Description. Device connection suspect!');
                end
                
                obj.errorMsg = ''; % this needs to happen before setMode because writeCommand checks for errors
                
                try
                    obj.setMode(3);
                catch
                    warning('Failed to set MDU Gain Control Mode. Device connection suspect!');
                end
                
                for pmtNum = 1:numel(obj.hPMTs)
                    obj.hPMTs(pmtNum).reinit();
                end
                
            catch ME
                obj.writeTrace('REINIT ERROR',ME.message);
                obj.deinit();
                obj.errorMsg = sprintf('%s: initialization error: %s',obj.name,ME.message);
                most.ErrorHandler.logError(ME,obj.errorMsg);
            end
        end
    end
    %% USER METHODS
    methods
        function queryStatus(obj)
            if ~isempty(obj.errorMsg)||obj.replyPending||obj.sendingCommand||obj.processingReply||~isempty(obj.commandQueue),return;end
            % enable
            obj.writeCommand('ENABLE',@obj.processPMTUpdate);
            
            % gain
            obj.writeCommand('A',@obj.processPMTUpdate);
            obj.writeCommand('B',@obj.processPMTUpdate);

            % current tripped
            obj.writeCommand('V',@obj.processPMTUpdate);
            
            % Mode
            obj.writeCommand('SOURCE', @obj.processPMTUpdate);
        end
    end
    
    %% Internal methods
    methods (Hidden)
        function setMode(obj, mode)
            assert(isnumeric(mode) && mode < 4 && mode >= 0, '\nSource must be 0, 1, 2, or 3. Please refer to documentation for further details.\n');
            cmd = sprintf('SOURCE %d',mode);
            obj.writeCommand(cmd, []);
        end
        
        function TimeoutFcn(obj, ~,~)
            if ~obj.replyPending||obj.processingReply||obj.sendingCommand,return;end
            processed=obj.replyAvailable(); % Consume buffered data without waiting.
            if processed||~obj.replyPending||~isempty(obj.errorMsg),return;end
            % A timeout is uncertain communication, not permission to keep
            % draining stale requests. Never sleep, flush, or retry here.
            obj.communicationFault(sprintf('Timed out waiting for PMT reply to %s. Reinitialize this resource before use.',obj.lastCmd));
        end

        function writeCommand(obj, cmd, callback)
            obj.assertNoError();
            assert(isa(cmd,'char'));
           
            if numel(obj.commandQueue)>=64
                obj.communicationFault('PMT command queue exceeded its bound. Reinitialize this resource before use.');
                error('WPScientificPmt:QueueOverflow','%s',obj.errorMsg);
            end
            obj.commandQueue{end + 1} = {cmd, callback};
            obj.writeTrace('QUEUE',sprintf('cmd="%s" queued=%d',cmd,numel(obj.commandQueue)));
            obj.sendNextCmd();
        end
        
        function sendNextCmd(obj)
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

        function startTrace(obj)
            obj.stopTrace();
            if ~getpref('ScanImage','ScientificaPmtTraceEnabled',false),return;end
            stamp = char(datetime('now','Format','yyyyMMdd''T''HHmmssSSS'));
            obj.traceFilePath = fullfile(tempdir,sprintf('ScanImagePmtTrace_%s.log',stamp));
            [obj.traceFileId,msg] = fopen(obj.traceFilePath,'wt');
            obj.traceStartTime = tic;
            if obj.traceFileId > 0
                fclose(obj.traceFileId);
                obj.traceFileId = 1;
                if most.idioms.isValidObj(obj.hCOM)
                    portName = obj.hCOM.name;
                else
                    portName = '<none>';
                end
                obj.writeTrace('TRACE START',sprintf('controller="%s" port="%s" baud=%d terminator=%s',obj.name,portName,obj.SERIAL_BAUD_RATE,obj.SERIAL_TERMINATOR));
                fprintf(1,'PMT serial trace: %s\n',obj.traceFilePath);
            else
                obj.traceFileId = -1;
                warning('Could not create PMT serial trace: %s',msg);
            end
        end

        function stopTrace(obj)
            if obj.traceFileId > 0
                obj.writeTrace('TRACE STOP','');
            end
            obj.traceFileId = -1;
            obj.traceStartTime = [];
        end

        function writeTrace(obj,event,detail)
            if obj.traceFileId > 0 && ~isempty(obj.traceStartTime)
                try
                    fileId = fopen(obj.traceFilePath,'at');
                    assert(fileId > 0,'Could not append to PMT serial trace');
                    cleanup = onCleanup(@()fclose(fileId));
                    fprintf(fileId,'%.6f | %-12s | %s\n',toc(obj.traceStartTime),event,detail);
                catch
                    obj.traceFileId = -1;
                end
            end
        end
        
        function processPMTUpdate(obj,reply)
            switch(obj.lastCmd)
                case 'ENABLE'
                    for idx = 1:numel(obj.hPMTs)
                        obj.hPMTs(idx).setProp('powerOn',logical(str2double(reply)));
                    end
                    
                case 'A'
                    obj.hPMTs(1).setProp('gain_V',str2double(reply));
                    
                case 'B'
                    obj.hPMTs(2).setProp('gain_V',str2double(reply));
                    
                case 'V'
                    volatile = str2double(reply(end));
                    volatile = dec2bin(volatile, 9);
                    v = [str2double(volatile(4)) str2double(volatile(3))];
                    
                    for idx = 1:numel(obj.hPMTs)
                        obj.hPMTs(idx).setProp('tripped',v(idx));
                    end
                    
                case 'SOURCE'
                    obj.mode = str2double(reply);
            end
        end
    end
    
    methods
        function set.hCOM(obj,val)
            if isnumeric(val) && ~isempty(val)
                val = sprintf('COM%d',val);
            end
            
            val = obj.hResourceStore.filterByName(val);
            
            if ~isequal(val,obj.hCOM)
                if most.idioms.isValidObj(val)
                    validateattributes(val,{'dabs.resources.SerialPort'},{'scalar'});
                end
                
                obj.deinit();
                obj.hCOM.unregisterUser(obj);
                obj.hCOM = val;
                val.registerUser(obj,'COM Port');
            end
        end
        
        function set.autoOn(obj,val)
            validateattributes(val,{'logical','numeric'},{'numel',2,'binary'});
            
            for idx = 1:numel(obj.hPMTs)
                obj.hPMTs(idx).autoOn = logical(val(idx));
            end
        end
        
        function val = get.autoOn(obj)
            val = false(1,numel(obj.hPMTs));
            for idx = 1:numel(obj.hPMTs)
                val(idx) = obj.hPMTs(idx).autoOn;
            end
        end
        
        function set.wavelength_nm(obj,val)
            validateattributes(val,{'numeric'},{'numel',2,'positive','nonnan','finite','real'});
            
            for idx = 1:numel(obj.hPMTs)
                obj.hPMTs(idx).wavelength_nm = val(idx);
            end
        end
        
        function val = get.wavelength_nm(obj)
            val = zeros(1,numel(obj.hPMTs));
            for idx = 1:numel(obj.hPMTs)
                val(idx) = obj.hPMTs(idx).wavelength_nm;
            end
        end
    end
end

function s = defaultMdfSection()
    s = [...
            most.HasMachineDataFile.makeEntry('comPort','','Serial port the stage is connected to (e.g. ''COM3'')')...
            most.HasMachineDataFile.makeEntry('autoOn',[false false],'Determines for each PMT if it should automatically be switched on during an acquisition.')...
            most.HasMachineDataFile.makeEntry('wavelength_nm',[509 509],'Wavelength for each PMT in nanometer')...
        ];
end



% ----------------------------------------------------------------------------
% Copyright (C) 2023 MBF Bioscience
% 
% ScanImage (R) 2023 is software to be used under the purchased terms
% Code may be modified, but not redistributed without the permission
% of MBF Bioscience
% 
% MBF BIOSCIENCE MAKES NO WARRANTIES, EXPRESS OR IMPLIED, WITH
% RESPECT TO THIS PRODUCT, AND EXPRESSLY DISCLAIMS ANY WARRANTY OF
% MERCHANTABILITY OR FITNESS FOR A PARTICULAR PURPOSE.
% IN NO CASE SHALL MBF BIOSCIENCE BE LIABLE TO ANYONE FOR ANY
% CONSEQUENTIAL OR INCIDENTAL DAMAGES, EXPRESS OR IMPLIED, OR UPON ANY OTHER
% BASIS OF LIABILITY WHATSOEVER, EVEN IF THE LOSS OR DAMAGE IS CAUSED BY
% MBF BIOSCIENCE'S OWN NEGLIGENCE OR FAULT.
% CONSEQUENTLY, MBF BIOSCIENCE SHALL HAVE NO LIABILITY FOR ANY
% PERSONAL INJURY, PROPERTY DAMAGE OR OTHER LOSS BASED ON THE USE OF THE
% PRODUCT IN COMBINATION WITH OR INTEGRATED INTO ANY OTHER INSTRUMENT OR
% DEVICE.  HOWEVER, IF MBF BIOSCIENCE IS HELD LIABLE, WHETHER
% DIRECTLY OR INDIRECTLY, FOR ANY LOSS OR DAMAGE ARISING, REGARDLESS OF CAUSE
% OR ORIGIN, MBF BIOSCIENCE MAXIMUM LIABILITY SHALL NOT IN ANY
% CASE EXCEED THE PURCHASE PRICE OF THE PRODUCT WHICH SHALL BE THE COMPLETE
% AND EXCLUSIVE REMEDY AGAINST MBF BIOSCIENCE.
% ----------------------------------------------------------------------------
