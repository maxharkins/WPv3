% Apply display-only geometry updates to the live scene. Never acquire/move.
assert(strcmpi(hSI.acqState,'idle'),'Wait until acquisition is idle before refreshing Designer');
old=getappdata(hWP.UIFigure,'WPDesignWorkspace');wasDirty=false;
if ~isempty(old)&&isgraphics(old)
    wasDirty=isequal(getappdata(old,'Dirty'),true);delete(old);
end
editor=wpOpenDesignWorkspace(hWP);scene=getappdata(editor,'Scene');
if wasDirty,scene.touch();refresh=getappdata(editor,'Refresh');refresh();end
fit=findobj(editor,'Text','Fit');fit.ButtonPushedFcn(fit,[]);
status=findobj(editor,'Tag','DesignStatus');status.Text='Corrected image Y direction and measured field of view · raw data unchanged';
fprintf('DISPLAY CORRECTION APPLIED: Y reflection; FOV at zoom 1.3 = %.3f x %.3f um. No acquisition or stage commands.\n',wpImagingFOV(1.3));
