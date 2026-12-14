function key=wpStrokeKey(points)
% Exact directed numeric geometry; no tolerance-based merging of exposures.
    engine=System.Security.Cryptography.SHA256.Create();guard=onCleanup(@()engine.Dispose()); %#ok<NASGU>
    bytes=typecast(reshape(double(points.'),[],1),'uint8');
    digest=uint8(engine.ComputeHash(bytes));key=lower(reshape(dec2hex(digest,2).',1,[]));
end
