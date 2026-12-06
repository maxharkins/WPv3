function testDesignScanSpeed()
    assert(.5/1==.5 && .5/10==.05 && .5/80==.00625);
    old=struct('XYResolution_um',.8,'PDT_ms',.01);
    recipe=wpDesignScanRecipe(old);assert(recipe.ScanSpeed_mm_s==80);
    old.ScanSpeed_mm_s=10;recipe=wpDesignScanRecipe(old);assert(recipe.ScanSpeed_mm_s==10);
    for speed=[0 -1 NaN Inf]
        failed=false;try,wpDesignScanRecipe(struct('ScanSpeed_mm_s',speed));catch,failed=true;end
        assert(failed);
    end
    theta=linspace(0,pi/2,101).';
    paths={[0 0;10 0],[0 0;3 4;5 7],[0 0;.01 0],[0 0;1.234 0],[cos(theta) sin(theta)]};
    for k=1:numel(paths)
        L=sum(vecnorm(diff(paths{k}),2,2));
        for spacing=[.1 .8 2]
            N=max(2,ceil(L/spacing));
            dt=wpScanSamplePeriod(L,N,10);
            assert(abs(N*dt-L/10000)<1e-12);
            assert(wpScanSamplePeriod(L,N,20)==dt/2);
        end
    end
    scene=WPDesignScene;scene.addCircle([0 0],15,[0 0]);scene.addCircle([40 0],15,[0 0]);
    scene.Objects{1}.ScanSettings=struct('XYResolution_um',.4,'PDT_ms',.02);
    legacy=scene.scanSettings(1,recipe);assert(legacy.ScanSpeed_mm_s==20);
    scene.setScanSettings(2,recipe);scene.groupScanSettings([1 2],recipe);
    saved=scene.snapshot();copy=WPDesignScene;copy.restore(saved);
    assert(isequal(copy.scanSettings(1,recipe),copy.scanSettings(2,recipe)));
    design=WPDesignController(scene);optics=struct('Zoom',1.3,'DeepFirst',true,'BeamWaist',.8);
    design.prepare(recipe,optics);coarse=design.hScanPlan.Objects{1};
    recipe.XYResolution_um=.4;scene.setScanSettings(1,recipe);assert(~design.PlanIsCurrent);
    design.prepare(recipe,optics);fine=design.hScanPlan.Objects{1};
    assert(fine.Sampling_um==.4 && fine.Config.ScanSpeed_mm_s==coarse.Config.ScanSpeed_mm_s);
    recipe.ScanSpeed_mm_s=20;scene.setScanSettings(1,recipe);assert(~design.PlanIsCurrent);
    design.prepare(recipe,optics);fast=design.hScanPlan.Objects{1};
    assert(abs(fast.Estimate.Traversal_s-fine.Estimate.Traversal_s/2)<1e-12);
    assert(fast.Estimate.Holds_s==fine.Estimate.Holds_s);
    scene.restore(saved);restored=scene.scanSettings(1,recipe);assert(restored.ScanSpeed_mm_s==10);
    fprintf('testDesignScanSpeed passed\n');
end
