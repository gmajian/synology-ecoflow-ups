"""Observe two NAS hosts from an independent machine with Python 3 and upsc."""
import argparse
import datetime
import ipaddress
import shutil
import socket
import subprocess
import time


def probe(host):
    try:
        with socket.create_connection((host, 445), timeout=1):
            return 'UP'
    except OSError:
        return 'DOWN'


def read(*args):
    try:
        result = subprocess.run(['upsc', *args], timeout=3, capture_output=True, text=True)
    except subprocess.TimeoutExpired:
        return 'TIMEOUT'
    if result.returncode:
        return 'ERROR ' + (result.stderr.strip() or 'unknown').splitlines()[-1]
    return ','.join(result.stdout.split())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ('primary', 'secondary'):
        parser.add_argument(name, type=ipaddress.IPv4Address)
    args = parser.parse_args()
    if not shutil.which('upsc'):
        parser.error('Install the NUT client tools first')
    host = str(args.primary)
    endpoint = 'ups@' + host
    while True:
        print('\n===', datetime.datetime.now().astimezone().isoformat(timespec='seconds'), '===')
        print('Primary SMB:', probe(host))
        print('Secondary SMB:', probe(str(args.secondary)))
        print('UPS Status:', read(endpoint, 'ups.status'))
        print('Battery:', read(endpoint, 'battery.charge'))
        print('UPS Clients:', read('-c', endpoint), flush=True)
        time.sleep(3)


if __name__ == '__main__':
    try:
        main()
    except KeyboardInterrupt:
        pass
