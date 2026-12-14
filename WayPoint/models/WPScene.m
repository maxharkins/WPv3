classdef WPScene < handle
    properties
        % Main designer object structs, stored in import order.
        hObjects = {}
    end

    properties (Access = private)
        QuantizationCleanups
    end

    methods
        function obj = WPScene(objects)
            obj.QuantizationCleanups = containers.Map('KeyType', 'char', 'ValueType', 'any');
            % ------------------------------------------------------------
            % Create an empty scene or populate it with existing objects
            % ------------------------------------------------------------
            if nargin > 0
                obj.addObjects(objects);
            end
        end

        function indices = addObjects(obj, objects)
            % ------------------------------------------------------------
            % Prepare the whole batch before changing the scene
            % ------------------------------------------------------------
            if isstruct(objects)
                objects = num2cell(objects);
            end
            if ~iscell(objects)
                error('WPScene:Objects', 'Objects must be structs or a cell array of structs.');
            end
            objects = objects(:);
            usedIDs = {};
            for i = 1:numel(obj.hObjects)
                if isfield(obj.hObjects{i}, 'ID')
                    usedIDs{end+1} = obj.hObjects{i}.ID; %#ok<AGROW>
                end
            end
            for i = 1:numel(objects)
                object = objects{i};
                if ~isstruct(object) || ~isscalar(object) || ...
                        ~all(isfield(object, {'Kind','Name'}))
                    error('WPScene:Object', 'Each object needs Kind and Name fields.');
                end
                defaults = WPScene.createObject(object.Kind, object.Name);
                fields = fieldnames(defaults);
                for j = 1:numel(fields)
                    if ~isfield(object, fields{j})
                        object.(fields{j}) = defaults.(fields{j});
                    end
                end
                object.Kind = defaults.Kind;
                object.Name = defaults.Name;
                object.ScanSettings = WPScene.normalizeScanSettings(object.ScanSettings);
                validateattributes(object.ID, {'char','string'}, {'scalartext','nonempty'});
                object.ID = char(object.ID);
                if any(strcmp(usedIDs, object.ID))
                    error('WPScene:DuplicateID', 'Each object must have a unique ID.');
                end
                usedIDs{end+1} = object.ID; %#ok<AGROW>
                WPScene.validateGeometry(object);
                objects{i} = object;
            end

            % ------------------------------------------------------------
            % Append in object order
            % ------------------------------------------------------------
            indices = numel(obj.hObjects) + (1:numel(objects));
            obj.hObjects = [obj.hObjects(:); objects];
        end

        function index = duplicateObject(obj, sourceIndex)
            % ------------------------------------------------------------
            % Copy geometry, placement, and parameters without an offset
            % ------------------------------------------------------------
            validateattributes(sourceIndex, {'numeric'}, ...
                {'scalar','real','finite','integer','positive','<=',numel(obj.hObjects)});
            source = obj.hObjects{sourceIndex};
            if ~isfield(source, 'ID') || isempty(source.ID)
                source.ID = char(java.util.UUID.randomUUID());
            end
            copy = source;
            copy.ID = char(java.util.UUID.randomUUID());
            copy.Quantization = [];
            copy.QuantizationDirty = true;
            baseName = [char(copy.Name), ' copy'];
            copy.Name = baseName;
            names = cellfun(@(o)char(o.Name), obj.hObjects, 'UniformOutput', false);
            suffix = 2;
            while any(strcmp(names, copy.Name))
                copy.Name = sprintf('%s %d', baseName, suffix);
                suffix = suffix+1;
            end
            index = obj.addObjects(copy);
            obj.hObjects{sourceIndex} = source;
        end

        function id = objectID(obj, index)
            validateattributes(index, {'numeric'}, ...
                {'scalar','integer','positive','<=',numel(obj.hObjects)});
            if ~isfield(obj.hObjects{index}, 'ID') || isempty(obj.hObjects{index}.ID)
                obj.hObjects{index}.ID = char(java.util.UUID.randomUUID());
            end
            id = obj.hObjects{index}.ID;
        end

        function index = objectIndex(obj, id)
            index = [];
            if isempty(id), return; end
            for i = 1:numel(obj.hObjects)
                if isfield(obj.hObjects{i}, 'ID') && strcmp(obj.hObjects{i}.ID, id)
                    index = i;
                    return;
                end
            end
        end

        function settings = getScanSettings(obj, index)
            obj.objectID(index);
            settings = struct();
            if isfield(obj.hObjects{index}, 'ScanSettings')
                settings = obj.hObjects{index}.ScanSettings;
            end
            settings = WPScene.normalizeScanSettings(settings);
            obj.hObjects{index}.ScanSettings = settings;
        end

        function setScanSettings(obj, index, settings)
            % ------------------------------------------------------------
            % Validate before saving; only quantization resolution changes invalidate masks
            % ------------------------------------------------------------
            settings = WPScene.normalizeScanSettings(settings);
            previous = obj.getScanSettings(index);
            if settings.slice_xy_resolution_um ~= previous.slice_xy_resolution_um || ...
                    settings.slice_z_resolution_um ~= previous.slice_z_resolution_um
                obj.hObjects{index}.QuantizationDirty = true;
            end
            obj.hObjects{index}.ScanSettings = settings;
        end

        function index = moveObject(obj, sourceIndex, targetIndex)
            % ------------------------------------------------------------
            % Move the object itself while retaining its stable ID
            % ------------------------------------------------------------
            attributes = {'scalar','real','finite','integer','positive','<=',numel(obj.hObjects)};
            validateattributes(sourceIndex, {'numeric'}, attributes);
            validateattributes(targetIndex, {'numeric'}, attributes);
            order = 1:numel(obj.hObjects);
            order(sourceIndex) = [];
            order = [order(1:targetIndex-1), sourceIndex, order(targetIndex:end)];
            obj.hObjects = reshape(obj.hObjects(order), [], 1);
            index = targetIndex;
        end

        function setObjectQuantization(obj, index, quantization, cleanup)
            % ------------------------------------------------------------
            % Accept results from the caller; this method does not quantize
            % ------------------------------------------------------------
            id = obj.objectID(index);
            if ~isstruct(quantization) || ~isscalar(quantization) || ~isfield(quantization, 'FilePath')
                error('WPScene:Quantization', 'Quantization must be a scalar struct containing FilePath and any metadata.');
            end
            validateattributes(quantization.FilePath, {'char','string'}, {'scalartext','nonempty'});
            if ~isfile(quantization.FilePath)
                error('WPScene:QuantizationFile', 'The quantization file does not exist.');
            end
            if ~isa(cleanup, 'onCleanup') || ~isscalar(cleanup)
                error('WPScene:QuantizationCleanup', 'Supply the onCleanup handle that owns these temporary files.');
            end
            if ~isa(obj.QuantizationCleanups, 'containers.Map')
                obj.QuantizationCleanups = containers.Map('KeyType', 'char', 'ValueType', 'any');
            end
            % Replacing a key releases the previous job's cleanup handle.
            obj.QuantizationCleanups(id) = cleanup;
            obj.hObjects{index}.Quantization = quantization;
            obj.hObjects{index}.QuantizationDirty = false;
        end

        function clearObjectQuantization(obj, index)
            % ------------------------------------------------------------
            % Release only this object's quantization resources
            % ------------------------------------------------------------
            id = obj.objectID(index);
            obj.hObjects{index}.Quantization = [];
            obj.hObjects{index}.QuantizationDirty = true;
            if isa(obj.QuantizationCleanups, 'containers.Map') && isKey(obj.QuantizationCleanups, id)
                remove(obj.QuantizationCleanups, id);
            end
        end

        function removeObject(obj, index)
            obj.clearObjectQuantization(index);
            obj.hObjects(index) = [];
        end

        function cleanupQuantizations(obj)
            % ------------------------------------------------------------
            % Release all owned jobs on app close or scene destruction
            % ------------------------------------------------------------
            if isa(obj.QuantizationCleanups, 'containers.Map') && obj.QuantizationCleanups.Count > 0
                remove(obj.QuantizationCleanups, keys(obj.QuantizationCleanups));
            end
            for i = 1:numel(obj.hObjects)
                obj.hObjects{i}.Quantization = [];
                obj.hObjects{i}.QuantizationDirty = true;
            end
        end

        function delete(obj)
            obj.cleanupQuantizations();
        end
    end

    methods (Static)
        function settings = defaultScanSettings()
            settings = struct( ...
                'scan_speed_mm_s', 100, ...
                'power_pct', 0, ...
                'scan_hatch_spacing_um', .4, ...
                'scan_z_spacing_um', 1, ...
                'slice_xy_resolution_um', 1, ...
                'slice_z_resolution_um', 1, ...
                'scan_tile_overlap_um', 10);
        end

        function settings = normalizeScanSettings(values)
            % ------------------------------------------------------------
            % Fill missing parameters and validate the seven supported fields
            % ------------------------------------------------------------
            if ~isstruct(values) || ~isscalar(values)
                error('WPScene:ScanSettings', 'ScanSettings must be a scalar struct.');
            end
            settings = WPScene.defaultScanSettings();
            fields = fieldnames(values);
            for i = 1:numel(fields)
                name = fields{i};
                if ~isfield(settings, name)
                    error('WPScene:ScanSetting', 'Unknown scan setting: %s', name);
                end
                settings.(name) = values.(name);
            end
            fields = fieldnames(settings);
            for i = 1:numel(fields)
                name = fields{i};
                value = settings.(name);
                validateattributes(value, {'numeric'}, {'scalar','real','finite'}, mfilename, name);
                if strcmp(name, 'power_pct')
                    validateattributes(value, {'numeric'}, {'>=',0,'<=',100}, mfilename, name);
                elseif strcmp(name, 'scan_tile_overlap_um')
                    validateattributes(value, {'numeric'}, {'nonnegative'}, mfilename, name);
                else
                    validateattributes(value, {'numeric'}, {'positive'}, mfilename, name);
                end
            end
        end

        function object = createObject(kind, name, varargin)
            % ------------------------------------------------------------
            % Construct a Main designer object with shared defaults
            % ------------------------------------------------------------
            kind = validatestring(kind, ...
                {'circle','channel','polygon','mesh','pointcloud','scanpath','image'});
            if nargin < 2
                name = kind;
            end

            
            is3DBase = ~ismember(kind, {'circle','polygon','image'});

            validateattributes(name, {'char','string'}, {'scalartext'});
            object = struct( ...
                'Kind', kind, ...
                'is3DBase', is3DBase, ...
                'Name', char(name), ...
                'Points', [], ...
                'Faces', [], ...
                'Polygon', polyshape(), ...
                'ZRange', [], ...
                'Diameter', [], ...
                'FillEnabled', false, ...
                'StrokeEnabled', true, ...
                'StrokeWidth_um', 0, ...
                'SourcePath', '', ...
                'ID', char(java.util.UUID.randomUUID()), ...
                'ScanSettings', WPScene.defaultScanSettings(), ...
                'QuantizationDirty', true, ...
                'Quantization', [] ...
                );

            % ------------------------------------------------------------
            % Optional object fields, supplied as name-value pairs
            % ------------------------------------------------------------
            parser = inputParser;
            fields = fieldnames(object);
            for i = 3:numel(fields)
                parser.addParameter(fields{i}, object.(fields{i}));
            end
            parser.parse(varargin{:});
            fields = fieldnames(parser.Results);
            for i = 1:numel(fields)
                object.(fields{i}) = parser.Results.(fields{i});
            end
            object.ScanSettings = WPScene.normalizeScanSettings(object.ScanSettings);
        end
    end

    methods (Static, Access = private)
        function validateGeometry(object)
            % ------------------------------------------------------------
            % Validate completed objects before adding them
            % ------------------------------------------------------------
            switch object.Kind
                case {'mesh','pointcloud','scanpath','circle','channel'}
                    validateattributes(object.Points, {'numeric'}, ...
                        {'2d','ncols',3,'real','finite','nonempty'});
                    if strcmp(object.Kind, 'mesh')
                        validateattributes(object.Faces, {'numeric'}, ...
                            {'2d','ncols',3,'integer','positive','nonempty','<=',size(object.Points,1)});
                    elseif strcmp(object.Kind, 'circle') || strcmp(object.Kind, 'channel')
                        validateattributes(object.Diameter, {'numeric'}, {'scalar','real','finite','positive'});
                        expectedRows = 1 + strcmp(object.Kind, 'channel');
                        if size(object.Points,1) ~= expectedRows
                            error('WPScene:Points', '%s needs %d point rows.', object.Kind, expectedRows);
                        end
                        if strcmp(object.Kind, 'channel') && norm(diff(object.Points,1,1)) == 0
                            error('WPScene:Channel', 'Channel endpoints must be distinct.');
                        end
                    end
                case 'polygon'
                    if ~isa(object.Polygon, 'polyshape') || ~isscalar(object.Polygon) || area(object.Polygon) <= 0
                        error('WPScene:Polygon', 'Polygon must be a polyshape with positive area.');
                    end
                case 'image'
                    if ~all(isfield(object, {'Data','XYZ','FOV'}))
                        error('WPScene:Image', 'Image objects need Data, XYZ, and FOV fields.');
                    end
                    validateattributes(object.Data, {'numeric','logical'}, {'nonempty','real','finite'});
                    validateattributes(object.XYZ, {'numeric'}, {'numel',3,'real','finite'});
                    validateattributes(object.FOV, {'numeric'}, {'numel',2,'real','finite','positive'});
            end
            if ismember(object.Kind, {'circle','polygon'})
                validateattributes(object.ZRange, {'numeric'}, {'numel',2,'real','finite'});
                if object.ZRange(1) > object.ZRange(2)
                    error('WPScene:ZRange', 'ZRange must be in ascending order.');
                end
            end
        end
    end
end
