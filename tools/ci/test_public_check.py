import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from tools.ci import public_check


class PublicCheckTests(unittest.TestCase):
    def test_local_board_test_flag_cannot_enter_build_inputs(self) -> None:
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            subprocess.run(["git", "init", "--quiet"], cwd=root, check=True)
            project = "ios/Coastal.xcodeproj/project.pbxproj"
            (root / ".gitignore").write_text("*.xcodeproj/\n")
            files = [
                "ios/included.yml",
                ".github/actions/build/action.yml",
                "tools/build.sh",
                "Package.swift",
                project,
            ]
            for name in files:
                path = root / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(b"-DCOASTAL_" + b"BOARD_TEST")
            subprocess.run(["git", "add", "--force", "--", project], cwd=root, check=True)
            with patch.object(public_check, "ROOT", root), self.assertRaises(SystemExit) as failure:
                public_check.main()
            for name in files:
                self.assertIn(name, str(failure.exception))
