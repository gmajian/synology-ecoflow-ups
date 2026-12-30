"""Offline checks only. Never run the installer or change service state."""
import pathlib
import subprocess
import re
import shutil
import tempfile

script = pathlib.Path(__file__).resolve().parents[1] / 'river-nut.sh'
s = script.read_text()
parts = re.findall(r"<<'END_FILE'\n(.*?)\nEND_FILE", s, re.S)
assert len(parts) == 4
for shell in ('sh', 'bash'):
    for item in [s, *parts]:
        subprocess.run([shell, '-n'], input=item, text=True, check=True)
    fn = s[s.index('valid()'):s.index('show()')]
    for ip in ['10.1.2.3', '172.31.1.1', '192.168.5.20', '127.0.0.1',
               '172.32.1.1', '0.0.0.0', '10.1.2.333', '10.1.2.01', '10.1.2.3;id', '10.1.1.1\n1']:
        result = subprocess.run([shell, '-c', fn + 'valid "$1"', 'check', ip])
        assert (result.returncode == 0) == (ip in ['10.1.2.3','172.31.1.1','192.168.5.20']), ip
init, run, ready, start = [x.replace('@LAN@', '10.0.0.5') for x in parts]
assert '-aups -F' in init and 'ups@10.0.0.5' in ready
assert 'LISTEN 10.0.0.5 3493' in run and 'river-$action' in run
assert 'usbhid-ups' in run and '/volume' not in ''.join(parts)
units = dict(re.findall(r'''cat >"\$d/([^"]+)" <<'UNIT'\n(.*?)\nUNIT''', s, re.S))
assert 'WantedBy=safe-shutdown.target' in units['river-standby.service']
assert 'Before=safe-shutdown.service' in units['river-standby.service']
assert 'systemctl start "$standby"' not in s
if shutil.which('systemd-analyze'):
    with tempfile.TemporaryDirectory() as d:
        paths = []
        for name in ['river-primary.service', 'river-standby.service']:
            p = pathlib.Path(d) / name
            p.write_text(units[name] + '\n')
            paths.append(str(p))
        subprocess.run(['systemd-analyze','verify',*paths],check=True)
print('PASS: shell syntax, IPv4 validation, rendering, unit invariants')
