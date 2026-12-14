from pathlib import Path
p=Path('app/helpers/wpDesignAblationPanel.m');b=p.read_bytes();print('doubleCR',b.count(b'\r\r\n'))
while b'\r\r\n' in b:b=b.replace(b'\r\r\n',b'\r\n')
p.write_bytes(b)
