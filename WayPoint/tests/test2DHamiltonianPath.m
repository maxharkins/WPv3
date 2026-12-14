function test2DHamiltonianPath()
% MEX routing: permutation, coordinate preservation, start and path objective.
    root=fileparts(fileparts(mfilename('fullpath')));
    addpath(fullfile(root,'planning'));
    rng(17);points=randn(200,2)*100+[-500 300];
    start=[-600 300];
    [greedy,order,g]=get2DHamiltonianPath(points,start,ImprovePasses=0);
    assert(isequal(sort(order),(1:size(points,1)).'));
    assert(isequal(greedy,points(order,:)));
    [~,first]=min(sum((points-start).^2,2));assert(order(1)==first);
    % Independently check every nearest-unvisited choice against brute force.
    pool=1:size(points,1);previous=start;
    for i=1:numel(order)
        d=sum((points(pool,:)-previous).^2,2);
        assert(abs(sum((points(order(i),:)-previous).^2)-min(d))<1e-8);
        pool(pool==order(i))=[];previous=points(order(i),:);
    end
    [path,improved,info]=get2DHamiltonianPath(points,start);
    assert(isequal(sort(improved),sort(order)) && improved(1)==order(1));
    assert(info.PathLength<=g.PathLength+1e-9);
    measured=sum(hypot(diff(path(:,1)),diff(path(:,2))));
    assert(abs(info.PathLength-measured)<1e-8);
    assert(abs(info.StartTravel-norm(path(1,:)-start))<1e-8);
    assert(info.NativeTime_s>=0 && info.TreeRebuilds>0);
    [left,~]=get2DHamiltonianPath([0 0;-2 4;-2 8;5 5]);assert(isequal(left(1,:),[-2 8]));
    [duplicates,ids]=get2DHamiltonianPath(ones(100,2));
    assert(isequal(duplicates,ones(100,2)) && numel(unique(ids))==100);
    input=single([5 0;1 0;3 0]);[line,~]=get2DHamiltonianPath(input);
    assert(isa(line,'single') && isequal(line,single([1 0;3 0;5 0])));
    [empty,ids,e]=get2DHamiltonianPath(zeros(0,2));
    assert(isequal(size(empty),[0 2]) && isempty(ids) && e.PathLength==0);
    [one,ids,o]=get2DHamiltonianPath([3 4],[0 0]);
    assert(isequal(one,[3 4]) && ids==1 && o.PathLength==0 && o.StartTravel==5);
    extreme=get2DHamiltonianPath([1e200 0;0 0;2e200 0]);
    assert(isequal(extreme,[0 0;1e200 0;2e200 0]));
    for bad={ones(3,3),[NaN 0],sparse(ones(2,2)),[1+1i 0]}
        rejected=false;
        try,get2DHamiltonianPath(bad{1});catch,rejected=true;end
        assert(rejected);
    end
    disp('PASS: 2D MEX routing, exact nearest neighbors, fixed start, duplicate IDs, midpoint reordering, single/empty/extreme inputs');
end
