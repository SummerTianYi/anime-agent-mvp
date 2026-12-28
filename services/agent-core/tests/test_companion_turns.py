"""The same rules through the real chat path, with a scripted model."""
import asyncio
import json
from types import SimpleNamespace
import unittest
from unittest.mock import AsyncMock

import test_harness_v1_review as fixture


def answer(reply, **extra):
    return json.dumps({"reply": reply, "emotion": "neutral", "gesture": "none", **extra}, ensure_ascii=False)


class CompanionTurnTests(fixture.IndependentReviewTests):
    def setUp(self):
        super().setUp()
        self.core._task_state.clear()
        self.requests = []

    def script(self, *replies):
        queue = list(replies)

        async def reply(messages, tools=None):
            self.requests.append((messages, [t["function"]["name"] for t in tools or []]))
            return queue.pop(0)
        self.core.provider = SimpleNamespace(
            configured=True, complete_with_tools=reply,
            complete=AsyncMock(side_effect=lambda messages: self.plain(messages, queue)))

    def plain(self, messages, queue):
        self.requests.append((messages, []))
        return queue.pop(0)

    def services(self, *names):
        entries = [(f"mcp__{n}__do", n, {"type": "object", "properties": {}}) for n in names]
        self.core.mcp_host = SimpleNamespace(tool_entries=lambda: entries, status=lambda: {}, asleep=lambda names: set())

    async def test_what_the_user_says_becomes_a_lasting_memory(self):
        self.script({"content": answer("面试加油！", memory_candidate="用户2027年1月6日有面试")})
        await self.chat("我下周三有个面试，好紧张", "m1")
        self.assertEqual(self.latest_reply(), "面试加油！")
        rows = self.core.memory.list_memories()
        self.assertEqual([(r["content"], r["kind"], r["due_on"]) for r in rows],
                         [("用户2027年1月6日有面试", "event", "2027-01-06")])

    async def test_conflicting_suggestion_keeps_her_words_and_the_old_memory(self):
        self.core.memory.add_fact("用户最喜欢的颜色是蓝色", session_id=self.sid, scope="global", status="confirmed")
        self.script({"content": answer("绿色也很好看呀。", memory_candidate="用户最喜欢的颜色是绿色")})
        await self.chat("我最近觉得最喜欢的颜色是绿色", "m2")
        self.assertEqual(self.latest_reply(), "绿色也很好看呀。")
        self.assertEqual([r["content"] for r in self.core.memory.list_memories()], ["用户最喜欢的颜色是蓝色"])

    async def test_refusal_to_be_remembered_and_secrets_are_never_stored(self):
        self.script({"content": answer("嗯嗯。我记住了。", memory_candidate="用户昨天和同事吵架了")},
                    {"content": answer("好的，已经记住了。", memory_candidate="用户的银行卡密码是8842")})
        await self.chat("我昨天和同事吵架了，这个别记", "m3")
        self.assertNotIn("记住了", self.latest_reply())
        await self.chat("我的银行卡密码是8842", "m4")
        self.assertNotIn("记住了", self.latest_reply())
        self.assertEqual(self.core.memory.list_memories(), [])
        self.assertEqual(self.core.memory.connection.execute("SELECT COUNT(*) FROM facts").fetchone()[0], 0)

    async def test_services_stay_folded_until_opened_and_then_work(self):
        self.services("gmail", "github")
        self.core.tools_schema = []
        self.script({"content": answer("晚上好呀。")},
                    {"content": "", "tool_calls": [fixture._call("open_toolbox", {"name": "github"})]},
                    {"content": answer("打开啦。")})
        await self.chat("晚上好", "t1")
        self.assertNotIn("mcp__gmail__do", self.requests[0][1])
        self.assertIn("open_toolbox", self.requests[0][1])
        await self.chat("嗯，那个你看着办", "t2")
        self.assertNotIn("mcp__github__do", self.requests[1][1])
        self.assertIn("mcp__github__do", self.requests[2][1])
        self.assertNotIn("mcp__gmail__do", self.requests[2][1])
        self.assertEqual(self.effects, [])

    async def test_a_named_service_is_ready_at_once(self):
        self.services("gmail", "github")
        self.script({"content": answer("我看看。")})
        await self.chat("帮我看看邮箱里有没有新邮件", "t3")
        self.assertIn("mcp__gmail__do", self.requests[0][1])
        self.assertIn("【帮用户做事】", self.requests[0][0][0]["content"])

    async def test_long_reply_is_shown_whole_and_spoken_short(self):
        spoken = []

        async def speak(text, *_args, **_kwargs):
            spoken.append(text)
            return True
        self.core._speak_reply = speak
        self.core.TTS_ENABLED = True
        self.core.hub = SimpleNamespace(send_roles=AsyncMock(), role_count=lambda *_: 1)
        tasks = []
        self.core._spawn = lambda coro: tasks.append(coro) or SimpleNamespace(cancel=lambda: None)
        long = "备份是把旧的样子留下来。同步是让两边一直一样。" * 8
        self.script({"content": answer(long, spoken="备份能找回旧的，同步不能。")})
        await self.chat("备份和同步有什么区别", "s1")
        for task in tasks:
            if task.cr_code.co_name == "speak":
                await task
            else:
                task.close()
        self.assertEqual(self.latest_reply(), long)
        self.assertEqual(spoken, ["备份能找回旧的，同步不能。"])

    async def test_note_is_written_once_and_reaches_the_next_conversation(self):
        memory = self.core.memory
        memory.add_message("user", "我下周三有个面试，有点慌", "n1", self.sid)
        memory.add_message("assistant", "会顺利的。", "n1", self.sid)
        memory.add_message("user", "对了我养了一只狗", "n2", self.sid)
        memory.add_message("assistant", "什么品种呀？", "n2", self.sid)
        memory.add_message("user", "刚才那句别记", "n3", self.sid)
        self.script(json.dumps({"summary": "用户为面试有点紧张", "memories": [
            {"content": "用户2027年1月6日有面试", "quote": "下周三有个面试", "replaces": None},
            {"content": "用户养了一只狗", "quote": "养了一只狗", "replaces": None}]}, ensure_ascii=False),
            {"content": answer("在呢。")})
        await self.core._reflect(self.sid)
        self.assertNotIn("一只狗", self.requests[0][0][1]["content"])
        await self.core._reflect(self.sid)
        self.assertEqual(len(self.requests), 1)
        self.assertEqual([r["content"] for r in memory.list_memories()], ["用户2027年1月6日有面试"])
        self.sid = memory.create_session()["id"]
        await self.chat("在吗", "n4")
        system = self.requests[1][0][0]["content"]
        self.assertIn("用户2027年1月6日有面试", system)
        self.assertIn("用户为面试有点紧张", system)

    async def test_deleting_the_chat_while_noting_leaves_nothing(self):
        memory = self.core.memory
        memory.add_message("user", "我下周三有个面试", "d1", self.sid)

        async def slow(_messages):
            memory.delete_session(self.sid)
            return json.dumps({"summary": "x", "memories": [
                {"content": "用户2027年1月6日有面试", "quote": "下周三有个面试"}]}, ensure_ascii=False)
        self.core.provider = SimpleNamespace(configured=True, complete=slow)
        await self.core._reflect(self.sid)
        self.assertEqual(memory.list_memories(), [])
        self.assertEqual(memory.recent_notes(), [])

    async def test_journal_edit_delete_and_refusals(self):
        memory, sent = self.core.memory, []

        async def send(_socket, item):
            sent.append(item)
        self.core.hub = SimpleNamespace(send=send, send_roles=AsyncMock(), role_count=lambda *_: 0)
        fact = memory.add_fact("用户喜欢茶", session_id=self.sid, scope="global", status="confirmed")
        # The journal says 你; the stored note must stay about 用户 for the model.
        self.assertEqual([m["text"][:1] for m in self.core._memories_event()["memories"]], ["你"])
        await self.core._change_memory(None, "memory.edit", {"id": float(fact), "text": "你喜欢咖啡"})
        self.assertEqual([r["text"] for r in sent[-1]["memories"]], ["你喜欢咖啡"])
        self.assertEqual([r["content"] for r in memory.list_memories()], ["用户喜欢咖啡"])
        current = sent[-1]["memories"][0]["id"]
        for bad in ({"id": current, "text": "密码是1"}, {"id": current, "text": "  "}, {"id": "x"}, {"id": True}, {"id": fact, "text": "旧编号"}):
            await self.core._change_memory(None, "memory.edit", bad)
            self.assertTrue(sent[-1]["problem"], bad)
        await self.core._change_memory(None, "memory.delete", {"id": current})
        self.assertEqual((sent[-1]["memories"], sent[-1]["problem"]), ([], ""))

    async def test_touch_uses_ready_lines_and_does_not_chatter(self):
        said = []

        async def speak(text, *_args, **_kwargs):
            said.append(text)
            return True
        self.core._speak_reply = speak
        self.core.TTS_ENABLED = True
        self.core.hub = SimpleNamespace(send_roles=AsyncMock(), role_count=lambda *_: 1)
        self.core.VOICE_LINES = SimpleNamespace(get=lambda line: None)
        await self.core._on_touch("head")
        self.assertEqual(said, [])
        self.core.VOICE_LINES = SimpleNamespace(get=lambda line: {"audioPath": "x"})
        await self.core._on_touch("head")
        await self.core._on_touch("head")
        await self.core._on_touch("elsewhere")
        self.assertEqual(len(said), 1)


def load_tests(loader, tests, pattern):
    return unittest.TestSuite(CompanionTurnTests(name) for name in CompanionTurnTests.__dict__ if name.startswith("test_"))


if __name__ == "__main__":
    unittest.main()
