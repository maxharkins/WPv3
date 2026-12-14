from pathlib import Path
p=Path('app/helpers/wpDesignAblationPanel.m');s=p.read_text(encoding='utf-8');lines=[line for line in s.splitlines() if line.strip()];s='\n'.join(lines)+'\n';s=s.replace('\n    function','\n\n    function');p.write_bytes(s.encode('utf-8'))
