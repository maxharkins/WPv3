function testDesignBeamOverlap()
% Design spacing is independent of optical overlap.
    scene=WPDesignScene;
    scene.addChannel([0 0 150],[100 0 150],10);
    scene.addPolygon([0 0;20 0;20 20;0 20],[150 150],'Filled');
    scene.setPolygonFill(2,true);
    recipe=struct('PDT_ms',.5,'Power_pct',10,'XYResolution_um',.8, ...
        'ZStep_um',2,'TileOverlap_um',10);
    scene.setScanSettings(1,recipe);
    scene.setScanSettings(2,recipe);
    design=WPDesignController(scene);
    optics=struct('Zoom',1.3,'DeepFirst',true,'BeamWaist',.8,'BeamOverlap',0);
    design.prepare(recipe,optics);
    coarse=design.hScanPlan;
    optics.BeamOverlap=50;
    design.prepare(recipe,optics);
    fine=design.hScanPlan;
    for k=1:2
        assert(abs(coarse.Objects{k}.Sampling_um-.8)<1e-12);
        assert(abs(fine.Objects{k}.Sampling_um-.8)<1e-12);
        assert(fine.Objects{k}.Config.XYResolution_um==fine.Objects{k}.Sampling_um);
        assert(fine.Objects{k}.Segments==coarse.Objects{k}.Segments);
        assert(fine.Objects{k}.Estimate.Waveform_s==coarse.Objects{k}.Estimate.Waveform_s);
    end
    assert(fine.Duration_s==coarse.Duration_s);
    assert(scene.Objects{1}.ScanSettings.XYResolution_um==.8);
    fprintf('testDesignBeamOverlap passed\n');
end
