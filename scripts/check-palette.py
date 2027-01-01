#!/usr/bin/env python3
"""Targeted palette checks. Xcode 27 drops XCTest's special-key HID events;
use the installed Superagent simulator helper for actual arrows/Return instead.
Pass only a simulator assigned to this conversation by sim_list_devices/sim_boot.
"""
import argparse, http.server, json, os, pathlib, plistlib, secrets, subprocess, threading, time

p = argparse.ArgumentParser()
p.add_argument('--device', required=True)
p.add_argument('--result', required=True)
p.add_argument('--only', action='append')
p.add_argument('--xctestrun', help='a finished build-for-testing; nothing is compiled')
a = p.parse_args()
helper = pathlib.Path('/Applications/Superagent.app/Contents/Resources/siminput')
if not helper.is_file():
    raise SystemExit('Install Superagent with its Xcode 27 siminput helper first.')
token = secrets.token_hex(16)
app = 'dev.pungme.superagent.ios'

class Keyboard:
    """One helper for a whole test: each start plugs in a new keyboard, and a key in its first moment can get lost."""
    child = None
    def send(self, keys):
        if self.child is None or self.child.poll() is not None:
            self.child = subprocess.Popen([str(helper), '--udid', a.device], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
            self.sent = 0
            ready = json.loads(self.child.stdout.readline())
            if ready.get('type') != 'ready': raise RuntimeError(ready)
            time.sleep(1.5)
        for k in keys:
            self.sent += 1
            self.child.stdin.write(json.dumps({'usage': k['usage'], 'mods': k.get('mods', []), 'id': self.sent, 'type': 'key'}) + '\n'); self.child.stdin.flush()
            answer = json.loads(self.child.stdout.readline())
            if answer.get('ok') is not True: break
        return answer
    def close(self):
        if self.child is None: return
        self.child.stdin.close()
        try: self.child.wait(timeout=10)
        except subprocess.TimeoutExpired: self.child.kill(); self.child.wait()
        self.child = None
keyboard = Keyboard()

def sim(*args): return subprocess.run(['xcrun', 'simctl', *args], capture_output=True)
def empty_boxes():
    """Takes away the words the made-up chats (chat-0, chat-1 ...) kept in their message boxes. The app must not run."""
    home = sim('get_app_container', a.device, app, 'data').stdout.decode().strip()
    if not home: return
    prefs = f'{home}/Library/Preferences/{app}'
    kept = lambda: [k for k in plistlib.loads(sim('spawn', a.device, 'defaults', 'export', prefs, '-').stdout) if k.startswith('draft') and ':chat-' in k]
    for k in kept(): sim('spawn', a.device, 'defaults', 'delete', prefs, k)
    if kept(): raise RuntimeError(f'still there: {kept()}')

class Keys(http.server.BaseHTTPRequestHandler):
    def log_message(self, *_): pass
    def do_POST(self):
        if self.path != '/' + token:
            self.send_error(404); return
        command = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        if command.get('empty'):
            # Unplugged too: a test by touch has no keyboard.
            keyboard.close(); empty_boxes(); answer = {'ok': True}
        else:
            # One key, or a burst of them, as fast as someone types.
            keys = command.get('keys') or [command]
            if any(k.get('usage') not in [*range(4, 30), 40, 41, 81, 82] or k.get('mods', []) not in [[], [227]] for k in keys):
                self.send_error(400); return
            answer = keyboard.send(keys)
        self.send_response(200); self.end_headers(); self.wfile.write(json.dumps(answer).encode())
server = http.server.HTTPServer(('127.0.0.1', 0), Keys)
thread = threading.Thread(target=server.serve_forever, daemon=True); thread.start()
env = dict(os.environ, TEST_RUNNER_PALETTE_HID_URL=f'http://127.0.0.1:{server.server_port}/{token}')
only = a.only or ['SuperAgentTests/CommandPaletteRoutingTests', 'SuperAgentTests/CommandPaletteConductorTests',
                  'SuperAgentTests/WorkspaceConductorScopeTests', 'SuperAgentUITests/CommandPaletteScopeUITests']
try:
    what = ['-xctestrun', a.xctestrun, 'test-without-building'] if a.xctestrun else ['-project', 'SuperAgent.xcodeproj', '-scheme', 'SuperAgent', 'test', 'CODE_SIGNING_ALLOWED=NO']
    result = subprocess.run(['xcodebuild', *what, '-destination', 'platform=iOS Simulator,id=' + a.device,
        '-test-timeouts-enabled', 'YES', '-maximum-test-execution-time-allowance', '600',
        '-parallel-testing-enabled', 'NO', '-resultBundlePath', a.result] + ['-only-testing:' + t for t in only], env=env)
finally:
    server.shutdown(); server.server_close(); thread.join(); keyboard.close()
raise SystemExit(result.returncode)
