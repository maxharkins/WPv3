from pathlib import Path
p=Path('calibration_output/prepare_pmt_fix.py');s=p.read_text(encoding='utf-8');needle="s=s.replace('        replyPending = false;'";s=s.replace(needle,"s=s.replace(\"'Terminator', obj.SERIAL_TERMINATOR);\",\"'Terminator', obj.SERIAL_TERMINATOR, 'Timeout', obj.SERIAL_TIMEOUT);\",1)\n"+needle,1);p.write_bytes(s.encode('utf-8'))
