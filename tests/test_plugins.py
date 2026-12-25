import json
import os
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
PLUGIN = ROOT / "plugins/dex-computer-use"


def read(path):
    return json.loads(path.read_text())


class PluginTests(unittest.TestCase):
    def test_marketplace_payload(self):
        version = read(ROOT / "package.json")["version"]
        for host in ("codex", "claude", "trae"):
            meta = read(PLUGIN / f".{host}-plugin/plugin.json")
            self.assertEqual((meta["name"], meta["version"]), (PLUGIN.name, version))
        codex = read(ROOT / ".agents/plugins/marketplace.json")["plugins"][0]
        claude = read(ROOT / ".claude-plugin/marketplace.json")["plugins"][0]
        self.assertEqual(ROOT / codex["source"]["path"], PLUGIN)
        self.assertEqual(ROOT / claude["source"], PLUGIN)
        self.assertEqual(claude["version"], version)
        # A second root manifest changes TRAE's choice of loader.
        self.assertFalse((PLUGIN / "plugin.json").exists())
        pinned, digest = (PLUGIN / "runtime.lock").read_text().split()
        self.assertEqual(pinned, version)
        self.assertRegex(digest, r"^[a-f0-9]{64}$")
        for name in ("dex", "dex-mcp"):
            self.assertTrue(os.access(PLUGIN / name, os.X_OK))

    def test_plugin_skills_match_source(self):
        for pattern in ("skills/*/SKILL.md", "examples/*.json", "examples/*.html", "resources/Brand/light.svg"):
            files = {p.relative_to(ROOT): p.read_bytes() for p in ROOT.glob(pattern)}
            self.assertTrue(files)
            self.assertEqual(files, {p.relative_to(PLUGIN): p.read_bytes() for p in PLUGIN.glob(pattern)})
