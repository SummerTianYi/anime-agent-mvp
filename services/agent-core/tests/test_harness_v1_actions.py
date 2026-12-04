import asyncio
import sqlite3
import unittest
from agent_core.actions import ActionLedger, decision


class ActionsTests(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        self.db = sqlite3.connect(":memory:")
        self.addCleanup(self.db.close)
        self.book = ActionLedger(self.db)
        self.calls = []

    async def execute(self, tool, args):
        self.calls.append((tool,args))
        return {"ok":True,"path":args.get("path"),"content":args.get("content")}

    def propose(self, content="a", task="task"):
        return self.book.propose(1,task,"origin","write_file",{"path":"x","content":content})

    async def test_negative_and_quoted_affirmative_never_approve(self):
        for text in ("不同意，先不要执行。","不同意发送请不要执行","不要取消，改为新参数","他说确认","确认但改成B","不确认","yes cancel"):
            self.assertNotEqual(decision(text),"approve",text)
        self.assertEqual(decision("确认"),"approve")

    async def test_short_natural_confirmations_approve(self):
        for text in ("好", "行", "确定", "嗯，可以", "可以的", "没问题", "发吧", "确认发送", "确认写入", "执行"):
            self.assertEqual(decision(text), "approve", text)
        for text in ("好的，不要发", "行不行", "好像不对", "发吧但是改成B", "确定吗", "嗯？", "可以不发吗"):
            self.assertNotEqual(decision(text), "approve", text)

    async def test_literal_payload_is_not_a_permission_decision(self):
        for text in ('把 /tmp/reject.txt 写成：不要执行样本。',
                     '请发送邮件，正文：取消订单。',
                     '请保存 "不要执行" 这句话', '"确认"', '`cancel`',
                     '确认 "新参数"', 'yes `changed arguments`', '分别写两个文件',
                     '分别发送两封邮件', 'play piano', '请保存‘不要执行’这句话',
                     '请发送邮件，正文如下：取消订单。', '请保存 "第一行\n不要执行"'):
            self.assertEqual(decision(text), "other", text)

    async def test_real_decline_and_edit_survive_literal_removal(self):
        self.assertEqual(decision('不要发送正文为“确认”的邮件'), "decline")
        self.assertEqual(decision('改成：不要执行样本。'), "edit")
        self.assertEqual(decision('不同意，取消。'), "decline")
        self.assertEqual(decision("Don't send it. Please cancel. That's final."), "decline")
        self.assertEqual(decision("关于邮件内容：不要发送，取消这项操作。"), "decline")
        self.assertEqual(decision("关于内容：改成新参数。"), "edit")
        self.assertEqual(decision("不 确认"), "decline")
        self.assertEqual(decision("不\n确认"), "decline")

    async def test_revision_is_not_reusable_and_multiple_actions_survive(self):
        a,b = self.propose("a"),self.propose("b")
        self.assertEqual(len(self.book.pending(1)),2)
        self.assertNotEqual(a["args_hash"], b["args_hash"])
        stale = self.book.ticket(a) | {"revision":b["revision"]}
        result = await self.book.execute(1,stale,"confirm",lambda *_:True,self.execute)
        self.assertFalse(result["ok"]); self.assertFalse(self.calls)
        await self.book.execute(1,self.book.ticket(a),"confirm",lambda *_:True,self.execute)
        self.assertEqual(self.book.pending(1),[b])

    async def test_failure_receipt_is_not_success_and_same_args_not_redispatched(self):
        a=self.propose()
        async def fail(*_): return {"ok":False,"error":"REJECTED"}
        r=await self.book.execute(1,self.book.ticket(a),"confirm",lambda *_:True,fail)
        self.assertFalse(r["ok"]); self.assertEqual(r["outcome"],"failed")
        self.assertIs(self.propose(),a)
        r=await self.book.execute(1,self.book.ticket(a),"retry",lambda *_:True,self.execute)
        self.assertFalse(r["ok"]); self.assertFalse(self.calls)

    async def test_cancel_and_cross_session_ticket(self):
        a=self.propose()
        r=await self.book.execute(2,self.book.ticket(a),"wrong",lambda *_:True,self.execute)
        self.assertFalse(r["ok"])
        self.book.cancel(1)
        r=await self.book.execute(1,self.book.ticket(a),"late",lambda *_:True,self.execute)
        self.assertFalse(r["ok"]); self.assertFalse(self.calls)

    async def test_permission_rechecked_after_proposal(self):
        a=self.propose()
        r=await self.book.execute(1,self.book.ticket(a),"confirm",lambda *_:False,self.execute)
        self.assertFalse(r["ok"]); self.assertFalse(self.calls)

    async def test_unknown_persists_and_blocks_new_task_rephrase(self):
        a=self.propose()
        async def timeout(*_): raise TimeoutError()
        r=await self.book.execute(1,self.book.ticket(a),"confirm",lambda *_:True,timeout)
        self.assertEqual(r["outcome"],"unknown")
        self.book = ActionLedger(self.db)
        b=self.propose(task="new-task")
        self.assertEqual(a["action_id"],b["action_id"])
        r=await self.book.execute(1,self.book.ticket(b),"retry",lambda *_:True,self.execute)
        self.assertFalse(r["ok"]); self.assertFalse(self.calls)

    async def test_crash_during_execution_restores_unknown(self):
        a=self.propose(); a["status"]="executing"; self.book.save(a)
        restored=ActionLedger(self.db)
        self.assertEqual(restored.records[a["action_id"]]["status"],"unknown")

    async def test_double_click_executes_once(self):
        a=self.propose(); ticket=self.book.ticket(a)
        r=await asyncio.gather(*(self.book.execute(1,ticket,"confirm",lambda *_:True,self.execute) for _ in range(2)))
        self.assertEqual(len(self.calls),1)
        self.assertEqual(sum(x["ok"] for x in r),1)

    async def test_caller_mutation_does_not_change_proposal(self):
        args={"path":"x","content":"a"}
        a=self.book.propose(1,"t","r","write_file",args)
        args["content"]="evil"
        self.assertEqual(a["arguments"]["content"],"a")
