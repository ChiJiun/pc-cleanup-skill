"""各處版本號一致，而且這個版本有發布說明。release-app.yml 在打包之前也會執行這個檔案。"""
import json
import re
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]


def text(rel):
    return (REPO / rel).read_text(encoding="utf-8-sig")


def found(rel, pattern):
    m = re.search(pattern, text(rel), re.M)
    return m.group(1) if m else None


class VersionTests(unittest.TestCase):
    def setUp(self):
        self.version = json.loads(text("app/src-tauri/tauri.conf.json"))["version"]

    def test_every_place_has_the_same_version(self):
        places = {
            ".claude-plugin/plugin.json": json.loads(text(".claude-plugin/plugin.json"))["version"],
            "app/package.json": json.loads(text("app/package.json"))["version"],
            "Cargo.toml": found("app/src-tauri/Cargo.toml", r'^version = "([^"]+)"'),
            "Cargo.lock": found("app/src-tauri/Cargo.lock", r'^name = "pc-cleanup"\nversion = "([^"]+)"'),
            "common.ps1": found("skills/pc-cleanup/scripts/windows/common.ps1", r"^\$script:PccVersion = '([^']+)'"),
            "pcclib": found("skills/pc-cleanup/scripts/unix/pcclib/__init__.py", r'^VERSION = "([^"]+)"'),
        }
        self.assertEqual(places, dict.fromkeys(places, self.version))

    def test_release_notes_name_every_published_file(self):
        notes = text(f"docs/releases/{self.version}.md")
        for f in ("windows-x64-setup.exe", "windows-x64-portable.exe", "windows-x64-cli.exe", "linux-x64.AppImage", "linux-x64.deb", "macos-universal.dmg"):
            self.assertIn(f"pc-cleanup-{self.version}-{f}", notes)
            self.assertIn(f"pc-cleanup-{self.version}-{f}", text("README.md"))
            self.assertIn(f"pc-cleanup-{self.version}-{f}", text("README.zh-TW.md"))


if __name__ == "__main__":
    unittest.main()
