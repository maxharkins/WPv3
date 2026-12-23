"""Build local machine/service/export files from capture and commissioning evidence.

Reads the live stage position only; never claims authority, moves or opens DAQ.
Evidence must identify the live reference and confirm the captured transforms.
"""
import argparse
import hashlib
import json
import math
from pathlib import Path
import re
import socket
import subprocess
import tempfile
from calibration_inputs import interpret


def live_position(port):
    with socket.create_connection(('127.0.0.1', port), timeout=2) as connection:
        connection.sendall(b'{"v":1,"op":"position"}\n')
        with connection.makefile('rb') as stream:
            raw = stream.readline(4097)
    if len(raw)>4096 or not raw.endswith(b'\n'):
        raise ValueError('Invalid bounded stage reply')
    return json.loads(raw)


def build(capture, evidence, stage):
    r=interpret(capture)
    if not r['xy']['referenceValid']:
        raise ValueError('Capture has no valid XY transform')
    for key in ('ok','ready','valid'):
        if stage.get(key) is not True:
            raise ValueError('Fresh ready hardware position required: '+key)
    if stage.get('v')!=1 or stage.get('mode')!='hardware' or stage.get('moving') is not False:
        raise ValueError('Hardware standstill required')
    reference=stage['reference']
    if not re.fullmatch(r'[A-Za-z0-9_-]+',reference):
        raise ValueError('Invalid live reference')
    if evidence['stageReference']!=reference or evidence['captureReference']!=r['xy']['reference']:
        raise ValueError('Evidence does not bind this capture to the live reference')
    for key in ('transformsVerified','clockRouteVerified','outputTimingVerified','minimumVerified','crashBehaviorVerified'):
        if evidence.get(key) is not True:
            raise ValueError('Missing commissioning evidence: '+key)
    def numeric(value):
        if type(value) not in (int,float) or not math.isfinite(value):
            raise ValueError('Nonfinite or invalid numeric measurement')
        return format(value,'.17g')
    def axis(*values):
        return ' '.join(numeric(v) for v in values)
    outputs=capture['Outputs']; z=r['z']; xy=capture['XY']
    profile=dict(version=1,profile_source='Captured calibration and explicit commissioning evidence',frame=reference,
        xy_device=xy['HardwareInfo']['Adapter']+' '+xy['HardwareInfo']['Model'],
        z_device=capture['Z']['WorkerConfiguration']['port'],
        galvo_device=outputs['XDevice']['Name'],beam_device=outputs['BeamDevice']['Name'],
        x_ao=r['galvos'][0]['channel'],y_ao=r['galvos'][1]['channel'],beam_ao=r['beam']['channel'],
        clock_source=evidence['clockSource'],clock_sink=evidence['clockSink'],
        stage_calibration='Captured sample/user to controller microns; evidence confirms live reference',
        galvo_calibration='Captured affine objective and scanner calibration',
        beam_calibration='Captured beam command at selected power; commissioned minimum',
        stage_x=axis(1,r['xy']['userToControllerOffsetUm'][0],*xy['Settings']['SoftLimits_um'][0]),
        stage_y=axis(1,r['xy']['userToControllerOffsetUm'][1],*xy['Settings']['SoftLimits_um'][1]),
        stage_z=axis(z['sampleToControllerMicronsScale'],z['sampleToControllerMicronsOffset'],
                     *(v/z['stepsPerMicron'] for v in z['rawStepLimits'])),
        beam_voltages=axis(r['beam']['minimumCommandVolts'],r['beam']['exposureCommandVolts'],
                           *outputs['BeamCalibration']['outputRange_V']),
        maximum_sample_rate_hz=numeric(r['sampleRateHz']))
    for name,g,raw in zip(('galvo_x','galvo_y'),r['galvos'],(outputs['XCalibration'],outputs['YCalibration'])):
        limits=sorted(d*raw['voltsPerDistance']+g['offsetVolts'] for d in g['travelDegrees'])
        profile[name]=axis(g['voltsPerMicron'],g['offsetVolts'],
                           max(limits[0],g['outputLimitsVolts'][0]),min(limits[1],g['outputLimitsVolts'][1]))
    for value in profile.values():
        if any(c in str(value) for c in '\r\n='):
            raise ValueError('Invalid profile field')
    service=dict(v=1,machine='commissioned.machine',stageReference=reference,
        xySerial=outputs['XDevice']['Serial'],beamSerial=outputs['BeamDevice']['Serial'],
        xyModel=outputs['XDevice']['ProductType'],beamModel=outputs['BeamDevice']['ProductType'])
    for key in ('witnessCounter','witnessTerminal','measuredOutputLagFrames','clockRouteVerified',
                'outputTimingVerified','minimumVerified','crashBehaviorVerified','maximumWriteFrames',
                'bufferFrames','clockTimeoutMilliseconds','rampFrames','queuedBlocks'):
        service[key]=evidence[key]
    guard=evidence['blankGuardFrames']
    if type(guard) is not int or not 0<guard<=1000000:
        raise ValueError('Invalid commissioned blank guard')
    manifest=dict(v=1,hardwareStartAllowed=True,stageReference=reference,
        objectiveId=capture['ObjectiveId'],scanSettings=capture['ScanSettings'],
        stageScale=[1,1,z['sampleToControllerMicronsScale']],
        stageOffset=[*r['xy']['userToControllerOffsetUm'],z['sampleToControllerMicronsOffset']],
        sampleRateHz=r['sampleRateHz'],leadSamples=r['beam']['leadSamples'],blankGuardFrames=guard)
    return '\n'.join(f'{k}={v}' for k,v in profile.items())+'\n',service,manifest


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('capture',type=Path); p.add_argument('evidence',type=Path)
    p.add_argument('output',type=Path); p.add_argument('--stage-port',type=int,default=48323)
    p.add_argument('--controller',type=Path,required=True)
    a=p.parse_args()
    raw=a.capture.read_bytes(); evidence_raw=a.evidence.read_bytes()
    stage=live_position(a.stage_port)
    profile,service,manifest=build(json.loads(raw),json.loads(evidence_raw),stage)
    # Let the production parser validate all timing, routing and numeric bounds
    # before publishing anything. No driver or device access occurs here.
    with tempfile.TemporaryDirectory() as directory:
        root=Path(directory)
        (root/'commissioned.machine').write_text(profile,encoding='utf-8')
        (root/'service.json').write_text(json.dumps(service),encoding='utf-8')
        subprocess.run([str(a.controller.resolve()),'--validate-hardware-config',str(root/'service.json')],check=True)
    manifest['captureSha256']=hashlib.sha256(raw).hexdigest()
    manifest['evidenceSha256']=hashlib.sha256(evidence_raw).hexdigest()
    a.output.mkdir()  # New directory required; never overwrite a running configuration.
    (a.output/'commissioned.machine').write_text(profile,encoding='utf-8')
    for name,value in (('service.json',service),('export.json',manifest),('stage-position.json',stage)):
        (a.output/name).write_text(json.dumps(value,indent=2)+'\n',encoding='utf-8')
    print('Validated configuration written to '+str(a.output))


if __name__=='__main__':
    main()
