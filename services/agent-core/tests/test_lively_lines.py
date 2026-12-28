"""Greetings and questions get a livelier voice; everything else keeps its tone."""
import asyncio
import os
import unittest
from types import SimpleNamespace
from unittest.mock import AsyncMock, patch

os.environ.setdefault("ANIME_AGENT_WAKE_WORD", "0")

from agent_core import main as core
from agent_core import proactive_moments as moments
from agent_core.speech import VOICE_MOODS, SpeechClient, SpeechManager, part_mood, take_rank


class ToneTests(unittest.TestCase):
    def test_only_everyday_and_cheerful_questions_are_lifted(self):
        self.assertEqual(part_mood("", "你吃过饭了吗？"), "asking")
        self.assertEqual(part_mood("bright", "真的吗？！"), "bright")
        self.assertEqual(part_mood("bright", "“真的吗？”"), "asking")
        self.assertEqual(part_mood("", "我吃过了。"), "")
        self.assertEqual(part_mood("soft", "还疼吗？"), "soft")
        self.assertEqual(part_mood(VOICE_MOODS["angry"], "你又熬夜？"), "plain")

    def test_ready_made_lines(self):
        self.assertEqual(moments.line_mood("欢迎回来呀。"), "lively")
        self.assertEqual(moments.line_mood("早呀，睡得好吗？"), "asking")
        for line in (*moments.GREETINGS["深夜"], *moments.FILLER_LINES, *moments.LONG_WORK_LINES):
            self.assertEqual(moments.line_mood(line), "plain", line)

    def test_each_part_of_a_reply_gets_its_own_tone(self):
        said = []

        class Client:
            def synthesize(self, text, speed=1.0, mood=""):
                said.append((text, mood))
                return {"audioPath": "C:/x/1.wav", "durationMs": 10, "sampleRate": 32000}

        async def play(payload):
            await manager.notify_finished(payload["utteranceId"])

        manager = SpeechManager(Client(), play, AsyncMock(), completion_grace_seconds=5)
        asyncio.run(manager.speak("今天放晴了。\n要出去走走吗？"))
        self.assertEqual(said, [("今天放晴了。", ""), ("要出去走走吗？", "asking")])


class BestTakeTests(unittest.IsolatedAsyncioTestCase):
    def test_clear_words_come_before_a_lively_ending(self):
        slurred, flat, lifted = ({"clarity": c, "liveliness": e} for c, e in ((.7, 6.0), (.95, -1.0), (.9, 3.0)))
        self.assertIs(max((slurred, flat, lifted), key=take_rank), lifted)
        self.assertIs(max((slurred, {"clarity": .95}), key=take_rank)["clarity"], .95)

    def test_scores_reach_the_core_only_as_numbers(self):
        answer = {"ok": True, "audioPath": "a.wav", "durationMs": 9, "sampleRate": 32000, "clarity": 1, "liveliness": "high"}
        with patch("agent_core.speech._post_json", return_value=answer):
            audio = SpeechClient("http://127.0.0.1:1").synthesize("你好", 1.0, "lively")
        self.assertEqual(audio["clarity"], 1.0)
        self.assertNotIn("liveliness", audio)

    async def voice(self, line, takes, free=True, avatars=1):
        prepare = AsyncMock(side_effect=takes)
        with patch.object(core, "speech_manager", SimpleNamespace(prepare_farewell=prepare)), \
                patch.object(core, "_free_to_speak", return_value=free), \
                patch.object(core, "hub", SimpleNamespace(role_count=lambda role: avatars)):
            return await core._voice_line(line), prepare

    async def test_the_liveliest_of_several_takes_is_kept(self):
        takes = [{"clarity": 1.0, "liveliness": float(e)} for e in (0, 2, 4, 1, 3)]
        best, prepare = await self.voice("下午好呀。", takes)
        self.assertEqual(best["liveliness"], 4.0)
        self.assertEqual([c.args for c in prepare.await_args_list], [("下午好呀。", "lively")] * core.LINE_TAKES)

    async def test_an_older_service_that_rates_nothing_is_asked_once(self):
        take = {"audioPath": "a.wav"}
        best, prepare = await self.voice("下午好呀。", [take])
        self.assertIs(best, take)
        self.assertEqual(prepare.await_count, 1)

    async def test_it_stops_when_she_is_closed(self):
        best, prepare = await self.voice("下午好呀。", [{"clarity": 1.0}], free=False, avatars=0)
        self.assertIsNone(best)
        self.assertEqual(prepare.await_count, 1)


if __name__ == "__main__":
    unittest.main()
