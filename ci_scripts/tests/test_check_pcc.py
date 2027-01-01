import datetime
import importlib.util
import pathlib
import unittest

spec = importlib.util.spec_from_file_location('check_pcc', pathlib.Path(__file__).parents[1] / 'check_pcc.py')
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)


class PCCSigningTests(unittest.TestCase):
    def test_disabled(self):
        self.assertIn('disabled', m.validate({}, {}, None))

    def test_flag_alone_refused(self):
        with self.assertRaisesRegex(ValueError, 'disagree'):
            m.validate({'SAPrivateCloudCompute': 'YES'}, {}, None)

    def test_entitlement_alone_refused(self):
        with self.assertRaisesRegex(ValueError, 'disagree'):
            m.validate({}, {m.KEY: True}, None)

    def test_profile_required_and_identity_and_expiry_checked(self):
        info = {'SAPrivateCloudCompute': 'YES', 'CFBundleIdentifier': 'dev.pungme.superagent.ios'}
        signed = {m.KEY: True, 'application-identifier': 'TNNFV3EQZN.dev.pungme.superagent.ios'}
        with self.assertRaisesRegex(ValueError, 'missing'):
            m.validate(info, signed, None)
        profile = {'Entitlements': dict(signed), 'ExpirationDate': datetime.datetime.now() + datetime.timedelta(days=1)}
        self.assertIn('physical-device', m.validate(info, signed, profile))
        profile['Entitlements']['application-identifier'] = 'another.app'
        with self.assertRaisesRegex(ValueError, 'identity'):
            m.validate(info, signed, profile)
        profile['Entitlements'] = signed
        profile['ExpirationDate'] = datetime.datetime(2020, 1, 1)
        with self.assertRaisesRegex(ValueError, 'expired'):
            m.validate(info, signed, profile)

    def test_device_configuration_enables_pcc_but_simulator_does_not(self):
        root = pathlib.Path(__file__).parents[2]
        import plistlib
        ent = plistlib.loads((root / 'SuperAgent/SuperAgent.entitlements').read_bytes())
        self.assertIs(ent[m.KEY], True)
        config = (root / 'project.yml').read_text()
        self.assertIn('SA_PRIVATE_CLOUD_COMPUTE: "NO"', config)
        self.assertIn('"SA_PRIVATE_CLOUD_COMPUTE[sdk=iphoneos*]": "YES"', config)
