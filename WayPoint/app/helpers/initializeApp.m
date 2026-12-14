function initializeApp(hWP)

    % setup with ScanImage handles
    hWP.hSI    = evalin('base', 'hSI');
    hWP.hSICtl = evalin('base', 'hSICtl');

    initializePlotXY(hWP)
    initializePlotZ(hWP)

    assignSettings(hWP)

    initializeStage(hWP)
end

function initializePlotXY(obj)

end

function initializePlotZ(obj)

end

function assignSettings(obj)

end

function initializeStage(obj)

end