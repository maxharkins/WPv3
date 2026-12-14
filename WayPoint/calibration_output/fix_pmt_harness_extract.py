from pathlib import Path
p=Path('calibration_output/prepare_pmt_fix.py');s=p.read_text(encoding='utf-8').replace("r'^        function '+re.escape(name)+r'\\b'","r'^        function (?:\\[[^\\]]*\\]=)?'+re.escape(name)+r'\\b'");p.write_bytes(s.encode('utf-8'))
