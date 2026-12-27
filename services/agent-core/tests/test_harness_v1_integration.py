import asyncio
import json
import os
from pathlib import Path
import tempfile
import time
import unittest
from unittest.mock import patch, AsyncMock
from agent_core import main as core
from agent_core.storage import MemoryStore
from agent_core.actions import ActionLedger
from agent_core.stt_input import CaptureState, simplify_transcript
from agent_core.proactive_moments import Moment, MomentPolicy
from agent_core.result_pages import ResultPages
from agent_core.memory_retrieval import retrieve_task_memories
from agent_core.harness import CharacterHarness
from agent_core.mcp_host import McpServer


class MainActionTests(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root=Path(self.temp.name)
        self.store=MemoryStore(data_dir=self.root/"db")
        self.addCleanup(self.store.close)
        self.patches=[]
        for name,value in (("memory",self.store),("TTS_ENABLED",False),("hub",type("Hub",(),{
            "send_roles":AsyncMock(),"role_count":lambda *_:0})()),("provider", type("Provider",(),{
            "complete":AsyncMock(return_value='{"reply":"全部成功","emotion":"neutral","gesture":"none"}')})()),
            ("tools_schema",[]),("chat_lock",asyncio.Lock()),("_action_ledger",None)):
            p=patch.object(core,name,value); p.start(); self.addCleanup(p.stop)
        p=patch.dict(os.environ,{"ANIME_AGENT_WRITE_ROOTS":str(self.root),"ANIME_AGENT_TOOLS_ROOTS":str(self.root)})
        p.start(); self.addCleanup(p.stop)
        self.sid=self.store.create_session()["id"]
        core._ACTIVE_CHAT_SESSION_ID[0]=self.sid
        core._actions()
        core._task_state[self.sid]={"id":"t","intent":"写两份文件","blocked":False}

    async def proposal(self,name,content):
        return await core.run_tool("write_file",{"path":str(self.root/name),"content":content})

    async def test_two_actions_confirm_separately_with_real_artifacts(self):
        await self.proposal("one.txt","第一份")
        await self.proposal("two.txt","第二份")
        await core.handle_chat("确认","confirm-1",self.sid)
        self.assertEqual((self.root/"one.txt").read_text(encoding="utf-8"),"第一份")
        self.assertFalse((self.root/"two.txt").exists())
        await core.handle_chat("确认","confirm-2",self.sid)
        self.assertEqual((self.root/"two.txt").read_text(encoding="utf-8"),"第二份")
        self.assertFalse(core._sync_pending(self.sid))

    async def test_refusal_prevents_mutation_despite_model_saying_success(self):
        await self.proposal("one.txt","禁止")
        await core.handle_chat("不同意，先不要执行。","deny",self.sid)
        self.assertFalse((self.root/"one.txt").exists())
        final=self.store.load_messages(10,self.sid)[-1]["content"]
        self.assertIn("已取消",final); self.assertNotIn("全部成功",final)

    async def test_negative_literal_does_not_revoke_pending_ticket(self):
        first=await self.proposal("one.txt","原待办")
        for index,text in enumerate(('把第二份文件写成：不要执行样本。',
                '请保存‘不要执行’这句话', '请发送邮件，正文如下：取消订单。',
                '请保存 "第一行\n不要执行"')):
            await core.handle_chat(text,"literal-"+str(index),self.sid)
            self.assertEqual(core._sync_pending(self.sid)[0]["action_id"],first["action_id"])
            self.assertFalse(core._task_state[self.sid]["blocked"])
        self.assertFalse((self.root/"one.txt").exists())

    async def test_initial_negative_literal_can_propose_then_be_declined(self):
        # Previous completed task state must not turn a new request into a
        # cancellation when no pending or in-flight operation exists.
        await core.handle_chat('把文件写成：不要执行样本。',"literal-first",self.sid)
        first=await self.proposal("literal.txt","不要执行样本。")
        self.assertIn("confirmation",first)
        await core.handle_chat('不同意，先不要执行。',"literal-decline",self.sid)
        self.assertFalse(core._sync_pending(self.sid))
        self.assertFalse((self.root/"literal.txt").exists())

    async def test_changed_params_invalidate_old_ticket(self):
        first=await self.proposal("one.txt","旧版")
        await core.handle_chat("取消旧的，改成新版","edit",self.sid)
        await self.proposal("one.txt","新版")
        await core.handle_chat("确认","stale",self.sid,confirmation=first["confirmation"])
        self.assertFalse((self.root/"one.txt").exists())
        await core.handle_chat("确认","fresh",self.sid)
        self.assertEqual((self.root/"one.txt").read_text(encoding="utf-8"),"新版")

    async def test_failure_no_fake_success_repeat(self):
        await self.proposal("one.txt","x")
        with patch.object(core,"_execute_authorized_tool",AsyncMock(return_value={"ok":False,"error":"REJECTED"})) as execute:
            await core.handle_chat("确认","confirm",self.sid)
            result=await self.proposal("one.txt","x")
            self.assertFalse(result["ok"]); self.assertEqual(execute.await_count,1)
        self.assertNotIn("全部成功",self.store.load_messages(10,self.sid)[-1]["content"])

    async def test_current_roots_rechecked(self):
        await self.proposal("one.txt","x")
        with patch.dict(os.environ,{"ANIME_AGENT_WRITE_ROOTS":str(self.root/"other")}):
            await core.handle_chat("确认","confirm",self.sid)
        self.assertFalse((self.root/"one.txt").exists())

    async def test_natural_followup_preserves_pending_without_authorizing(self):
        first=await self.proposal("one.txt","新版")
        await core.handle_chat("请按新的内容办理。","followup",self.sid)
        self.assertFalse((self.root/"one.txt").exists())
        self.assertEqual(core._sync_pending(self.sid)[0]["action_id"],first["action_id"])
        await core.handle_chat("确认","confirm-later",self.sid)
        self.assertEqual((self.root/"one.txt").read_text(encoding="utf-8"),"新版")


class ContextTests(unittest.IsolatedAsyncioTestCase):
    async def test_resource_text_is_not_lost(self):
        server=McpServer("test",[])
        server._roundtrip=AsyncMock(return_value={"result":{"content":[{"type":"resource",
            "resource":{"uri":"test://readme","mimeType":"text/plain","text":"BLUEBIRD READY 林岚"}}]}})
        result=await server.call("get_file_contents",{})
        self.assertIn("BLUEBIRD READY 林岚",result["text"])

    async def test_pages_preserve_tail_and_reject_other_session(self):
        store=ResultPages()
        result=store.pack({"ok":True,"content":"a"*9000+"TAIL-73921"})
        self.assertTrue(result["truncated"])
        tail=store.read(result["ref"],result["total_chars"]-50)
        self.assertIn("TAIL-73921",tail["content"])
        self.assertFalse(ResultPages().read(result["ref"])["ok"])
        self.assertFalse(store.read(result["ref"],-1)["ok"])

    async def test_multifield_recall_not_strongest_only(self):
        facts=["蓝桥项目负责人是林岚","蓝桥项目预算7600","蓝桥项目日期10月18日","蓝桥项目地点青竹","蓝桥项目代号BLUEBIRD"]
        got=retrieve_task_memories("回忆蓝桥项目的负责人、预算、日期、地点、代号",facts)
        self.assertEqual(set(got),set(facts))

    async def test_json_suffix_not_displayed(self):
        reply=CharacterHarness.parse_reply('{"reply":"读不到文件","emotion":"sad","gesture":"none"}X')
        self.assertEqual(reply.reply,"读不到文件")
        bad=CharacterHarness.parse_reply('{"reply": garbage, "emotion": bad}')
        self.assertNotIn('"reply"',bad.reply)

    async def test_raw_newlines_and_stray_brace_do_not_discard_valid_reply(self):
        raw='{"reply":"我是洛天依。\n不是电脑里的真人。","emotion":"happy","gesture":"none"}}'
        self.assertEqual(CharacterHarness.parse_reply(raw).reply,"我是洛天依。\n不是电脑里的真人。")

    async def test_raw_newlines_with_unescaped_inner_quotes(self):
        raw='{"reply":"我是洛天依。\n这里的"演唱者"不等于词曲作者。","emotion":"happy","gesture":"none"}'
        reply=CharacterHarness.parse_reply(raw)
        self.assertIn('这里的"演唱者"不等于词曲作者。',reply.reply)
        self.assertEqual(reply.emotion,"happy")


class VoiceInputTests(unittest.IsolatedAsyncioTestCase):
    async def test_simplify_preserves_literals_english_numbers_and_paths(self):
        text='請讀取 C:\\資料\\聲音.txt 和 /tmp/資料.txt，用 API v2 123.45，保留 "繁體字" 與 https://example.invalid/資料'
        got=simplify_transcript(text)
        self.assertIn("请读取",got)
        for token in (r"C:\資料\聲音.txt","/tmp/資料.txt","API v2 123.45",'"繁體字"',"https://example.invalid/資料"):
            self.assertIn(token,got)

    async def test_generation_old_result_cannot_fill_after_cancel_or_new(self):
        state=CaptureState()
        a=state.begin("a",1,"client")
        state.invalidate(); self.assertFalse(state.valid(a))
        b=state.begin("b",2,"client")
        self.assertFalse(state.valid(a)); self.assertTrue(state.valid(b))

    async def test_empty_stt_only_hint_no_brain_or_history(self):
        state=CaptureState(); generation=state.begin("a",1,"client")
        hub=type("Hub",(),{"send_roles":AsyncMock()})()
        with patch.object(core,"voice_capture",state),patch.object(core,"hub",hub), \
             patch.object(core,"transcribe_wav",return_value=""),patch.object(core,"handle_chat",AsyncMock()) as chat, \
             patch.object(core.memory,"add_message") as add:
            await core.handle_voice_transcription(b"wav",generation)
            self.assertTrue(any(c.args[1]["type"]=="voice.hint" for c in hub.send_roles.call_args_list))
            self.assertFalse(any(c.args[1]["type"] in {"core.error","voice.transcript","chat.response"} for c in hub.send_roles.call_args_list))
            chat.assert_not_called(); add.assert_not_called()

    async def test_cancel_during_stt_discards_late_output(self):
        state=CaptureState(); generation=state.begin("a",1,"client")
        async def delayed(*_):
            state.invalidate()
            return "過期語音"
        hub=type("Hub",(),{"send_roles":AsyncMock()})()
        with patch.object(core,"voice_capture",state),patch.object(core,"hub",hub),patch.object(core.asyncio,"to_thread",side_effect=delayed):
            await core.handle_voice_transcription(b"wav",generation)
        self.assertFalse(any(c.args[1]["type"]=="voice.transcript" for c in hub.send_roles.call_args_list))

    async def test_manual_mode_never_opens_background_listener(self):
        with patch.object(core,"VOICE_INPUT_MODE","manual"),patch.object(core,"wake_listener",None), \
             patch.object(core,"WakeWordListener") as listener,patch.object(core.memory,"sweep_empty_sessions"), \
             patch.object(core.memory,"add_event"),patch.object(core,"handle_chat",AsyncMock()) as chat:
            await core.start_wake_word_listener()
            await core.handle_wake_word(None)
            listener.assert_not_called(); chat.assert_not_called()


class MomentPlaybackTests(unittest.IsolatedAsyncioTestCase):
    """A remark she makes by herself always gives way to the user."""

    def patches(self, **values):
        self.hub=type("Hub",(),{"send_roles":AsyncMock(),"role_count":lambda *_:1})()
        self.lock=asyncio.Lock()
        base={"hub":self.hub,"TTS_ENABLED":True,"_agent_state":"idle","_proactive_pending":set(),
              "chat_lock":self.lock,"voice_capture":CaptureState(),"moment_policy":MomentPolicy(quiet_start="00:00",quiet_end="00:00"),
              "speech_manager":type("Speech",(),{"current":None})()}
        for name,value in {**base,**values}.items():
            ctx=patch.object(core,name,value);ctx.start();self.addCleanup(ctx.stop)
        ctx=patch.object(core.memory,"add_event");ctx.start();self.addCleanup(ctx.stop)

    async def test_cancelled_remark_restores_idle_without_hiding_other_work(self):
        async def fail(*_args,**_kwargs):
            core._agent_state="speaking"
            raise RuntimeError("synthetic activity cancellation")
        self.patches(_speak_reply=fail,_compose_line=AsyncMock(return_value=(None,"unavailable")))
        await core._speak_moment(Moment("return",4000))
        self.assertEqual(core._agent_state,"idle")
        self.assertFalse(core._proactive_pending)
        self.assertTrue(core.moment_policy.allow()[0])

    async def test_all_parts_and_ack_retries_are_allowed(self):
        self.patches(broadcast_state=AsyncMock())
        payload={"requestId":"proactive-moment","utteranceId":"one","partIndex":0,"partCount":2}
        await core._broadcast_speak(payload)
        core._agent_state="speaking"
        await core._broadcast_speak(dict(payload,partIndex=1))
        await core._broadcast_speak(dict(payload,partIndex=1))
        self.assertEqual(self.hub.send_roles.await_count,3)

    async def test_user_talking_cancels_remaining_parts(self):
        self.patches(broadcast_state=AsyncMock())
        payload={"requestId":"proactive-moment","utteranceId":"one","partIndex":0,"partCount":2}
        await core._broadcast_speak(payload)
        async with self.lock:
            with self.assertRaises(RuntimeError):
                await core._broadcast_speak(dict(payload,partIndex=1))
        core.voice_capture.phase="recording"
        with self.assertRaises(RuntimeError):
            await core._broadcast_speak(dict(payload,partIndex=1))
        self.assertEqual(self.hub.send_roles.await_count,1)

    async def test_nothing_to_say_stays_silent_and_does_not_count(self):
        speak=AsyncMock(return_value=True)
        self.patches(_speak_reply=speak,_compose_line=AsyncMock(return_value=(None,"model")))
        await core._speak_moment(Moment("return",4000))
        speak.assert_not_awaited()
        self.assertTrue(core.moment_policy.allow()[0])

    async def test_switch_off_and_busy_never_reach_the_model(self):
        compose=AsyncMock();self.patches(_compose_line=compose)
        with patch.object(core,"_proactive_enabled",return_value=False):
            await core._companion_tick(4000);await core._companion_tick(0)
        async with self.lock:
            await core._companion_tick(4000);await core._companion_tick(0)
        compose.assert_not_awaited()
