import copy
import math
import unittest
from calibration_inputs import interpret, matrix, multiply, inverse


def fixture():
    unit=matrix([])
    relative=matrix([]); relative[2][3]=-20
    absolute=matrix([]); absolute[2][3]=5
    scale=matrix([]); scale[2][2]=-1
    galvo=dict(positionLUT=[],Device="Dev1",Channel=0,voltsPerDistance=.5,
               distanceVoltsOffset=0,travelRange=[-10,10],AORange=[-10,10])
    return dict(Version=1,ObjectiveId="test",Z=dict(AxisMap=[1,2,3],StepsPerMicron=100,
        hCSSampleRelative=relative,hCSSampleAbsolute=absolute,hCSAlignment=unit,
        hCSRotation=[],hCSAxesScaling=scale,WorkerConfiguration=dict(minSteps=-100000,maxSteps=100000)),
        Outputs=dict(Model=dict(a1=math.pi/180*.02,a3=0,c2=0),XCalibration=galvo,YCalibration=galvo,
            BeamCalibration=dict(Device="Dev2",Channel=1,powerFractionLimit=.4,
                powerFraction2ModulationVoltLut=[],powerFraction2ModulationVoltLutDefault=[[0,0],[1,1.15]],
                outputRange_V=[0,1.15]),BeamLead_s=15e-6),
        XY=dict(PositionValid=False,SessionID="",CoordinateReferenceID="",ZeroOffset_um=[0,0]),
        Commissioning=dict(ClockRouteVerified=False),
        ScanSettings=dict(scan_speed_mm_s=100,scan_hatch_spacing_um=1,power_pct=50))


class Inputs(unittest.TestCase):
    def test_inverse_and_captured_mapping(self):
        c=fixture(); r=interpret(c)
        self.assertEqual(r["z"]["sampleToControllerMicronsScale"],-1)
        self.assertEqual(r["z"]["sampleToControllerMicronsOffset"],15)
        self.assertAlmostEqual(r["galvos"][0]["voltsPerMicron"],.01)
        self.assertAlmostEqual(r["beam"]["exposureCommandVolts"],.46)
        self.assertEqual(r["beam"]["leadSamples"],2)
        self.assertFalse(r["xy"]["referenceValid"])
        self.assertIsNone(r["xy"]["userToControllerOffsetUm"])
        self.assertFalse(r["hardwareStartAllowed"])
        transform=c["Z"]["hCSSampleRelative"]
        self.assertEqual(multiply(transform,inverse(transform)),matrix([]))

    def test_unrepresentable_calibration_is_rejected(self):
        for change in (lambda c:c["Z"].update(AxisMap=[3,2,1]),
                       lambda c:c["Z"]["hCSSampleRelative"][2].__setitem__(0,.1),
                       lambda c:c["Outputs"]["Model"].update(a3=.1),
                       lambda c:c["Outputs"]["XCalibration"].update(positionLUT=[[0,0],[1,1]])):
            c=copy.deepcopy(fixture()); change(c)
            with self.assertRaises(ValueError):
                interpret(c)


if __name__=="__main__":
    unittest.main()
