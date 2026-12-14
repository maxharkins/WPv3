classdef RunViewTestApp < StageTestApp
properties
Debug=true
hDesign
end
methods
function obj=RunViewTestApp(),obj.hDesign=WPDesignController();obj.hSI=StageTestSI([]);end
end
end
