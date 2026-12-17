"""Read-only PCC signing preflight: python3 ci_scripts/check_pcc.py path/to/SuperAgent.app.
Run on the exported device app before any upload. Never edits signing/account settings.
"""
import datetime
import plistlib
import subprocess
import sys
from pathlib import Path

KEY = 'com.apple.developer.private-cloud-compute'


def validate(info, signed, profile):
    enabled = str(info.get('SAPrivateCloudCompute', 'NO')).upper() in ('YES', 'TRUE')
    entitled = signed.get(KEY) is True
    if enabled != entitled:
        raise ValueError('PCC flag and signed entitlement disagree')
    if not enabled:
        return 'PCC disabled; no cloud response expected'
    if profile is None or profile.get('Entitlements', {}).get(KEY) is not True:
        raise ValueError('PCC missing from provisioning profile')
    identity = signed.get('application-identifier')
    expected = 'TNNFV3EQZN.' + info['CFBundleIdentifier']
    if identity != expected or profile['Entitlements'].get('application-identifier') != expected:
        raise ValueError('Signed app/profile identity mismatch')
    if profile.get('ExpirationDate', datetime.datetime.min) <= datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None):
        raise ValueError('Provisioning profile expired')
    return 'PCC signing ready; physical-device cloud response still required'


def main():
    app = Path(sys.argv[1])
    subprocess.run(['codesign', '--verify', '--strict', str(app)], check=True, capture_output=True)
    info = plistlib.loads((app / 'Info.plist').read_bytes())
    signed = plistlib.loads(subprocess.run(
        ['codesign', '-d', '--entitlements', ':-', str(app)], check=True, capture_output=True).stdout)
    embedded = app / 'embedded.mobileprovision'
    profile = plistlib.loads(subprocess.run(
        ['security', 'cms', '-D', '-i', str(embedded)], check=True, capture_output=True).stdout) if embedded.exists() else None
    print(validate(info, signed, profile))


if __name__ == '__main__':
    main()
