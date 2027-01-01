#!/usr/bin/env python3
"""Targeted palette checks. Xcode 27 drops XCTest's special-key HID events;
use the installed Superagent simulator helper for actual arrows/Return instead.
Pass only a simulator assigned to this conversation by sim_list_devices/sim_boot.
"""
import argparse, http.server, json, os, pathlib, secrets, subprocess, threading

p = argparse.ArgumentParser()
p.add_argument('--device', required=True)
p.add_argument('--result', required=True)
p.add_argument('--only', action='append')
a = p.parse_args()
helper = pathlib.Path('/Applications/Superagent.app/Contents/Resources/siminput')
if not helper.is_file():
    raise SystemExit('Install Superagent with its Xcode 27 siminput helper first.')
token = secrets.token_hex(16)
class Keys(http.server.BaseHTTPRequestHandler):
    def log_message(self, *_): pass
    def do_POST(self):
        if self.path != '/' + token:
            self.send_error(404); return
        command = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        # One key, or a burst of them through one helper, as fast as someone types.
        keys = command.get('keys') or [command]
        if any(k.get('usage') not in [*range(4, 30), 40, 41, 81, 82] or k.get('mods', []) not in [[], [227]] for k in keys):
            self.send_error(400); return
        child = subprocess.Popen([str(helper), '--udid', a.device], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        try:
            ready = json.loads(child.stdout.readline())
            if ready.get('type') != 'ready': raise RuntimeError(ready)
            for n, k in enumerate(keys):
                child.stdin.write(json.dumps({'usage': k['usage'], 'mods': k.get('mods', []), 'id': n + 1, 'type': 'key'}) + '\n'); child.stdin.flush()
                answer = json.loads(child.stdout.readline())
                if answer.get('ok') is not True: break
            self.send_response(200); self.end_headers(); self.wfile.write(json.dumps(answer).encode())
        finally:
            child.stdin.close()
            try: child.wait(timeout=10)
            except subprocess.TimeoutExpired: child.kill(); child.wait()
server = http.server.HTTPServer(('127.0.0.1', 0), Keys)
thread = threading.Thread(target=server.serve_forever, daemon=True); thread.start()
env = dict(os.environ, TEST_RUNNER_PALETTE_HID_URL=f'http://127.0.0.1:{server.server_port}/{token}')
only = a.only or ['SuperAgentTests/CommandPaletteRoutingTests', 'SuperAgentTests/CommandPaletteConductorTests',
                  'SuperAgentTests/WorkspaceConductorScopeTests', 'SuperAgentUITests/CommandPaletteScopeUITests']
try:
    result = subprocess.run(['xcodebuild', '-project', 'SuperAgent.xcodeproj', '-scheme', 'SuperAgent',
        '-destination', 'platform=iOS Simulator,id=' + a.device, 'test', 'CODE_SIGNING_ALLOWED=NO',
        '-parallel-testing-enabled', 'NO', '-resultBundlePath', a.result] + ['-only-testing:' + t for t in only], env=env)
finally:
    server.shutdown(); server.server_close(); thread.join()
raise SystemExit(result.returncode)
