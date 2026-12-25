import json
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from timeline import compile_chain, merge, read, stamp, subtitles

ROOT = Path(__file__).resolve().parents[1]


class TimelineTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.path = self.root / "script.json"
        self.plan = read(ROOT / "examples/cache.json")
        self.step = self.plan["steps"][0]

    def compile(self):
        self.path.write_text(json.dumps(self.plan))
        return compile_chain(self.path)

    def test_examples(self):
        for name in ("cache", "stock-board"):
            self.assertTrue(compile_chain(ROOT / f"examples/{name}.json")["steps"])

    def test_no_hidden_commands(self):
        self.step["command"] = "click"
        with self.assertRaises(ValueError):
            self.compile()

    def test_rejects_bad_coordinates(self):
        for v in (float("nan"), True, 1, -0.01, "0"):
            self.step["point"] = [v, 0.3]
            with self.assertRaises(ValueError):
                self.compile()

    def test_broken_edge(self):
        self.plan["pages"]["read"]["edges"] = [[0, 99]]
        with self.assertRaises(ValueError):
            self.compile()

    def test_board_cannot_click(self):
        self.step["click"] = "before"
        with self.assertRaisesRegex(ValueError, "桌面"):
            self.compile()

    def test_switch_only_on_desktop(self):
        self.step["app"] = "local.fixture"
        with self.assertRaisesRegex(ValueError, "桌面"):
            self.compile()

    def test_missing_receipt(self):
        self.plan["pages"]["desk"] = {"kind": "desktop"}
        self.step.update(page="desk", click="missing")
        with self.assertRaisesRegex(ValueError, "第 1 步"):
            self.compile()

    def test_mismatched_app(self):
        self.plan["pages"]["desk"] = {"kind": "desktop"}
        self.step.update(page="desk", click=".", app="app-a")
        (self.root / "frame.json").write_text('{"bundle":"app-b"}')
        (self.root / "page.png").touch()
        with self.assertRaisesRegex(ValueError, "不一致"):
            self.compile()

    @patch("timeline.probe", return_value=(8, ["audio"]))
    def test_voice_sets_minimum_duration(self, _probe):
        (self.root / "a.wav").touch()
        self.step["audio"] = "a.wav"
        self.assertEqual(self.compile()["steps"][0]["seconds"], 8.25)

    def test_measured_caption_timing(self):
        self.assertEqual(stamp(59.9999), "00:01:00,000")
        self.assertIn("00:00:00,120 --> 00:00:03,870", subtitles([self.step], [0.12, 3.87]))

    def test_incomplete_take(self):
        (self.root / "chain.json").write_text(json.dumps(self.plan))
        (self.root / "timing.json").write_text("[0.1, 1.0]")
        with self.assertRaisesRegex(ValueError, "时间线"):
            merge(self.root)

    def test_permissions_checked_before_recording(self):
        self.plan["pages"]["desk"] = {"kind": "desktop"}
        self.step.update(page="desk", click=".", app="app-a")
        (self.root / "frame.json").write_text('{"bundle":"app-a"}')
        (self.root / "page.png").touch()
        self.compile()
        for flags, missing in [([], "--switch"), (["--switch"], "--desktop"),
                               (["--switch", "--desktop"], "--control")]:
            result = subprocess.run([ROOT / "dex", "record", self.path, self.root / "take", *flags],
                                    capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn(missing, result.stderr)
            self.assertFalse((self.root / "take").exists())

    def test_plugin_manifests(self):
        manifest = read(ROOT / "plugin.json")
        compat = read(ROOT / ".codex-plugin/plugin.json")
        self.assertEqual(compat["name"], manifest["name"])
        self.assertEqual(compat["version"], manifest["version"])
        self.assertEqual(compat["interface"], manifest["extensions"]["com.openai"]["interface"])
        self.assertEqual({p.parent.name for p in (ROOT / "skills").glob("*/SKILL.md")},
                         {"dex-browser", "dex-explain", "dex-produce", "dex-teach"})
