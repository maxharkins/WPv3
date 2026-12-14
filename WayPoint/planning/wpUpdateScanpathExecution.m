function plan=wpUpdateScanpathExecution(plan,speed,power)
% Change execution settings without slicing or changing local geometry.
    validateattributes(speed,{'numeric'},{'scalar','real','finite','positive'});
    validateattributes(power,{'numeric'},{'scalar','real','finite','>=',0,'<=',100});
    oldSpeed=plan.Config.ScanSpeed_mm_s;
    if speed~=oldSpeed&&isfield(plan.Tiles,'StrokeSpeeds')
        for t=1:numel(plan.Tiles)
            for z=1:numel(plan.Tiles(t).StrokeSpeeds)
                for s=1:numel(plan.Tiles(t).StrokeSpeeds{z})
                    speeds=plan.Tiles(t).StrokeSpeeds{z}{s};
                    if isfield(plan.Tiles,'StrokeExposureEdges')&& ...
                            numel(plan.Tiles(t).StrokeExposureEdges)>=z&& ...
                            numel(plan.Tiles(t).StrokeExposureEdges{z})>=s
                        mask=plan.Tiles(t).StrokeExposureEdges{z}{s};
                    else
                        assert(oldSpeed~=1000,'WPScan:LegacySpeed','Slice this legacy continuous plan again to distinguish exposure and travel speeds.');
                        mask=speeds==oldSpeed;
                        plan.Tiles(t).StrokeExposureEdges{z}{s}=mask;
                    end
                    speeds(mask)=speed;plan.Tiles(t).StrokeSpeeds{z}{s}=speeds;
                end
            end
        end
    end
    plan.Config.ScanSpeed_mm_s=speed;plan.Config.Power_pct=power;
    plan=wpEnableContinuousPlan(plan);
    plan.Estimate=wpEstimateChannelTime(plan);
end
