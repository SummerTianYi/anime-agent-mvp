"""Adversarial cases for the 2026-12-04 fixes (Claude): write roots, fact
supersession and natural ticket approval."""
from __future__ import annotations

import os
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from agent_core.actions import decision  # noqa: E402
from agent_core.permissions import ActionRequest, PermissionEngine  # noqa: E402
from agent_core.storage import MemoryStore  # noqa: E402
from agent_core.tools import write_file  # noqa: E402


def _gate(path: str):
    return PermissionEngine().evaluate(ActionRequest(
        tool="write_file", arguments={"path": path, "content": "x"}, origin="agent", session_id=1))


@unittest.skipUnless(sys.platform == "win32", "directory junctions are Windows-only")
class WriteRootJunctionEdges(unittest.TestCase):
    def setUp(self):
        import _winapi

        self._junction = _winapi.CreateJunction
        base = tempfile.TemporaryDirectory()
        self.addCleanup(base.cleanup)
        self.base = Path(base.name)
        self.root = self.base / "root"
        (self.root / "inner").mkdir(parents=True)
        (self.base / "outside").mkdir()

    def _roots(self, value: str):
        patcher = mock.patch.dict(os.environ, {"ANIME_AGENT_WRITE_ROOTS": value})
        patcher.start()
        self.addCleanup(patcher.stop)

    def _link(self, target: Path, link: Path) -> Path:
        self._junction(str(target), str(link))
        self.addCleanup(os.rmdir, link)
        return link

    def test_junction_to_a_folder_inside_the_root_is_allowed(self):
        self._roots(str(self.root))
        link = self._link(self.root / "inner", self.root / "alias")
        self.assertTrue(write_file(str(link / "a.txt"), "x")["ok"])
        self.assertEqual(_gate(str(link / "a.txt")).kind, "ask")

    def test_root_that_is_itself_a_junction_still_works(self):
        real = self.base / "real-root"
        real.mkdir()
        alias = self._link(real, self.base / "alias-root")
        self._roots(str(alias))
        self.assertTrue(write_file(str(alias / "a.txt"), "x")["ok"])
        self.assertTrue((real / "a.txt").exists())

    def test_nested_junction_escape_is_denied(self):
        self._roots(str(self.root))
        hop = self._link(self.root / "inner", self.root / "hop")
        self._link(self.base / "outside", self.root / "inner" / "out")
        target = hop / "out" / "x.txt"
        self.assertFalse(write_file(str(target), "x")["ok"])
        self.assertEqual(_gate(str(target)).rule_id, "write-roots")
        self.assertFalse((self.base / "outside" / "x.txt").exists())

    def test_case_and_slash_variants_stay_inside(self):
        self._roots(str(self.root).upper())
        self.assertTrue(write_file(str(self.root / "inner" / "b.txt").replace("\\", "/"), "x")["ok"])

    def test_sibling_with_shared_prefix_is_outside(self):
        sibling = self.base / "root-evil"
        sibling.mkdir()
        self._roots(str(self.root))
        self.assertFalse(write_file(str(sibling / "x.txt"), "x")["ok"])
        self.assertEqual(_gate(str(sibling / "x.txt")).rule_id, "write-roots")


class NumberedApprovalSelection(unittest.IsolatedAsyncioTestCase):
    """End to end: a numbered reply must never run a ticket the user did not pick."""

    def setUp(self):
        import asyncio
        from unittest.mock import AsyncMock, patch

        from agent_core import main as core

        self.core = core
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.store = MemoryStore(data_dir=self.root / "db")
        self.addCleanup(self.store.close)
        hub = type("Hub", (), {"send_roles": AsyncMock(), "role_count": lambda *_: 0})()
        provider = type("Provider", (), {"complete": AsyncMock(
            return_value='{"reply":"ok","emotion":"neutral","gesture":"none"}')})()
        for name, value in (("memory", self.store), ("TTS_ENABLED", False), ("hub", hub), ("provider", provider),
                            ("tools_schema", []), ("chat_lock", asyncio.Lock()), ("_action_ledger", None)):
            p = patch.object(core, name, value)
            p.start()
            self.addCleanup(p.stop)
        p = patch.dict(os.environ, {"ANIME_AGENT_WRITE_ROOTS": str(self.root), "ANIME_AGENT_TOOLS_ROOTS": str(self.root)})
        p.start()
        self.addCleanup(p.stop)
        self.sid = self.store.create_session()["id"]
        core._ACTIVE_CHAT_SESSION_ID[0] = self.sid
        core._actions()
        core._task_state[self.sid] = {"id": "t", "intent": "写两份文件", "blocked": False}

    async def _run(self, phrase):
        core = self.core
        await core.run_tool("write_file", {"path": str(self.root / "one.txt"), "content": "第一份"})
        await core.run_tool("write_file", {"path": str(self.root / "two.txt"), "content": "第二份"})
        await core._publish_pending(self.sid)
        await core.handle_chat(phrase, "sel", self.sid)
        return (self.root / "one.txt").exists(), (self.root / "two.txt").exists()

    async def test_parsed_number_runs_that_ticket(self):
        self.assertEqual(await self._run("确认第2项"), (False, True))

    async def test_zhixing_numbered_runs_nothing(self):
        self.assertEqual(await self._run("执行第二项"), (False, False))

    async def test_queding_numbered_runs_nothing(self):
        self.assertEqual(await self._run("确定第2项"), (False, False))

    async def test_haode_numbered_runs_nothing(self):
        self.assertEqual(await self._run("好的第2项"), (False, False))

    async def test_numbered_with_comma_runs_nothing(self):
        self.assertEqual(await self._run("确认，第2项"), (False, False))

    async def test_numbered_with_space_runs_nothing(self):
        self.assertEqual(await self._run("确认 第2项"), (False, False))

    async def test_numbered_with_trailing_comma_runs_nothing(self):
        self.assertEqual(await self._run("确认第2项，"), (False, False))

    async def test_numbered_with_trailing_stop_picks_it(self):
        self.assertEqual(await self._run("确认第二项。"), (False, True))

    async def test_xing_numbered_runs_nothing(self):
        self.assertEqual(await self._run("行第二个"), (False, False))


class FactSupersessionEdges(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.store = MemoryStore(Path(tmp.name))
        self.addCleanup(self.store.connection.close)

    def _recall(self, *facts: str) -> list[str]:
        for fact in facts:
            self.store.add_fact(fact, scope="global", status="confirmed")
        return sorted(self.store.recall_facts())

    def test_name_and_birthday_updates_replace(self):
        self.assertEqual(self._recall("用户叫小明", "用户叫小红"), ["用户叫小红"])
        self.assertEqual(self._recall("用户的生日是5月1日", "用户的生日是6月2日"),
                         sorted(["用户叫小红", "用户的生日是6月2日"]))

    def test_different_subjects_with_same_verb_coexist(self):
        self.assertEqual(len(self._recall("用户的猫叫团子", "用户的狗叫年糕")), 2)

    def test_pending_facts_never_supersede_confirmed(self):
        self.store.add_fact("用户喜欢的颜色是蓝色", scope="global", status="confirmed")
        self.store.add_fact("用户喜欢的颜色是红色", scope="global", status="pending")
        statuses = dict(self.store.connection.execute("SELECT content, status FROM facts").fetchall())
        self.assertEqual(statuses, {"用户喜欢的颜色是蓝色": "confirmed", "用户喜欢的颜色是红色": "pending"})

    def test_real_corrections_still_supersede(self):
        # Pairs the old Dice-only rule superseded and the first rework missed (review 2026-12-04).
        for old, new in (("用户喜欢猫", "用户不喜欢猫"), ("用户害怕蜘蛛", "用户不再害怕蜘蛛"),
                         ("用户最喜欢的歌手是林俊杰", "用户最喜欢的歌手其实是邓紫棋"),
                         ("用户最喜欢吃火锅", "用户最喜欢吃烧烤"), ("用户在腾讯公司上班", "用户在百度公司上班"),
                         ("用户喜欢的颜色是蓝色", "用户喜欢的颜色现在是红色"),
                         ("用户的生日：5月1日", "用户的生日：6月2日"), ("用户喜欢没有糖的咖啡", "用户喜欢有糖的咖啡"),
                         ("用户最喜欢的颜色是蓝色", "用户最喜欢的颜色已改为红色"), ("用户有驾照", "用户没有驾照")):
            with self.subTest(old=old, new=new):
                store = MemoryStore(Path(tempfile.mkdtemp()))
                self.addCleanup(store.connection.close)
                store.add_fact(old, scope="global", status="confirmed")
                store.add_fact(new, scope="global", status="confirmed")
                self.assertEqual(store.recall_facts(), [new])

    def test_compatible_items_with_a_verb_phrase_coexist(self):
        for old, new in (("用户喜欢听周杰伦的歌", "用户喜欢听林俊杰的歌"), ("用户喜欢看科幻电影", "用户喜欢看动画电影"),
                         ("用户喜欢玩原神", "用户喜欢玩塞尔达"), ("用户养了两只猫", "用户养了两只狗"),
                         ("用户养了只猫", "用户养了只狗"), ("用户喜欢90年代的老歌", "用户喜欢2000年代的老歌"),
                         ("用户会说英语", "用户会说日语"), ("用户有一个哥哥", "用户有一个姐姐")):
            with self.subTest(old=old, new=new):
                store = MemoryStore(Path(tempfile.mkdtemp()))
                self.addCleanup(store.connection.close)
                store.add_fact(old, scope="global", status="confirmed")
                store.add_fact(new, scope="global", status="confirmed")
                self.assertEqual(len(store.recall_facts()), 2)

    def test_updates_the_old_rule_made_still_supersede(self):
        # Third review: no pair the original Dice rule superseded may stop superseding.
        for old, new in (("用户的爱人在腾讯公司上班", "用户的爱人在百度公司上班"),
                         ("用户有一份工作在腾讯", "用户有一份工作在百度"),
                         ("用户的生日是5月3日", "用户的生日在5月4日"),
                         ("用户住在北京", "用户住在上海")):
            with self.subTest(old=old, new=new):
                store = MemoryStore(Path(tempfile.mkdtemp()))
                self.addCleanup(store.connection.close)
                store.add_fact(old, scope="global", status="confirmed")
                store.add_fact(new, scope="global", status="confirmed")
                self.assertEqual(store.recall_facts(), [new])

    def test_count_change_supersedes(self):
        self.assertEqual(self._recall("用户养了一只猫", "用户养了两只猫"), ["用户养了两只猫"])

    def test_word_internal_markers_are_not_attributes(self):
        self.assertEqual(len(self._recall("用户认为猫很可爱", "用户认为狗很可爱")), 2)

    def test_preference_list_is_not_collapsed(self):
        self.assertEqual(len(self._recall("用户喜欢猫", "用户喜欢狗", "用户喜欢兔子")), 3)


class ApprovalEdges(unittest.TestCase):
    def test_questions_and_mixed_replies_never_approve(self):
        for text in ("好？", "ok?", "确认？", "好好", "确定不发", "行，先别发", "发吧，不过先别发",
                     "好的，取消", "可以，但是改成明天", "他说好", "\"好\"", "好的话就发"):
            self.assertNotEqual(decision(text), "approve", text)

    def test_declines_win_over_affirmative_words(self):
        self.assertEqual(decision("好的，取消"), "decline")
        self.assertEqual(decision("行，先别发"), "decline")

    def test_numbered_approval_only_in_the_form_the_picker_parses(self):
        # main._try_public_input picks item N only for "(确认|同意)(执行)?第N项";
        # any other numbered phrase would fall back to ticket #1 (review 2026-12-04).
        self.assertEqual(decision("确认第二项"), "approve")
        self.assertEqual(decision("同意执行第2项"), "approve")
        for text in ("执行第二项", "确定第2项", "好的第2项", "好第3个", "行第二个", "可以第2项"):
            self.assertEqual(decision(text), "other", text)

    def test_answers_to_unrelated_questions_do_not_approve(self):
        for text in ("去的", "写的", "行的", "执行的", "好的的", "去", "发", "写"):
            self.assertNotEqual(decision(text), "approve", text)


if __name__ == "__main__":
    unittest.main()
