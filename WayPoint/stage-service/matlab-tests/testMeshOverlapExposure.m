function testMeshOverlapExposure()
% Verify exposure ownership separately from physical FOV intersection.
    for centers={ [0 0;80 0], [0 0;20 0], [0 0;0 80], [0 0;40 40;80 0] }
        c=centers{1}; segs=[-40 0 60 0;-40 30 60 30;-40 40 60 40];
        once=wpTileMeshRasterSegments(segs,c,100,'adaptive','once',0);
        zero=wpTileMeshRasterSegments(segs,c,100,'adaptive','configured',0);
        assert(isequaln(once,zero),'Zero overlap must always enforce single ownership');
        assertNoRepeatedIntervals(once,c);
    end
    % Incidental field overlap is 80 um, but configured repeat width is 20.
    c=[0 0;20 0]; seg=[-40 0 60 0];
    p=wpTileMeshRasterSegments(seg,c,100,'adaptive','configured',20);
    b=bands(p,c);
    assert(abs(sum(b(:,3)-b(:,1))-120)<1e-9);
    assert(abs(min(b(:,3))-max(b(:,1))-20)<1e-9,'Repeated seam exceeded the requested width');
    p=wpTileMeshRasterSegments(seg,c,100,'adaptive','once',20);
    b=bands(p,c); assert(abs(sum(b(:,3)-b(:,1))-100)<1e-9);
    assertNoRepeatedIntervals(p,c);
    % Vertical seam: only rows within requested width belong to both tiles.
    c=[0 0;0 80]; ys=[29 35 45 51];
    segs=[repmat(-30,4,1) ys.' repmat(30,4,1) ys.'];
    p=wpTileMeshRasterSegments(segs,c,100,'adaptive','configured',20);
    b=bands(p,c);
    for k=1:numel(ys)
        count=sum(abs(b(:,2)-ys(k))<1e-9);
        assert(count==1+(ys(k)>30 && ys(k)<50));
    end
    % Window expansion can overlap internal decomposition pieces: merge them.
    c=[0 0;40 40;80 0];
    p=wpTileMeshRasterSegments([-40 20 120 20],c,100,'adaptive','configured',20);
    for t=1:numel(p), assertNoRepeatedIntervals(p(t),c(t,:)); end
    % UI is hardware-free, defaults to explicit-width mode, invalidates only
    % prepared STL paths when the policy changes, and requires replanning.
    app=AdaptiveStageTestApp(); app.Settings=struct(); app.hStacks=Stacks();
    app.hStacks.isMeshScan=true; app.hStacks.ScanPaths={{[0 0;1 0]}};
    win=wpOpenMeshExposureSettings(app,'off'); guard=onCleanup(@()closeIfValid(win));
    dropdown=findobj(win,'Tag','MeshOverlapExposure');
    assert(strcmp(dropdown.Value,'configured'));
    dropdown.Value='once'; button=findobj(win,'Tag','ApplyMeshOverlapExposure');
    button.ButtonPushedFcn(button,[]);
    assert(strcmp(app.Settings.MeshOverlapExposure,'once') && isempty(app.hStacks.ScanPaths));
    assert(~isvalid(win));
    app.hStacks.isMeshScan=false; app.hStacks.ScanPaths={{[0 0;1 0]}};
    wpSetMeshOverlapExposure(app,'configured');
    assert(~isempty(app.hStacks.ScanPaths),'Non-STL paths were invalidated');
    try
        wpSetMeshOverlapExposure(app,'all'); error('Test:Expected','Unsafe policy accepted');
    catch ME
        assert(strcmp(ME.identifier,'WPScan:MeshExposurePolicy'));
    end
    fprintf('PASS: zero-overlap ownership, exact configured seam widths, single-exposure override, settings UI\n');
end

function b=bands(paths,c)
    b=zeros(0,4);
    for t=1:numel(paths)
        q=paths{t}+c(t,:);
        for k=1:2:size(q,1)
            b(end+1,:)=[min(q(k:k+1,1)) q(k,2) max(q(k:k+1,1)) q(k+1,2)]; %#ok<AGROW>
        end
    end
end

function assertNoRepeatedIntervals(paths,c)
    b=bands(paths,c);
    for i=1:size(b,1)
        for j=i+1:size(b,1)
            if abs(b(i,2)-b(j,2))<1e-9
                assert(min(b(i,3),b(j,3))-max(b(i,1),b(j,1))<=1e-9,'Repeated exposure interval');
            end
        end
    end
end

function closeIfValid(win)
    if isvalid(win), delete(win); end
end
