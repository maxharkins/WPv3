import copy
import json
import os
import signal
from pathlib import Path
import socket
import subprocess
import sys
import time
import unittest
import uuid

from stage_worker import Engine, MicroManagerStage, SimulatedStage


CONFIG = dict(simulate=True, travel_limits_verified=True,
              settings=dict(SoftLimits_um=[[-1000, 1000], [-1000, 1000]], SettleTime_ms=10.0))


class WorkerTests(unittest.TestCase):
    def setUp(self):
        self.messages = []
        self.backend = SimulatedStage(CONFIG)
        self.engine = Engine(CONFIG, self.backend, self.messages.append)
        self.engine.initialize()
        self.send('connect')
        self.settle()

    def envelope(self, kind, payload=None):
        return dict(ProtocolVersion=1, ClientID='test', CommandID=str(uuid.uuid4()),
                    SessionID=self.engine.session, CommandType=kind, Payload=payload or {},
                    SettingsRevision=self.engine.state['SettingsRevision'])

    def send(self, kind, payload=None):
        e = self.envelope(kind, payload)
        self.engine.command(e)
        return e

    def settle(self):
        for _ in range(5):
            self.engine.poll()
            time.sleep(0.005)

    def result(self, e):
        return self.engine.ledger[e['CommandID']]['result']['Result']

    def test_move_dedup_and_relative_readback(self):
        self.assertEqual(self.backend.comp, 0)
        e = self.send('moveBy', {'Delta': [1, 2]})
        accepted = self.engine.ledger[e['CommandID']]['accepted']
        self.assertEqual(accepted['State']['TargetPosition'], [1, 2])
        self.engine.command(e)
        self.settle()
        self.assertEqual(self.result(e)['Status'], 'Succeeded')
        self.assertEqual(self.result(e)['CompletionQuality'], 'Verified')
        self.engine.command(e)
        self.assertEqual(self.backend.target, [1, 2])
        reused = copy.deepcopy(e)
        reused['Payload']['Delta'] = [20, 20]
        with self.assertRaises(ValueError):
            self.engine.command(reused)

    def test_acquisition_moves_queue_and_deduplicate(self):
        first = self.send('moveTo', {'Position': [1, 0]})
        queued = self.send('moveTo', {'Position': [2, 0], 'QueueDuringAcquisition': True})
        self.engine.command(queued)
        self.assertEqual(len(self.engine.deferred_moves), 1)
        self.settle()
        self.settle()
        self.assertEqual(self.result(first)['Status'], 'Succeeded')
        self.assertEqual(self.result(queued)['Status'], 'Succeeded')
        self.assertEqual(self.backend.target, [2, 0])

    def test_stop_discards_acquisition_queue(self):
        self.send('moveTo', {'Position': [500, 0]})
        queued = self.send('moveTo', {'Position': [2, 0], 'QueueDuringAcquisition': True})
        self.send('stop')
        self.settle()
        self.assertEqual(self.engine.deferred_moves, [])
        self.assertEqual(self.result(queued)['Code'], 'AcquisitionQueueCancelled')
        self.assertNotEqual(self.backend.target, [2, 0])

    def test_nonowner_cannot_discard_acquisition_queue(self):
        self.send('moveTo', {'Position': [500, 0]})
        self.send('moveTo', {'Position': [2, 0], 'QueueDuringAcquisition': True})
        stop = self.envelope('stop')
        stop['ClientID'] = 'intruder'
        self.engine.command(stop)
        self.assertEqual(self.result(stop)['Code'], 'NotOwner')
        self.assertEqual(len(self.engine.deferred_moves), 1)

    def test_limits_and_busy(self):
        e = self.send('moveTo', {'Position': [1001, 0]})
        self.assertEqual(self.result(e)['Code'], 'SoftLimit')
        self.send('moveTo', {'Position': [500, 500]})
        e = self.send('moveBy', {'Delta': [1, 2]})
        self.assertEqual(self.result(e)['Code'], 'Busy')

    def test_stop_and_lease(self):
        e = self.send('moveTo', {'Position': [500, 500]})
        stop = self.send('stop')
        self.settle()
        self.assertEqual(self.result(e)['Status'], 'Cancelled')
        self.assertEqual(self.result(stop)['Status'], 'Succeeded')
        e = self.send('moveTo', {'Position': [500, 500]})
        self.engine.lease -= 10
        self.settle()
        self.assertEqual(self.result(e)['Code'], 'LeaseExpired')
        self.assertIn('check failed at Engine.', self.result(e)['Message'])
        self.assertIsNone(self.engine.owner)

    def test_settings_and_old_session(self):
        e = self.send('configure', {'SpeedPercent': 50})
        self.assertEqual(self.result(e)['Status'], 'Rejected')
        e = self.envelope('moveTo', {'Position': [1, 2]})
        e['SessionID'] = 'old'
        self.engine.command(e)
        self.assertEqual(self.result(e)['Code'], 'SessionChanged')

    def test_socket_close_stops_active_move_and_releases_owner(self):
        e = self.send('moveTo', {'Position': [500, 500]})
        self.engine.command(dict(CommandType='clientGone', ClientID='test'))
        self.settle()
        self.assertIsNone(self.engine.owner)
        self.assertEqual(self.result(e)['Status'], 'Cancelled')
        self.assertEqual(self.result(e)['Code'], 'LeaseExpired')
        self.assertNotEqual(self.backend.position, [500, 500])

    def test_idle_owner_survives_callback_gap_until_socket_closes(self):
        self.assertEqual(self.engine.snapshot()['OwnerClientID'], 'test')
        self.engine.lease -= 10
        self.engine.poll()
        self.assertEqual(self.engine.snapshot()['OwnerClientID'], 'test')
        self.assertEqual(self.engine.state['ConnectionState'], 'Ready')
        self.engine.command(dict(CommandType='clientGone', ClientID='test'))
        self.assertIsNone(self.engine.owner)
        denied = self.send('moveTo', {'Position': [10, 20]})
        self.assertEqual(self.result(denied)['Code'], 'NotOwner')
        self.assertEqual(self.backend.target, [0, 0])
        connected = self.send('connect')
        handshake = self.engine.ledger[connected['CommandID']]['handshake']
        self.assertEqual(handshake['OwnerClientID'], 'test')
        self.assertEqual(self.backend.target, [0, 0])

    def test_timeout_and_disconnect(self):
        self.send('configure', {'MoveTimeout_s': 0.005})
        e = self.send('moveTo', {'Position': [500, 500]})
        self.settle()
        self.assertEqual(self.result(e)['Status'], 'TimedOut')
        self.assertIn('move deadline check failed at Engine.poll', self.result(e)['Message'])
        self.assertIn('elapsed', self.result(e)['Message'])
        self.assertIn('timeout 0.005 s', self.result(e)['Message'])
        e = self.send('disconnect')
        self.settle()
        self.assertEqual(self.result(e)['Status'], 'Succeeded')
        self.send('connect')
        self.assertEqual(self.engine.state['ConnectionState'], 'Ready')

    def test_connect_reapplies_comp(self):
        self.backend.comp = 10
        self.send('connect')
        self.assertEqual(self.backend.comp, 0)

    def test_comp_failure_prevents_handshake(self):
        def fail_comp():
            raise RuntimeError('COMPVerificationFailed')
        self.backend.set_comp_zero = fail_comp
        before = len(self.messages)
        e = self.send('connect')
        self.assertEqual(self.result(e)['Code'], 'COMPVerificationFailed')
        self.assertEqual(self.result(e)['Status'], 'Rejected')
        self.assertFalse(any(m['Type'] == 'Handshake' for m in self.messages[before:]))
        self.assertFalse(self.engine.state['PositionValid'])

    def test_delayed_lease_and_commands_cannot_renew_authority(self):
        old = time.monotonic() - 10
        self.engine.command(dict(CommandType='lease', ClientID='test', _ReceivedAt=old))
        self.assertEqual(self.engine.lease, old)
        e = self.envelope('moveTo', {'Position': [10, 10]})
        e['_ReceivedAt'] = old
        self.engine.command(e)
        self.assertEqual(self.result(e)['Code'], 'ClientLeaseExpired')
        self.assertEqual(self.backend.target, [0, 0])

    def test_cannot_expand_verified_travel_bounds(self):
        e = self.send('configure', {'SoftLimits_um': [[-2000, 2000], [-2000, 2000]]})
        self.assertEqual(self.result(e)['Status'], 'Rejected')
        self.assertEqual(self.engine.settings['SoftLimits_um'], [[-1000, 1000], [-1000, 1000]])

    def test_failed_comp(self):
        class Core:
            def setProperty(self, *args):
                self.args = args
            def getProperty(self, *args):
                return '1'
        core = Core()
        backend = MicroManagerStage(dict(initialization_audited_no_motion=True, xy_label='XY'), core)
        with self.assertRaisesRegex(RuntimeError, 'COMPVerificationFailed'):
            backend.set_comp_zero()
        self.assertEqual(core.args, ('XY', 'COMP', '0'))


class SocketTests(unittest.TestCase):
    def test_roundtrip(self):
        worker = Path(__file__).with_name('stage_worker.py')
        process = subprocess.Popen([sys.executable, str(worker), '--config', str(worker.with_name('simulator.json')), '--port', '0'], stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        try:
            ready = json.loads(process.stdout.readline())
            with socket.create_connection(('127.0.0.1', ready['Port']), timeout=3) as sock:
                stream = sock.makefile('rb')
                def write(m):
                    packet = dict(Token='waypoint-local-simulator-token', Message=m)
                    sock.sendall((json.dumps(packet)+'\n').encode())
                connect_id = str(uuid.uuid4())
                write(dict(ProtocolVersion=1, ClientID='socket-test', CommandID=connect_id,
                           SessionID='', CommandType='connect', Payload={}, SettingsRevision=0))
                received = []
                deadline = time.monotonic()+5
                while time.monotonic() < deadline:
                    nonce = str(uuid.uuid4())
                    write(dict(Type='Sync', ClientID='socket-test', Nonce=nonce))
                    reply = json.loads(stream.readline())
                    self.assertEqual(reply['Nonce'], nonce)
                    received.extend(reply['Messages'])
                    if any(m['Type']=='Handshake' for m in received):
                        break
                    time.sleep(0.02)
                handshake = next(m for m in received if m['Type']=='Handshake')
                self.assertEqual(handshake['CommandID'], connect_id)
                self.assertTrue(handshake['Validated'])
                self.assertGreaterEqual(handshake['SampleAge_s'], 0)
                if hasattr(signal, 'SIGSTOP'):
                    # Freeze only our simulated hardware child: the server must
                    # continue heartbeats while hardware sample age grows.
                    hardware_pid = handshake['State']['HardwareInfo']['HardwareProcessID']
                    os.kill(hardware_pid, signal.SIGSTOP)
                    try:
                        stalled = []
                        until = time.monotonic() + 1.2
                        while time.monotonic() < until:
                            write(dict(Type='Sync', ClientID='socket-test', Nonce=str(uuid.uuid4())))
                            stalled.extend(json.loads(stream.readline())['Messages'])
                            time.sleep(0.05)
                        self.assertTrue(any(m['Type'] == 'Heartbeat' for m in stalled))
                        self.assertTrue(any(m.get('SampleAge_s', 0) > 1 for m in stalled if 'State' in m))
                    finally:
                        os.kill(hardware_pid, signal.SIGCONT)

        finally:
            process.terminate()
            process.wait(timeout=5)
            process.stdout.close()
            process.stderr.close()


if __name__ == '__main__':
    unittest.main()
