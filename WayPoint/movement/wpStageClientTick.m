function wpStageClientTick(t,~,client,kind)
    if ~isvalid(client)
        if isvalid(t), stop(t); delete(t); end
        return;
    end
    client.serviceTick(kind);
end
