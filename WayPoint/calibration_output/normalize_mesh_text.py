from pathlib import Path
p=Path('app/helpers/wpDesignAblationPanel.m');s=p.read_bytes().decode('utf-8',errors='replace').replace('\ufffd','\u00b5');p.write_text(s,encoding='utf-8')
p=Path('calibration_output/fix_mesh_controls.py');s=p.read_text();s=s.replace('s=p.read_text()','s=p.read_text(encoding="utf-8")').replace('p.write_text(s)','p.write_text(s,encoding="utf-8")');p.write_text(s)
