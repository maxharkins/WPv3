function points=wpStageCalibrationWaypoints(center,r,repeats,fullSurvey)
% One row per native ScanImage slice, including repeated center observations.
    xy=center;kinds={'reference'};approaches={'none'};reps=0;fractions=0;
    if nargin<4,fullSurvey=true;end
    if ~fullSurvey
        grid=[-1 -1;0 -1;1 -1;1 0;1 1;0 1;-1 1;-1 0];
        for j=1:8
            target=center+r*grid(j,:);append(target,'grid',target-xy(end,:),1,1);
        end
        for d=[1 0;-1 0].'
            d=d.';
            append(center+r*d,'excursion',d,1,1);
            append(center,'return',-d,1,1);
            append(center,'return-late',-d,1,1);
        end
        points=table(xy,kinds,approaches,reps,fractions,'VariableNames', ...
            {'Target_um','Kind','Approach','Repeat','RadiusFraction'});
        return;
    end
    [gx,gy]=meshgrid(linspace(-1,1,5));grid=[gx(:),gy(:)];
    for pass=1:2
        order=1:25;if pass==2,order=25:-1:1;end
        for j=order
            target=center+r*grid(j,:);d=target-xy(end,:);
            append(target,'grid',d,pass,1);
        end
    end
    dirs=[1 0;1 1;0 1;-1 1;-1 0;-1 -1;0 -1;1 -1];
    for rep=1:repeats
        order=1:8;if mod(rep,2)==0,order=8:-1:1;end
        for fraction=[.5 1]
            for j=order
                d=dirs(j,:);
                append(center+r*fraction*d,'excursion',d,rep,fraction);
                append(center,'return',-d,rep,fraction);
                append(center,'return-late',-d,rep,fraction);
            end
        end
    end
    points=table(xy,kinds,approaches,reps,fractions,'VariableNames', ...
        {'Target_um','Kind','Approach','Repeat','RadiusFraction'});
    function append(target,kind,d,rep,fraction)
        xy(end+1,:)=target;kinds{end+1,1}=kind;
        approaches{end+1,1}=sprintf('%+d,%+d',sign(d(1)),sign(d(2)));
        reps(end+1,1)=rep;fractions(end+1,1)=fraction;
    end
end
