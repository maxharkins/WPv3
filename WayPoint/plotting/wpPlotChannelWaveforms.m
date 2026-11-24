function fig = wpPlotChannelWaveforms(plan,visible)
% Preview the exact ordered XY vertices passed to layer playback, without hardware.
% One line object per waveform: no per-segment graphics or path decimation.
    if nargin<2,visible='on';end
    fig=findall(groot,'Type','figure','Tag','WPChannelWaveforms');
    if isempty(fig)
        fig=figure('Name','Channel XY waveforms','Tag','WPChannelWaveforms', ...
            'Visible',visible,'Position',[100 100 1200 800]);
    else
        fig=fig(1);clf(fig);set(fig,'Visible',visible);
    end
    layout=tiledlayout(fig,'flow','TileSpacing','compact','Padding','compact');
    title(layout,'Layer playback XY | filled red = beam on; open red = blank at end');
    subtitle(layout,'Ordered path vertices before ScanImage resampling / AO conversion; not measured beam timing');
    xy=[0 0];zNow=NaN;tile=0;layer=0;
    ops=struct('blank',@()[],'moveXY',@moveXY,'moveZ',@moveZ, ...
        'assertXY',@(~)[],'expose',@drawWaveform);
    wpExecuteChannelPlan(plan,ops,@()false,@(~)[]);
    drawnow limitrate;
    function moveXY(target)
        xy=target;tile=tile+1;layer=0;
    end
    function moveZ(target)
        zNow=target;layer=layer+1;
    end
    function drawWaveform(path)
        ax=nexttile(layout);world=path+xy;
        plot(ax,world(:,1),world(:,2),'-','Color',[.15 .4 .65]);hold(ax,'on');
        plot(ax,world(1,1),world(1,2),'ro','MarkerFaceColor','r','MarkerSize',7);
        plot(ax,world(end,1),world(end,2),'ro','MarkerFaceColor','none','MarkerSize',9,'LineWidth',1.5);
        axis(ax,'equal');grid(ax,'on');
        title(ax,sprintf('Tile %d / layer %d | Z %g um',tile,layer,zNow));
        xlabel(ax,'Stage X (um)');ylabel(ax,'Stage Y (um)');
    end
end
