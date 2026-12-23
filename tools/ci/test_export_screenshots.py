import os
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


class ExportScreenshotsTests(unittest.TestCase):
    def export(self, outcome: str, job: str, files: tuple[str, ...], status: int = 0) -> subprocess.CompletedProcess:
        """Runs the script with an xcrun that writes these files, then exits with this status."""
        with tempfile.TemporaryDirectory() as folder:
            shots = Path(folder) / "shots"
            tool = Path(folder) / "xcrun"
            tool.write_text(f'#!/bin/sh\nmkdir -p "{shots}"\n' + "".join(f'touch "{shots}/{name}"\n' for name in files) + f"exit {status}\n")
            tool.chmod(0o755)
            done = subprocess.run(["bash", ROOT / "tools/ci/export_screenshots.sh", "result.xcresult", shots, outcome, job],
                                  env={**os.environ, "PATH": f"{folder}:{os.environ['PATH']}"}, capture_output=True, text=True)
            self.assertEqual({path.name for path in shots.iterdir()}, set(files))
            return done

    def test_passing_screen_tests_need_a_picture(self) -> None:
        self.assertEqual(self.export("success", "ui-app-1", ("a.png", "manifest.json")).returncode, 0)
        empty = self.export("success", "ui-app-1", ("manifest.json",))
        self.assertEqual(empty.returncode, 1)
        self.assertIn("::error::These tests saved no screenshots.", empty.stdout)

    def test_a_failed_export_fails_a_passing_run(self) -> None:
        for job in ("ui-small", "unit", "chosen"):
            broken = self.export("success", job, (), status=64)
            self.assertEqual(broken.returncode, 1, job)
            self.assertIn("::error::The screenshots could not be exported", broken.stdout)

    def test_a_failed_test_still_uploads_what_there_is(self) -> None:
        for files, status in ((("a.png",), 0), ((), 0), (("a.png",), 64)):
            self.assertEqual(self.export("failure", "ui-app-1", files, status).returncode, 0)

    def test_unit_tests_and_a_chosen_rerun_may_have_no_picture(self) -> None:
        for job in ("unit", "chosen"):
            self.assertEqual(self.export("success", job, ("manifest.json",)).returncode, 0, job)

    def test_the_iphone_workflow_uses_it(self) -> None:
        workflow = (ROOT / ".github/workflows/ios.yml").read_text()
        self.assertIn('bash "$RUNNER_TEMP/Products/export_screenshots.sh"', workflow)
        self.assertNotIn("xcresulttool", workflow)


if __name__ == "__main__":
    unittest.main()
