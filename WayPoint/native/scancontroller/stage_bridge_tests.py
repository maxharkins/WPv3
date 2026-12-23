import socket
import subprocess
import sys
import time
from pathlib import Path

def run(binary):
    with socket.socket() as s:
        s.bind(('127.0.0.1',0)); port=s.getsockname()[1]
    owner=Path(__file__).with_name('hardware_stage.py')
    process=subprocess.Popen([sys.executable,str(owner),'--simulate','--port',str(port)],stdout=subprocess.PIPE,stderr=subprocess.PIPE)
    try:
        assert b'device-simulation' in process.stdout.readline()
        # Wait for both simulated hardware children to initialize.
        end=time.monotonic()+10
        while time.monotonic()<end:
            with socket.create_connection(('127.0.0.1',port),timeout=2) as connection:
                connection.sendall(b'{"v":1,"op":"hello"}\n')
                if b'"ready":true' in connection.recv(4096): break
            time.sleep(.05)
        else: raise RuntimeError('Simulated stage owner did not become ready')
        subprocess.run([binary,str(port)],check=True,timeout=15)
    finally:
        process.terminate(); process.wait(timeout=5)

if __name__=='__main__': run(sys.argv[1])
