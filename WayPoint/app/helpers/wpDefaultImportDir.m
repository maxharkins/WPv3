function startDir = wpDefaultImportDir()
%WPDEFAULTIMPORTDIR Shared starting folder for geometry import dialogs.
    startDir = 'C:\Users\SCIENTIFICA\Box\Zhang&Brown\Scan Objects';
    if isfolder(startDir)
        return;
    end

    zhangBrownDir = wpFindZhangBrownFolder('StartDir', pwd);
    if ~isempty(zhangBrownDir)
        candidates = {fullfile(zhangBrownDir, 'Scan Objects'), ...
            fullfile(zhangBrownDir, 'ScanObjects'), zhangBrownDir};
        for i = 1:numel(candidates)
            if isfolder(candidates{i})
                startDir = candidates{i};
                return;
            end
        end
    end
    startDir = pwd;
end
