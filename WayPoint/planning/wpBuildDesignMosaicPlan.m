function plan=wpBuildDesignMosaicPlan(region,zrange,zoom,overlap,power,zstep,overlapInMicrons,zPositions)
% Rectangular image acquisition, independent of any ablation geometry.
% region = [xmin ymin xmax ymax], all coordinates in sample microns.
    validateattributes(region,{'numeric'},{'real','finite','vector','numel',4});
    validateattributes(zrange,{'numeric'},{'real','finite','vector','numel',2});
    validateattributes(power,{'numeric'},{'real','finite','scalar','>=',0,'<=',100});
    validateattributes(zoom,{'numeric'},{'real','finite','scalar','>=',1});
    if nargin<7,overlapInMicrons=false;end
    validateattributes(zstep,{'numeric'},{'real','finite','scalar','positive'});
    region=region(:).';zrange=zrange(:).';
    if any(region(3:4)<=region(1:2))||zrange(2)<zrange(1)
        error('WPDesign:MosaicRegion','Use positive XY extents and Z max greater than or equal to Z min.');
    end
    c=struct('Diameter_um',0,'ImagingZoom',zoom,'TileOverlap',overlap, ...
        'ImagingPower_pct',power,'ImagingZStep_um',zstep,'ImagingFullZ',false, ...
        'ImagingFilePrefix','design-mosaic','RunId',char(datetime('now','Format','yyyyMMdd-HHmmss-SSS')));
    if overlapInMicrons,c.TileOverlap_um=overlap;c.TileOverlap=0;end
    if nargin>=8,c.ScanImageZ_um=zPositions;end
    % With zero padding, the existing rectangular tiler covers these bounds.
    plan=struct('A',[region(1:2) zrange(1)],'B',[region(3:4) zrange(2)],'Config',c);
    wpBuildChannelMosaic(plan,zoom,c.TileOverlap,false,zstep); % Validate before acquisition.
end
