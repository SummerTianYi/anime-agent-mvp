"""Tool services leave memory until they are needed, without losing a tool or a call."""
import asyncio
import sys
import unittest
from pathlib import Path
from unittest.mock import patch

from agent_core.mcp_host import McpHost, McpServer

FIXTURE = Path(__file__).resolve().parents[3] / "scripts" / "test_mcp_server.py"


class McpRestTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.host = McpHost()
        self.server = McpServer("exam", [sys.executable, "-X", "utf8", str(FIXTURE)])
        self.host.servers["exam"] = self.server
        await self.server.start()
        self.tools = self.host.tool_entries()
        self.first = self.server.process

    async def asyncTearDown(self):
        await self.host.stop_all()
        for process in {self.first, self.server.process}:
            await asyncio.wait_for(process.wait(), 10)

    async def test_resting_ends_the_process_but_keeps_the_tools_on_offer(self):
        self.assertEqual(self.host.asleep({"exam"}), set())
        await self.host.rest_all()
        self.assertEqual(self.host.asleep({"exam", "unknown"}), {"exam"})
        self.assertIsNotNone(self.first.returncode)
        self.assertTrue(self.tools)
        self.assertEqual(self.host.tool_entries(), self.tools)
        self.assertEqual(self.host.status(), {"exam": {"started": True, "tools": len(self.tools), "error": ""}})

    async def test_a_call_wakes_it_and_it_then_stays(self):
        await self.host.rest_all()
        result = await self.server.call("echo", {"text": "tianyi"})
        self.assertTrue(result["ok"], result)
        self.assertIn("TIANYI", result["text"])
        awake = self.server.process
        await self.host.rest_all()
        await self.server.call("echo", {"text": "again"})
        self.assertIs(self.server.process, awake)

    async def test_waking_ahead_and_calling_at_once_start_one_process(self):
        await self.host.rest_all()
        starts, start = [], McpServer.start

        async def counted(server):
            starts.append(server.name)
            await start(server)

        with patch.object(McpServer, "start", counted):
            _, result = await asyncio.gather(self.host.wake({"exam", "unknown"}),
                                             self.server.call("echo", {"text": "x"}))
        self.assertTrue(result["ok"], result)
        self.assertEqual(starts, ["exam"])

    async def test_a_failed_wake_sends_nothing_and_the_next_call_tries_again(self):
        await self.host.rest_all()
        command, self.server.command = self.server.command, [sys.executable, "-c", "pass"]
        await self.host.wake({"exam"})
        result = await self.server.call("echo", {"text": "x"})
        self.assertFalse(result["ok"])
        self.assertIn("尚未发送请求", result["error"])
        self.assertEqual(self.host.tool_entries(), self.tools)
        self.server.command = command
        self.assertTrue((await self.server.call("echo", {"text": "x"}))["ok"])

    async def test_a_service_that_never_started_is_left_alone(self):
        broken = McpServer("broken", ["nothing"], error="missing")
        self.host.servers["broken"] = broken
        await self.host.rest_all()
        await self.host.wake({"broken"})
        self.assertFalse(broken.started or broken.resting)


if __name__ == "__main__":
    unittest.main()
