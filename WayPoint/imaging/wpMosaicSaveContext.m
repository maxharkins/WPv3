function context=wpMosaicSaveContext(rawOverride)
% Use the canonical lab experiment tree, with an explicit raw override for scripts/tests.
    if nargin>0 && ~isempty(rawOverride)
        context=struct('Raw',char(rawOverride),'Log',fullfile(char(rawOverride),'log'));
    else
        ctx=wpEnsureDailyExperimentFolder('ExperimentsRoot', ...
            'C:\Users\SCIENTIFICA\Box\Zhang&Brown\Experiments','Create',true);
        context=struct('Raw',ctx.subdirs.raw,'Log',ctx.subdirs.log);
    end
    for path={context.Raw,context.Log}
        if ~isfolder(path{1})
            [ok,message]=mkdir(path{1});
            assert(ok,'WPMosaic:Directory','Cannot create mosaic directory: %s',message);
        end
    end
end
