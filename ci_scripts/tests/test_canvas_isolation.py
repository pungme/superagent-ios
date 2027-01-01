"""Compile the actual Canvas view with the device SDK, including Release checks.

SwiftUI may invoke Canvas.renderer on AsyncRenderer. A closure inheriting
View.body's MainActor isolation compiles successfully but traps on that thread.
This checks the emitted callback, rather than merely looking for an annotation.
Run: python3 -m unittest discover -s ci_scripts/tests -p test_canvas_isolation.py
"""
import pathlib
import re
import subprocess
import tempfile
import unittest


class CanvasIsolationTests(unittest.TestCase):
    def test_conductor_mark_renderer_has_no_executor_precondition(self):
        root = pathlib.Path(__file__).resolve().parents[2]
        source = (root / 'SuperAgent/Sources/Features/ConductorSidebarRow.swift').read_text()
        start = source.index('struct ConductorMark: View {')
        end = source.index('\n///', start)
        sdk = subprocess.check_output(
            ['xcrun', '--sdk', 'iphoneos', '--show-sdk-path'], text=True).strip()
        with tempfile.TemporaryDirectory() as folder:
            probe = pathlib.Path(folder) / 'ConductorMark.swift'
            probe.write_text('import SwiftUI\n' + source[start:end])
            for optimization in ['-Onone', '-O']:
                with self.subTest(optimization=optimization):
                    result = subprocess.run([
                        'xcrun', 'swiftc', '-swift-version', '6', optimization,
                        '-strict-concurrency=complete', '-parse-as-library',
                        '-target', 'arm64-apple-ios26.0', '-sdk', sdk,
                        '-emit-sil', str(probe),
                    ], capture_output=True, text=True, check=True)
                    self.assertIn('ConductorMark', result.stdout)
                    self.assertIn('Canvas', result.stdout)
                    self.assertIsNone(re.search(
                        r'function_ref @swift_task_(?:isCurrentExecutor|checkIsolated|checkExpectedExecutor)',
                        result.stdout),
                        'Canvas drawing must not require MainActor, even in Release')


if __name__ == '__main__':
    unittest.main()
