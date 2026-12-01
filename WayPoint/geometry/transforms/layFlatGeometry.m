function [coordsOut, R, supportFaces] = layFlatGeometry(coordsIn, supportFaces)
% Align the nearest stable supporting hull face with the floor (+Z down).
% Stability uses the center of mass of a uniform solid convex hull, since
% imported point clouds do not provide material density or closed mesh faces.
% R is a rotation about the origin; centering/translation belongs to the caller.
% Reuse supportFaces when rotating the same vertices to avoid rebuilding a hull.
    c = double(coordsIn);
    validateattributes(c, {'double'}, {'real','finite','nonempty','ncols',3});
    centered = c - mean(c,1);
    [~, S, V] = svd(centered,0);
    singularValues = diag(S);
    tolerance = max(size(c)) * eps(max(1, max(singularValues)));
    dimension = sum(singularValues > tolerance);
    if dimension < 2
        error('WayPoint:LayFlatDegenerate', ...
            'Lay flat needs a surface with at least three non-collinear points.');
    end
    if dimension == 2
        normal = V(:,3);
        if normal(3) < 0, normal = -normal; end
        supportFaces = [];
    else
        if nargin < 2 || isempty(supportFaces)
            supportFaces = convhull(c(:,1),c(:,2),c(:,3));
        end
        a = c(supportFaces(:,1),:);
        b = c(supportFaces(:,2),:);
        d = c(supportFaces(:,3),:);
        normals = cross(b - a, d - a,2);
        lengths = vecnorm(normals,2,2);
        valid = lengths > 0;
        normals = normals(valid,:) ./ lengths(valid);
        a = a(valid,:);
        b = b(valid,:);
        d = d(valid,:);
        lengths = lengths(valid);
        % Tetrahedra from an interior point give a sampling-independent mass
        % estimate, unlike averaging mesh vertices (which overweights detail).
        interior = mean(c,1);
        volumes = abs(sum((a-interior).*cross(b-interior,d-interior,2),2));
        massCenter = sum(((a+b+d+interior)/4).*volumes,1)/sum(volumes);
        % Projected barycentric coordinates: the normal component cancels.
        % A support plane is stable only if the mass projects into its contact
        % polygon. Coplanar hull triangles together cover that polygon.
        u = sum(cross(b-massCenter,d-massCenter,2).*normals,2)./lengths;
        v = sum(cross(d-massCenter,a-massCenter,2).*normals,2)./lengths;
        w = 1-u-v;
        stable = u >= -1e-9 & v >= -1e-9 & w >= -1e-9;
        inward = sum(normals .* (mean(c,1) - a),2) > 0;
        normals(inward,:) = -normals(inward,:);
        % Reject tiny balancing faces before minimizing the change in angle.
        alignment = normals(:,3);
        alignment(~stable) = -Inf;
        [best, index] = max(alignment);
        if ~isfinite(best)
            error('WayPoint:LayFlatNoSupport','Could not find a stable support plane.');
        end
        normal = normals(index,:)';
    end
    target = [0;0;1];
    v = cross(normal,target);
    cosine = max(-1,min(1,dot(normal,target)));
    K = [0 -v(3) v(2); v(3) 0 -v(1); -v(2) v(1) 0];
    if cosine < -1 + 1e-12
        % A half turn about a perpendicular axis, without a singular divide.
        [~, axisIndex] = min(abs(normal));
        basis = zeros(3,1); basis(axisIndex) = 1;
        axisVector = cross(normal,basis);
        axisVector = axisVector/norm(axisVector);
        R = 2*(axisVector*axisVector')-eye(3);
    else
        R = eye(3) + K + K*K/(1 + cosine);
    end
    coordsOut = (R*c')';
end
