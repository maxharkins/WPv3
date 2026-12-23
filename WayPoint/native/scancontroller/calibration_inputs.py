"""Validate/interpret captured settings without opening devices or enabling output."""
import argparse
import hashlib
import json
import math
from pathlib import Path


def matrix(value):
    if value==[]:
        return [[float(i==j) for j in range(4)] for i in range(4)]
    if len(value)!=4 or any(len(row)!=4 for row in value) or any(
            type(x) not in (int,float) or not math.isfinite(x) for row in value for x in row):
        raise ValueError("Invalid captured coordinate matrix")
    return value


def multiply(a,b):
    return [[sum(a[i][k]*b[k][j] for k in range(4)) for j in range(4)] for i in range(4)]


def inverse(a):
    aug=[list(row)+[float(i==j) for j in range(4)] for i,row in enumerate(a)]
    for j in range(4):
        pivot=max(range(j,4),key=lambda i:abs(aug[i][j]))
        if abs(aug[pivot][j])<1e-12:
            raise ValueError("Singular captured coordinate matrix")
        aug[j],aug[pivot]=aug[pivot],aug[j]
        factor=aug[j][j]
        aug[j]=[v/factor for v in aug[j]]
        for i in range(4):
            if i!=j:
                factor=aug[i][j]
                aug[i]=[x-factor*y for x,y in zip(aug[i],aug[j])]
    return [row[4:] for row in aug]


def interpret(capture):
    if capture["Version"]!=1:
        raise ValueError("Unsupported capture version")
    z=capture["Z"]
    if z["AxisMap"]!=[1,2,3]:
        raise ValueError("Motor axis mapping needs a dedicated adapter")
    # ScanImage's sample system descends through AntiAlignment,
    # AntiRotation and AntiScaling to AxesPosition. Dynamic motor-position
    # transforms and the separate microscope XY motor are not frozen here.
    transform=matrix(z["hCSSampleRelative"])
    for name in ("hCSSampleAbsolute",):
        transform=multiply(matrix(z[name]),transform)
    for name in ("hCSAlignment","hCSRotation","hCSAxesScaling"):
        transform=multiply(inverse(matrix(z[name])),transform)
    if any(abs(transform[2][i])>1e-10 for i in (0,1)) or abs(transform[2][2])<1e-12:
        raise ValueError("Z mapping couples XY; an affine single-axis adapter is insufficient")
    if any(abs(x-y)>1e-10 for x,y in zip(transform[3],[0,0,0,1])):
        raise ValueError("Non-affine motor transform")
    steps=z["StepsPerMicron"]
    if steps!=100:
        raise ValueError("This adapter must be reviewed for a different raw Z scale")
    outputs=capture["Outputs"]
    model=outputs["Model"]
    if model["a3"]!=0 or model["c2"]!=0:
        raise ValueError("Nonlinear objective model needs an explicit waveform adapter")
    galvos=[]
    for name in ("XCalibration","YCalibration"):
        axis=outputs[name]
        if axis["positionLUT"]:
            raise ValueError("A nonempty galvo LUT must be preserved by a table adapter")
        galvos.append(dict(channel=f'{axis["Device"]}/ao{axis["Channel"]}',
                           voltsPerMicron=model["a1"]*180/math.pi*axis["voltsPerDistance"],
                           offsetVolts=axis["distanceVoltsOffset"],travelDegrees=axis["travelRange"],
                           outputLimitsVolts=axis["AORange"]))
    beam=outputs["BeamCalibration"]
    lut=beam["powerFraction2ModulationVoltLut"] or beam["powerFraction2ModulationVoltLutDefault"]
    if len(lut)<2 or any(lut[i][0]>=lut[i+1][0] for i in range(len(lut)-1)):
        raise ValueError("Invalid beam calibration table")
    def voltage(fraction):
        fraction=min(fraction,beam["powerFractionLimit"])
        i=next((i for i in range(len(lut)-1) if fraction<=lut[i+1][0]),len(lut)-2)
        a,b=lut[i],lut[i+1]
        value=a[1]+(fraction-a[0])*(b[1]-a[1])/(b[0]-a[0])
        return max(beam["outputRange_V"][0],min(beam["outputRange_V"][1],value))
    xy=capture["XY"]
    reference_valid=bool(xy["PositionValid"] and xy["SessionID"] and xy["CoordinateReferenceID"])
    blockers=[]
    if not reference_valid:
        blockers.append("XY was disconnected or invalid: no coordinate reference may be inferred from its default zero offset")
    for key,value in capture["Commissioning"].items():
        if value is not True:
            blockers.append("Physical commissioning missing: "+key)
    settings=capture["ScanSettings"]
    rate=settings["scan_speed_mm_s"]*1000/settings["scan_hatch_spacing_um"]
    return dict(version=1,hardwareStartAllowed=False,blockers=blockers,
                note="Validated input interpretation; runtime integration and physical commissioning are still required.",
                objective=capture["ObjectiveId"],sampleRateHz=rate,
                xy=dict(referenceValid=reference_valid,reference=xy["CoordinateReferenceID"],
                        userToControllerOffsetUm=xy["ZeroOffset_um"] if reference_valid else None),
                z=dict(sampleToControllerMicronsScale=transform[2][2],
                       sampleToControllerMicronsOffset=transform[2][3],stepsPerMicron=steps,
                       rawStepLimits=[z["WorkerConfiguration"]["minSteps"],z["WorkerConfiguration"]["maxSteps"]]),
                galvos=galvos,beam=dict(channel=f'{beam["Device"]}/ao{beam["Channel"]}',
                    minimumCommandVolts=voltage(0),exposureCommandVolts=voltage(settings["power_pct"]/100),
                    requestedLeadSeconds=outputs["BeamLead_s"],leadSamples=math.floor(outputs["BeamLead_s"]*rate+.5)))


if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("capture",type=Path); p.add_argument("output",type=Path)
    a=p.parse_args()
    raw=a.capture.read_bytes()
    report=interpret(json.loads(raw))
    report["sourceSha256"]=hashlib.sha256(raw).hexdigest()
    with a.output.open("x",encoding="utf-8") as stream:
        json.dump(report,stream,indent=2); stream.write("\n")
    print(json.dumps(report,indent=2))
