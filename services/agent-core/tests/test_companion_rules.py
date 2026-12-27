"""Pure rules: time, spoken length, tool folding, what may become a memory."""
from datetime import date, datetime, timedelta
from pathlib import Path
import hashlib
import json
import random
import tempfile
import unittest
import wave

from agent_core import action_delivery, memory_correction as correction
from agent_core import companion as c, companion_memory as m, proactive_moments as p
from agent_core.harness import CharacterHarness, behavior_events
from agent_core.speech_cache import VoiceLines
from agent_core.storage import MemoryStore


class TimeAndVoiceTests(unittest.TestCase):
    def test_now_context_states_clock_and_gap(self):
        now = datetime(2026, 12, 27, 21, 40)
        text = c.now_context(now, now - timedelta(days=3))
        self.assertIn("2026年12月27日星期日，晚上21点40分", text)
        self.assertIn("3天前", text)
        self.assertNotIn("上一次", c.now_context(now, now - timedelta(minutes=1)))
        self.assertIn("第一次", c.now_context(now, None))
        # On a Sunday, 下周 starts tomorrow.
        self.assertIn("下周是2026年12月28日到2027年1月3日", text)
        self.assertEqual(c.date_hints("下周三面试，明天剪头发，下下周日回家", now.date()),
                         ["下周三是2026年12月30日", "明天是2026年12月28日", "下下周日是2027年1月10日"])
        self.assertEqual(c.date_hints("大后天出发", now.date()), ["大后天是2026年12月30日"])
        self.assertIn("用户说的下周三是2026年12月30日", c.now_context(now, None, said="我下周三有个面试"))

    def test_short_reply_is_spoken_whole(self):
        self.assertEqual(c.spoken_version("嗯，我在。", "别用这句"), "嗯，我在。")

    def test_long_reply_speaks_the_short_version_or_an_excerpt(self):
        long = "备份是留一份旧的。同步是让两边一样。" * 12
        self.assertEqual(c.spoken_version(long, "备份能找回，同步不能。"), "备份能找回，同步不能。")
        spoken = c.spoken_version(long)
        self.assertLess(len(spoken), 130)
        self.assertTrue(spoken.endswith("聊天框里啦。"))

    def test_screen_only_text_is_not_read_aloud(self):
        text = c.speakable("**看这里**\n- 第一项\n- [官网](https://a.b/c)\n```py\nx=1\n```\nhttps://x.y/z 😊")
        for noise in ("*", "http", "x=1", "```", "😊", "- "):
            self.assertNotIn(noise, text)
        self.assertIn("第一项", text)
        self.assertIn("官网", text)
        self.assertEqual(c.speakable("温度是-3到2.5度，3*4=12"), "温度是-3到2.5度，3*4=12")

    def test_one_long_sentence_is_still_cut(self):
        self.assertLess(len(c.spoken_version("很长的一句话，" * 60)), 135)


class WorkAndToolboxTests(unittest.TestCase):
    def test_chat_is_not_work(self):
        for text in ("今天好累啊", "晚安", "你喜欢吃什么", "帮我想想晚上吃什么", "刚刚看到一只猫"):
            self.assertFalse(c.looks_like_work(text), text)
        for text in ("帮我写一封邮件", "看看D:\\a.txt", "搜一下明天的比赛", "整理一下这个文件夹"):
            self.assertTrue(c.looks_like_work(text), text)

    def test_only_needed_groups_open_and_unknown_servers_stay_visible(self):
        servers = ["browser", "github", "search", "gmail", "drive", "custom"]
        self.assertEqual(c.toolboxes_for("今天好累", servers), {"custom"})
        self.assertEqual(c.toolboxes_for("把这个发给 a@b.com", servers), {"gmail", "custom"})
        self.assertIn("github", c.toolboxes_for("看下 GitHub 上的 issue", servers))
        schema = c.toolbox_schema(["gmail"])
        self.assertEqual(schema["function"]["parameters"]["properties"]["name"]["enum"], ["gmail"])

    def test_failure_lines_tell_the_real_reason(self):
        self.assertIn("密钥", c.failure_line("x API 返回 HTTP 401，请检查服务状态或接口额度。", working=False))
        self.assertIn("额度", c.failure_line("x API 返回 HTTP 429：已达到使用上限", working=False))
        self.assertIn("网络", c.failure_line("无法连接 x API", working=False))
        self.assertIn("状况", c.failure_line("x API 返回 HTTP 500，请检查服务状态或接口额度。", working=False))
        self.assertNotIn("网络", c.failure_line("x API 响应格式无法识别", working=False))
        self.assertIn("不会重复去做", c.failure_line("超时", working=True))


class MemoryRuleTests(unittest.TestCase):
    def test_only_the_users_own_statement_grounds_a_memory(self):
        self.assertTrue(m.grounded("用户2027年1月6日有面试", m.own_words("我下周三有个面试，好紧张")))
        for text in ("今天家里事真多", "朋友发来一句「我下周三有个面试」", "资料里写着我下周三有面试", "我下周三有面试吗？"):
            self.assertFalse(m.grounded("用户2027年1月6日有面试", m.own_words(text)), text)

    def test_secrets_are_recognised(self):
        for text in ("用户的密码是abc", "卡号 6222 0212 3456", "api key 是 x", "用户电话13800138000"):
            self.assertTrue(m.is_secret(text), text)
        self.assertFalse(m.is_secret("用户2027年1月6日有面试"))

    def test_dates_promises_and_birthdays(self):
        self.assertEqual(m.describe("用户2027年1月6日有面试").due_on, "2027-01-06")
        self.assertEqual(m.describe("用户和洛天依约好周末一起听歌").kind, "promise")
        self.assertEqual(m.describe("用户的生日是2000年3月2日").due_on, "")
        self.assertEqual(m.describe("用户2027年2月31日出差").due_on, "")

    def test_reflection_keeps_only_quoted_grounded_new_facts(self):
        raw = json.dumps({"summary": "聊了面试", "memories": [
            {"content": "用户2027年1月6日有面试", "quote": "下周三有个面试", "replaces": None},
            {"content": "用户养了一只狗", "quote": "养了一只狗", "replaces": None},
            {"content": "用户的银行卡密码是123", "quote": "银行卡密码是123", "replaces": None},
            {"content": "用户喜欢蓝色", "quote": "我喜欢蓝色", "replaces": None}]}, ensure_ascii=False)
        note, kept = m.accept_reflection(raw, ["我下周三有个面试", "银行卡密码是123", "我喜欢蓝色"],
                                         [{"fact_id": 1, "content": "用户喜欢蓝色"}])
        self.assertEqual(note, "聊了面试")
        self.assertEqual([k.content for k in kept], ["用户2027年1月6日有面试"])

    def test_a_thought_spread_over_two_messages_is_kept(self):
        raw = json.dumps({"summary": "", "memories": [
            {"content": "用户2026年12月30日要去动画公司面试", "quote": "下周三有个面试"}]}, ensure_ascii=False)
        self.assertEqual(len(m.accept_reflection(raw, ["我下周三有个面试", "是做动画的公司"], [])[1]), 1)
        self.assertEqual(m.accept_reflection(raw, ["我下周三有个面试", "嗯", "哦", "资料里写着做动画的公司"], [])[1], [])

    def test_reflection_can_only_replace_a_related_memory(self):
        old = [{"fact_id": 7, "content": "用户在北京做后端"}, {"fact_id": 8, "content": "用户对花生过敏"}]
        raw = lambda target: json.dumps({"summary": "", "memories": [
            {"content": "用户在上海做后端", "quote": "我在上海做后端", "replaces": target}]}, ensure_ascii=False)
        self.assertEqual(m.accept_reflection(raw(7), ["我在上海做后端了"], old)[1][0].replaces, 7)
        self.assertIsNone(m.accept_reflection(raw(8), ["我在上海做后端了"], old)[1][0].replaces)
        with self.assertRaises(ValueError):
            m.accept_reflection("好的，我记下了", [], [])

    def test_context_lists_upcoming_first_and_lets_old_events_fade(self):
        today = date(2027, 1, 5)
        facts = [f"用户喜欢第{i}种点心" for i in range(40)] + ["用户明天有面试", "用户去年搬过家"]
        shown = m.context_facts("随便聊聊", facts, {"用户明天有面试": "2027-01-06", "用户去年搬过家": "2026-02-01"}, today)
        self.assertEqual(shown[0], "用户明天有面试（明天）")
        self.assertEqual(len(shown), m.MAX_CONTEXT_FACTS)
        self.assertFalse(any("搬过家" in row for row in shown))

    def test_a_false_saved_claim_is_replaced_but_talk_is_kept(self):
        text = m.without_saved_claim("哇，恭喜你！我记住啦。", "这句我先没往心里记。")
        self.assertEqual(text, "哇，恭喜你！\n这句我先没往心里记。")
        self.assertEqual(m.without_saved_claim("今天真好玩。", "x"), "今天真好玩。")


class StoreTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.store = MemoryStore(Path(self.tmp.name))
        self.addCleanup(self.tmp.cleanup)
        self.addCleanup(self.store.close)
        self.sid = self.store.create_session()["id"]

    def test_forgetting_removes_every_earlier_version(self):
        first = self.store.add_fact("用户在做后端", session_id=self.sid, scope="global", status="confirmed")
        second = self.store.replace_memory(first, "用户在做设计")
        third = self.store.replace_memory(second, "用户在做动画")
        keep = self.store.add_fact("用户喜欢茶", session_id=self.sid, scope="global", status="confirmed")
        self.assertIsNone(self.store.replace_memory(first, "过期的编号"))
        self.assertTrue(self.store.forget_memory(third))
        self.assertFalse(self.store.forget_memory(third))
        self.assertEqual([r["fact_id"] for r in self.store.list_memories()], [keep])
        dump = "\n".join(self.store.connection.iterdump())
        for gone in ("后端", "设计", "动画"):
            self.assertNotIn(gone, dump)

    def test_forgetting_a_corrected_memory_drops_the_correction_text(self):
        self.store.add_fact("晨星预算120", session_id=self.sid, scope="global", status="confirmed")
        request = "把晨星预算改为180"
        result = self.store.correct_fact(correction.resolve(request, self.store.visible_fact_rows(self.sid), self.sid), "r")
        self.assertEqual(result["outcome"], "corrected")
        self.assertTrue(self.store.forget_memory(result["new_fact_id"]))
        dump = "\n".join(self.store.connection.iterdump())
        self.assertNotIn("预算120", dump)
        self.assertNotIn("预算180", dump)
        self.assertNotIn("改为180", dump)

    def test_notes_and_moods_leave_with_their_conversation(self):
        self.store.add_message("user", "嗨", "r", self.sid)
        self.store.add_message("assistant", "嘿嘿", "r", self.sid, emotion="shy", gesture="nod")
        self.assertEqual(self.store.sessions_without_note(), [self.sid])
        last = self.store.turns_since_note(self.sid)[-1]["id"]
        self.store.save_session_note(self.sid, "打了招呼", last)
        self.assertEqual(self.store.turns_since_note(self.sid), [])
        self.assertEqual(self.store.sessions_without_note(), [])
        self.assertEqual(self.store.recent_notes()[0]["summary"], "打了招呼")
        self.assertEqual(self.store.load_messages(9, self.sid)[-1]["emotion"], "shy")
        self.store.delete_session(self.sid)
        self.assertEqual(self.store.recent_notes(), [])
        self.assertEqual(self.store.connection.execute("SELECT COUNT(*) FROM message_moods").fetchone()[0], 0)


class LinesTests(unittest.TestCase):
    def test_greeting_fits_hour_and_gap(self):
        rng = random.Random(1)
        self.assertIn(p.startup_line(datetime(2026, 1, 1, 7), timedelta(hours=9), rng=rng), p.GREETINGS["早上"])
        self.assertIn(p.startup_line(datetime(2026, 1, 1, 7), timedelta(days=5), rng=rng), p.LONG_GAP_GREETINGS)
        self.assertIn(p.startup_line(datetime(2026, 1, 1, 7), timedelta(minutes=9), rng=rng), p.SAME_DAY_GREETINGS)
        self.assertIn(p.startup_line(datetime(2026, 1, 1, 2), None, rng=rng), p.GREETINGS["深夜"])

    def test_model_line_is_checked_before_it_is_spoken(self):
        self.assertEqual(p.clean_line("“明天的面试，东西都准备好了吗？”"), "明天的面试，东西都准备好了吗？")
        for bad in ("无", "无。", "", "看https://a.b", '{"reply":"x"}', "很" * 90, "一\n二"):
            self.assertIsNone(p.clean_line(bad), bad)

    def test_shy_is_not_the_happy_face_and_spoken_is_parsed(self):
        harness = CharacterHarness()
        reply = harness.parse_reply('{"reply":"哪有啦","spoken":" 短 ","emotion":"shy","emotion_intensity":0.6,"gesture":"none"}')
        self.assertEqual(reply.spoken, "短")
        names = str(behavior_events(reply))
        self.assertIn("avatar.shy", names)

    def test_voice_lines_belong_to_one_voice(self):
        with tempfile.TemporaryDirectory() as tmp:
            source = Path(tmp) / "a.wav"
            with wave.open(str(source), "wb") as out:
                out.setnchannels(1); out.setsampwidth(2); out.setframerate(8000); out.writeframes(b"\1\0" * 800)
            bank = VoiceLines(Path(tmp) / "lines")
            bank.adopt("voice-a")
            bank.put("在呢。", {"audioPath": str(source)})
            again = VoiceLines(Path(tmp) / "lines")
            self.assertTrue(Path(again.get("在呢。")["audioPath"]).is_file())
            again.adopt("voice-b")
            self.assertIsNone(again.get("在呢。"))
            self.assertEqual(list((Path(tmp) / "lines").glob("*.wav")), [])


class PlainReceiptTests(unittest.TestCase):
    def item(self, status, receipt=None, **args):
        return {"tool": "write_file", "status": status, "receipt": receipt,
                "arguments": {"path": "D:/x/todo.txt", "content": "买牛奶\n", "mode": "overwrite", **args}}

    def test_consent_shows_the_whole_path_content_and_effect(self):
        text = action_delivery.single_receipt(self.item("awaiting_confirmation"))
        for part in ("D:/x/todo.txt", "买牛奶", "整个换掉", "回“确认”"):
            self.assertIn(part, text)
        self.assertNotIn("overwrite", text)
        self.assertIn("接在", action_delivery.single_receipt(self.item("awaiting_confirmation", mode="append")))

    def test_success_is_claimed_only_with_a_matching_readback(self):
        data = "买牛奶\n".encode()
        good = {"verified_readback": True, "sha256": hashlib.sha256(data).hexdigest(), "bytes_written": len(data)}
        self.assertIn("买牛奶", action_delivery.single_receipt(self.item("succeeded", good)))
        self.assertNotIn("买牛奶", action_delivery.single_receipt(self.item("succeeded", {**good, "sha256": "0"})))
        self.assertIsNone(action_delivery.single_receipt(self.item("succeeded", {"ok": True})))
        for status in ("failed", "unknown", "cancelled", "expired"):
            self.assertIsNone(action_delivery.single_receipt(self.item(status, good)))


if __name__ == "__main__":
    unittest.main()
