"""Exercise measured transforms and reject unbound/unfinished commissioning."""
import copy
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from calibration_inputs_tests import fixture
from prepare_hardware import build


class Preparation(unittest.TestCase):
    def inputs(self):
        c=fixture()
        c['Outputs']['YCalibration']=dict(c['Outputs']['YCalibration'],Channel=1)
        c['XY'].update(PositionValid=True,SessionID='capture-session',CoordinateReferenceID='capture-reference',
                       ZeroOffset_um=[-878,207],HardwareInfo=dict(Adapter='Prior',Model='XYStage'),
                       Settings=dict(SoftLimits_um=[[-41080,57809],[-32790,42993]]))
        c['Z']['WorkerConfiguration']['port']='COM8'
        for name in ('XDevice','BeamDevice'):
            c['Outputs'][name]=dict(Name='Dev1' if name=='XDevice' else 'Dev2',Serial='123',ProductType='test')
        e=dict(stageReference='live-reference',captureReference='capture-reference',transformsVerified=True,
               clockSource='/Dev2/ao/SampleClock',clockSink='/Dev1/PFI0',witnessCounter='Dev2/ctr0',
               witnessTerminal='/Dev2/PFI0',measuredOutputLagFrames=0,clockRouteVerified=True,
               outputTimingVerified=True,minimumVerified=True,crashBehaviorVerified=True,
               maximumWriteFrames=256,bufferFrames=1024,clockTimeoutMilliseconds=500,
               rampFrames=100,queuedBlocks=8,blankGuardFrames=100)
        s=dict(v=1,ok=True,ready=True,valid=True,moving=False,mode='hardware',reference='live-reference')
        return c,e,s

    def test_affine_coordinates_and_reference(self):
        c,e,s=self.inputs(); profile,service,manifest=build(c,e,s)
        self.assertIn('stage_x=1 -878 -41080 57809',profile)
        self.assertIn('stage_y=1 207 -32790 42993',profile)
        self.assertIn('stage_z=-1 15 -1000 1000',profile)
        self.assertIn('galvo_device=Dev1',profile)
        self.assertIn('beam_device=Dev2',profile)
        self.assertEqual(service['stageReference'],manifest['stageReference'])
        self.assertEqual(manifest['stageReference'],'live-reference')
        self.assertEqual(manifest['stageScale'],[1,1,-1])
        self.assertEqual(manifest['stageOffset'],[-878,207,15])

    def test_missing_evidence_and_stale_stage(self):
        c,e,s=self.inputs()
        for key in ('transformsVerified','clockRouteVerified','outputTimingVerified','minimumVerified','crashBehaviorVerified'):
            bad=copy.deepcopy(e); bad[key]=False
            with self.assertRaises(ValueError): build(c,bad,s)
        for key,value in [('reference','stale'),('mode','simulation'),('valid',False),('moving',True)]:
            bad=dict(s,**{key:value})
            with self.assertRaises(ValueError): build(c,e,bad)

    def test_zero_power_capture_preserves_minimum(self):
        c,e,s=self.inputs(); c['ScanSettings']['power_pct']=0
        profile,_,manifest=build(c,e,s)
        beam=next(line for line in profile.splitlines() if line.startswith('beam_voltages='))
        self.assertEqual([float(v) for v in beam.split('=')[1].split()],[0,0,0,1.15])
        self.assertEqual(manifest['scanSettings']['power_pct'],0)

    def test_generated_profile_with_production_validator(self):
        exe=Path(__file__).resolve().parents[2]/'build/scancontroller/Release/ScanController.exe'
        if not exe.is_file(): self.skipTest('Windows controller build unavailable')
        for power in (0,50):
            c,e,s=self.inputs(); c['ScanSettings']['power_pct']=power
            profile,service,_=build(c,e,s)
            with tempfile.TemporaryDirectory() as directory:
                root=Path(directory)
                (root/'commissioned.machine').write_text(profile)
                (root/'service.json').write_text(json.dumps(service))
                result=subprocess.run([str(exe),'--validate-hardware-config',str(root/'service.json')],
                                      capture_output=True,text=True,timeout=5)
                self.assertEqual(result.returncode,0,result.stdout+result.stderr)


if __name__=='__main__': unittest.main()
