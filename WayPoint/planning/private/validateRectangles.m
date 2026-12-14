function rectangles = validateRectangles(rectangles)
    validateattributes(rectangles,{'numeric'},{'2d','ncols',4,'real','finite'});
    rectangles=double(rectangles);
    if any(rectangles(:,3:4)<=rectangles(:,1:2),'all')
        error('WPPlan:Rectangles','Rectangle bounds must have positive width and height.');
    end
end
