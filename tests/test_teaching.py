import os
import tempfile
import unittest
import uuid
from pathlib import Path
from unittest.mock import patch

import teaching
from timeline import read, write


class TeachingTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        env = patch.dict(os.environ, DEX_CONFIG_DIR=tmp.name)
        env.start()
        self.addCleanup(env.stop)
        self.root = Path(tmp.name)
        self.id = str(uuid.uuid4()).upper()
        self.path = self.root / "tasks" / (self.id + ".json")
        self.path.parent.mkdir()
        write(self.path, {"id": self.id, "mode": "teach", "state": "queued"})
        evidence = self.root / "lessons" / self.id / "evidence"
        evidence.mkdir(parents=True)
        write(evidence / "timeline.json", {"session": {"id": self.id}, "speech": [{"text": "库存", "startMs": 120, "endMs": 650}],
                                           "frames": [{"ms": 0}, {"ms": 750}]})
        self.recipe = {"name": "stock-limit", "description": "检查可用量", "inputs": "库存和申请数量",
                       "success": "检查通过", "steps": [{"target": "申请数量", "action": "核对数量",
                       "why": "数量不大于库存", "verify": "看分配回执", "onMismatch": "停止操作",
                       "beforeMs": 0, "afterMs": 750, "speech": 1}]}

    def test_recall(self):
        path = teaching.remember(self.id, self.recipe)
        self.assertIn("0–750 ms", path.read_text())
        self.assertIn("麦克风收音转写 1（120–650 ms）", path.read_text())
        self.assertEqual(path, teaching.remember(self.id, self.recipe))
        saved = list(teaching.learned())
        self.assertEqual(saved[0]["lesson"], self.id)
        self.assertFalse(saved[0]["validated"])
        self.assertEqual(read(path.with_name("recipe.json"))["recipe"], self.recipe)
        self.recipe["inputs"] = "变化"
        with self.assertRaises(ValueError):
            teaching.remember(self.id, self.recipe)

    def test_upgrade_cached_speech_and_distinguish_test_audio(self):
        folder = teaching.queued(self.id)
        write(folder / "session.json", {"id": self.id, "version": 1, "speech": "system", "audioOffsetMs": 0})
        write(folder / "events.json", [])
        write(folder / "transcript.json", [{"startMs": 120, "endMs": 650, "text": "检查库存"}])
        with patch("teaching.probe", side_effect=[(1, ["video"]), (1, ["audio"])]):
            data = teaching.prepare(self.id)
        self.assertIn("麦克风收音转写", data["speechContext"])
        cue = read(Path(data["timeline"]))["speech"][0]
        self.assertEqual((cue["source"], cue["startMs"], cue["endMs"]), ("microphone", 120, 650))
        self.assertIn("00:00:00,120 --> 00:00:00,650\n【麦克风收音转写】检查库存",
                      Path(data["subtitles"]).read_text())
        self.assertEqual(teaching.speech_origin({"speech": "test-fixture"})[0], "synthetic")

    def test_no_unseen_frame_or_utterance(self):
        for key, value in (("beforeMs", 10), ("afterMs", 0), ("speech", 2), ("onMismatch", "")):
            with self.subTest(key=key), self.assertRaises(ValueError):
                teaching.remember(self.id, {**self.recipe, "steps": [{**self.recipe["steps"][0], key: value}]})
        self.assertEqual(list(teaching.learned()), [])

    def test_no_cancelled_or_unrelated(self):
        for mode, state in (("inbox", "queued"), ("teach", "review"), ("teach", "cancelled")):
            self.path.unlink()
            write(self.path, {"id": self.id, "mode": mode, "state": state})
            with self.assertRaises(ValueError):
                teaching.remember(self.id, self.recipe)
        with self.assertRaises(ValueError):
            teaching.queued("../../outside")

    def test_sampling_covers_both_sides_and_limits_work(self):
        ticks = teaching.anchors(9, [{"startMs": 1000, "endMs": 2600}], [{"atMs": 4000}])
        self.assertTrue({0, 3, 12, 15, 18, 35}.issubset(ticks))
        many = teaching.anchors(3600, [], [{"atMs": 1000 * n} for n in range(3600)])
        self.assertEqual((len(many), many[0], many[-1]), (96, 0, 14399))

    def test_wait_ignores_existing_teaching_and_other_jobs(self):
        next_id = str(uuid.uuid4()).upper()
        def publish(_):
            write(self.path.parent / (next_id + ".json"), {"id": next_id, "mode": "teach", "state": "queued"})
            write(self.path.parent / "inbox.json", {"id": "other", "mode": "inbox", "state": "queued"})
        with patch("teaching.time.sleep", side_effect=publish):
            self.assertEqual(teaching.wait_next(), next_id)
