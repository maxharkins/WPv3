function wpExecuteChannelWorkflow(config,action,cancelled)
% Phase progression is explicit; a failed phase cannot advance to exposure.
    phases={};
    if config.ImageBefore,phases{end+1}='before';end
    phases{end+1}='ablation';
    if config.ImageAfter,phases{end+1}='after';end
    for k=1:numel(phases)
        if cancelled(),error('WPChannel:Cancelled','Channel workflow cancelled before %s.',phases{k});end
        action(phases{k});
    end
end
