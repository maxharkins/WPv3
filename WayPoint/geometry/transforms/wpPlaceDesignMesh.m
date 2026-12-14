function points=wpPlaceDesignMesh(points,centerXY,anchor,z)
% Rigid translation only: constrain XY center and exactly one Z extremum.
    validateattributes(points,{'numeric'},{'2d','ncols',3,'nonempty','real','finite'});
    validateattributes(centerXY,{'numeric'},{'size',[1 2],'real','finite'});
    validateattributes(z,{'numeric'},{'scalar','real','finite'});
    anchor=validatestring(anchor,{'min','max'});
    lo=min(points,[],1);hi=max(points,[],1);
    if strcmp(anchor,'min'),reference=lo(3);else,reference=hi(3);end
    points=points+[centerXY-(lo(1:2)+hi(1:2))/2,z-reference];
end
