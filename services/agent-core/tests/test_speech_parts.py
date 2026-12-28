"""Streaming multi-part speech, wake busy-suppression, and session-switch interrupts."""
from __future__ import annotations

import asyncio
import os
import tempfile
import unittest
from pathlib import Path

os.environ.setdefault("ANIME_AGENT_WAKE_WORD", "0")

from agent_core import main as core
from agent_core.speech import SpeechManager, SpeechUnavailable, split_reply_into_parts
from agent_core.storage import MemoryStore
try:
    from test_speech_ws import FakeSpeechClient, ScriptedProvider, _collect_until
except ImportError:  # module-path execution: fall back to package-relative import
    from tests.test_speech_ws import FakeSpeechClient, ScriptedProvider, _collect_until


def _run(coro):
    return asyncio.run(coro)


class SplitterTests(unittest.TestCase):
    def test_strong_punctuation_splits_and_stays_attached(self) -> None:
        self.assertEqual(split_reply_into_parts("你好。今天天气很好！", 7), ["你好。", "今天天气很好！"])

    def test_short_neighbours_share_one_breath(self) -> None:
        self.assertEqual(split_reply_into_parts("你好。今天天气很好！"), ["你好。今天天气很好！"])

    def test_first_breath_closes_early_and_later_ones_fill_up(self) -> None:
        text = "好呀！那我们出发吧。路上慢一点哦。到了告诉我。今天外面有点冷，记得多穿一件。"
        self.assertEqual(split_reply_into_parts(text),
                         ["好呀！那我们出发吧。", "路上慢一点哦。到了告诉我。今天外面有点冷，记得多穿一件。"])

    def test_first_breath_stays_short_even_when_the_second_sentence_is_long(self) -> None:
        text = "好呀！" + "一" * 30 + "。"
        self.assertEqual(split_reply_into_parts(text), ["好呀！", "一" * 30 + "。"])

    def test_runs_of_marks_stay_whole(self) -> None:
        self.assertEqual(split_reply_into_parts("真的吗？！太好了……"), ["真的吗？！太好了……"])
        self.assertEqual(split_reply_into_parts("他说“快走！”然后就跑远了，谁也没追上。", 12),
                         ["他说“快走！”", "然后就跑远了，", "谁也没追上。"])

    def test_hesitation_does_not_end_the_sentence(self) -> None:
        self.assertEqual(split_reply_into_parts("我……我还以为你忘了呢，真的。"), ["我……我还以为你忘了呢，真的。"])

    def test_marks_alone_are_never_voiced(self) -> None:
        self.assertEqual(split_reply_into_parts("……"), [])
        self.assertEqual(split_reply_into_parts("？！\n好。\n……"), ["好。"])

    def test_nothing_is_lost_or_reordered(self) -> None:
        text = "嗯，我在。刚才那句……你是认真的吗？！如果是的话，我会很高兴；如果不是，也没关系～反正今天能和你说这么多话，天依已经很满足啦！3.5度的天，10:30记得出门。"
        parts = split_reply_into_parts(text)
        self.assertEqual("".join(parts), text)
        self.assertTrue(all(len(part) <= 48 for part in parts))

    def test_newline_is_a_strong_break(self) -> None:
        self.assertEqual(split_reply_into_parts("第一行\n第二行"), ["第一行", "第二行"])

    def test_long_chunk_repacked_at_weak_punctuation(self) -> None:
        text = "她说明天要去公园，还有超市，然后回家，最后休息。"
        parts = split_reply_into_parts(text, 10)
        self.assertGreater(len(parts), 1)
        self.assertEqual("".join(parts), text)
        self.assertTrue(all(len(part) <= 12 for part in parts))

    def test_punct_free_text_hard_wrapped(self) -> None:
        self.assertEqual(split_reply_into_parts("a" * 100, 30), ["a" * 30, "a" * 30, "a" * 30, "a" * 10])

    def test_whitespace_only_text_gives_no_parts(self) -> None:
        self.assertEqual(split_reply_into_parts("   "), [])


class ScriptedStreamClient:
    def __init__(self, fail_on_call: int | None = None) -> None:
        self.calls: list[str] = []
        self._fail_on_call = fail_on_call

    def is_healthy(self) -> bool:
        return True

    def synthesize(self, text: str, speed: float = 1.0, mood: str = "") -> dict:
        self.calls.append(text)
        if self._fail_on_call is not None and len(self.calls) == self._fail_on_call:
            raise SpeechUnavailable("boom")
        index = len(self.calls)
        return {"audioPath": f"C:/x/{index}.wav", "durationMs": 10, "sampleRate": 32000}


def _make_manager(client: ScriptedStreamClient, auto_finish: bool):
    payloads: list[dict] = []
    stops: list[tuple[str, str]] = []
    holder: dict = {}

    async def on_speak(payload: dict) -> None:
        payloads.append(payload)
        if auto_finish:
            await holder["mgr"].notify_finished(payload["utteranceId"])

    async def on_interrupt(utterance_id: str, reason: str) -> None:
        stops.append((utterance_id, reason))

    holder["mgr"] = SpeechManager(
        client, on_speak=on_speak, on_interrupt=on_interrupt, completion_grace_seconds=5
    )
    return holder["mgr"], payloads, stops


THREE_PARTS = "第一句。\n第二句很长很长很长很长很长很长很长很长很长。\n第三句！"


class StreamingSpeechTests(unittest.TestCase):
    def test_multi_part_streams_same_utterance_id(self) -> None:
        client = ScriptedStreamClient()
        mgr, payloads, _stops = _make_manager(client, auto_finish=True)
        utt = _run(mgr.speak(THREE_PARTS, "r1"))
        self.assertEqual([p["partIndex"] for p in payloads], [0, 1, 2])
        self.assertEqual(payloads[0]["partCount"], 3)
        self.assertEqual(len({p["utteranceId"] for p in payloads}), 1)
        self.assertEqual(payloads[0]["text"], "第一句。")
        self.assertTrue(utt.done.is_set())
        self.assertEqual(len(client.calls), 3)

    def test_mood_reaches_every_part_and_everyday_speech_sends_none(self) -> None:
        heard: list[tuple] = []

        class MoodClient(ScriptedStreamClient):
            def synthesize(self, *args) -> dict:
                heard.append(args[2:])
                return super().synthesize(*args)

        mgr, _payloads, _stops = _make_manager(MoodClient(), auto_finish=True)
        _run(mgr.speak(THREE_PARTS, "r1", mood="soft"))
        _run(mgr.speak("好。", "r2"))
        self.assertEqual(heard, [("soft",)] * 3 + [()])

    def test_silence_alone_is_complete_without_audio(self) -> None:
        client = ScriptedStreamClient()
        mgr, payloads, _stops = _make_manager(client, auto_finish=True)
        utterance = _run(mgr.speak("……", "r1"))
        self.assertTrue(utterance.completed)
        self.assertEqual((client.calls, payloads), ([], []))

    def test_interrupt_stops_remaining_parts(self) -> None:
        client = ScriptedStreamClient()
        mgr, payloads, stops = _make_manager(client, auto_finish=False)

        async def scenario():
            task = asyncio.create_task(mgr.speak(THREE_PARTS, "r1"))
            for _ in range(500):
                if payloads:
                    break
                await asyncio.sleep(0.01)
            await mgr.interrupt("voice")
            return await task

        utt = _run(scenario())
        self.assertEqual(len(payloads), 1)
        self.assertTrue(utt.cancelled)
        self.assertEqual(stops, [(payloads[0]["utteranceId"], "voice")])

    def test_permanent_followup_failure_is_reported_not_silently_dropped(self) -> None:
        client = ScriptedStreamClient(fail_on_call=2)
        mgr, payloads, _stops = _make_manager(client, auto_finish=True)
        with self.assertRaises(SpeechUnavailable):
            _run(mgr.speak(THREE_PARTS, "r1"))
        self.assertEqual(len(payloads), 1)
        self.assertIsNone(mgr.current)

    def test_new_speak_supersedes_streaming_utterance(self) -> None:
        client = ScriptedStreamClient()
        mgr, payloads, stops = _make_manager(client, auto_finish=False)

        async def scenario():
            first = asyncio.create_task(mgr.speak(THREE_PARTS, "r1"))
            for _ in range(500):
                if payloads:
                    break
                await asyncio.sleep(0.01)
            second_task = asyncio.create_task(mgr.speak("好。", "r2"))
            while len(payloads) < 2:
                await asyncio.sleep(.001)
            await mgr.notify_finished(payloads[-1]['utteranceId'], payloads[-1]['playbackId'])
            second = await second_task
            return await first, second

        first, second = _run(scenario())
        self.assertTrue(first.cancelled)
        self.assertEqual(len(payloads), 2)
        self.assertEqual(stops[-1][1], "superseded")
        self.assertNotEqual(first.id, second.id)


class WakeBusyTests(unittest.TestCase):
    def test_wake_trigger_dropped_while_agent_busy(self) -> None:
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        store = MemoryStore(data_dir=Path(tmp.name))
        self.addCleanup(store.close)
        old_memory = core.memory
        core.memory = store
        self.addCleanup(setattr, core, "memory", old_memory)
        old_state = core._agent_state
        core._agent_state = "speaking"
        self.addCleanup(setattr, core, "_agent_state", old_state)

        sessions_before = len(store.list_sessions())
        _run(core.handle_wake_word(None))

        self.assertEqual(len(store.list_sessions()), sessions_before)
        self.assertFalse(core._wake_busy)


class SessionSwitchInterruptTests(unittest.TestCase):
    def setUp(self) -> None:
        for name in ('provider', 'memory', 'tools_schema', 'TTS_ENABLED', 'speech_client', 'speech_manager', 'wake_listener', 'voice_recorder'):
            self.addCleanup(setattr, core, name, getattr(core, name))
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        store = MemoryStore(data_dir=Path(self._tmp.name))
        self.addCleanup(store.close)
        core.provider = ScriptedProvider("你好呀，我是洛天依。")
        core.memory = store
        core.tools_schema = []
        core.TTS_ENABLED = True
        speech_client = FakeSpeechClient()
        core.speech_client = speech_client
        core.speech_manager = SpeechManager(
            speech_client,
            on_speak=core._broadcast_speak,
            on_interrupt=core._broadcast_speech_stop,
        )

    def test_session_new_interrupts_speech(self) -> None:
        from fastapi.testclient import TestClient

        client = TestClient(core.app)
        self.addCleanup(client.__exit__, None, None, None)
        client.__enter__()
        ws = client.websocket_connect("/ws")
        self.addCleanup(ws.__exit__, None, None, None)
        ws.__enter__()
        ws.send_json({"type": "client.hello", "role": "avatar"})
        _collect_until(ws, "client.ready")

        ws.send_json({"type": "session.new"})
        switched = _collect_until(ws, "session.switched")[-1]
        session_id = int(switched["conversationId"])

        ws.send_json(
            {"type": "chat.message", "messageId": "m1", "text": "你好", "conversationId": session_id}
        )
        speak = _collect_until(ws, "avatar.speak")[-1]

        ws.send_json({"type": "session.new"})
        stop = _collect_until(ws, "avatar.speech.stop")[-1]
        self.assertEqual(stop["utteranceId"], speak["utteranceId"])
        self.assertEqual(stop["reason"], "session-switch")


if __name__ == "__main__":
    unittest.main()
