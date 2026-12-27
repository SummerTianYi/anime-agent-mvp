"""zcode (D 期): proactive policy tests — quiet hours, cooldown."""
from __future__ import annotations

import sys
import time
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from agent_core.proactive import ProactivePolicy  # noqa: E402


class ProactivePolicyTests(unittest.TestCase):
    def test_quiet_hours_overnight_window(self):
        policy = ProactivePolicy(quiet_start="23:00", quiet_end="08:00")
        late = time.struct_time((2026, 9, 6, 23, 30, 0, 0, 0, 0))
        early = time.struct_time((2026, 9, 6, 7, 30, 0, 0, 0, 0))
        day = time.struct_time((2026, 9, 6, 14, 0, 0, 0, 0, 0))
        self.assertTrue(policy.in_quiet_hours(late))
        self.assertTrue(policy.in_quiet_hours(early))
        self.assertFalse(policy.in_quiet_hours(day))

    def test_cooldown_blocks_repeat(self):
        policy = ProactivePolicy(cooldown_seconds=1800)
        now = 1000.0
        policy.mark_spoken(now - 3600)  # 模拟很久之前说过话
        allowed, reason = policy.allow(day_time(), monotonic=now)
        self.assertTrue(allowed)
        policy.mark_spoken(now)
        allowed, reason = policy.allow(day_time(), monotonic=now + 600)
        self.assertFalse(allowed)
        self.assertEqual(reason, "cooldown")

    def test_allow_after_cooldown(self):
        policy = ProactivePolicy(cooldown_seconds=1800)
        now = 1000.0
        policy.mark_spoken(now)
        allowed, _ = policy.allow(day_time(), monotonic=now + 1801)
        self.assertTrue(allowed)


def day_time():
    return time.struct_time((2026, 9, 6, 14, 0, 0, 0, 0, 0))


if __name__ == "__main__":
    unittest.main()


# When she speaks first — pure local logic, no provider involved.
from agent_core.proactive_moments import MomentPolicy  # noqa: E402


class MomentPolicyTests(unittest.TestCase):
    def test_startup_preserves_idle_opt_out_and_fixed_v1_interval(self):
        import os
        from unittest.mock import patch
        from agent_core import main as core

        for setting, enabled in (("0", False), ("0.0", False), ("-1", False),
                                 ("600", True), ("1200", True), ("invalid", True)):
            with self.subTest(setting=setting), patch.dict(os.environ, ANIME_AGENT_IDLE_THRESHOLD=setting), \
                    patch.object(core, "TTS_ENABLED", True), patch.object(core.threading, "Thread") as worker, \
                    patch.object(core.asyncio, "get_event_loop"), patch.object(core.memory, "add_event") as record:
                core._start_idle_watch()
                if enabled:
                    worker.return_value.start.assert_called_once()
                    self.assertEqual(record.call_args.args[0], "proactive.idle.enabled")
                    self.assertEqual(record.call_args.args[1]["threshold"], core.moment_policy.away_seconds)
                else:
                    worker.assert_not_called()
                    record.assert_called_once_with("proactive.idle.disabled", {})

    def test_an_empty_chair_is_never_spoken_to(self):
        policy = MomentPolicy()
        for clock in range(0, 20000, 100):
            self.assertIsNone(policy.observe(float(clock), clock))

    def test_quiet_hours_block_and_do_not_count(self):
        policy = MomentPolicy()
        self.assertEqual(policy.allow(late_time(), 0.0), (False, "quiet-hours"))
        self.assertEqual(policy.allow(day_time(), 1.0), (True, ""))

    def test_one_absence_is_greeted_once_and_the_next_one_again(self):
        policy = MomentPolicy(away_seconds=1800)
        policy.observe(1900, 1900)
        moment = policy.observe(0, 1901)
        self.assertEqual((moment.kind, moment.seconds), ("return", 1900))
        self.assertIsNone(policy.observe(0, 1902))
        policy.observe(2000, 5000)
        self.assertEqual(policy.observe(1, 5001).kind, "return")

    def test_long_work_is_mentioned_once_until_a_real_break(self):
        policy = MomentPolicy(long_work_seconds=6000, short_break_seconds=300)
        kinds = [m.kind for clock in range(0, 20001, 50) if (m := policy.observe(10, clock))]
        self.assertEqual(kinds, ["long_work"])
        policy.observe(400, 20100)
        kinds = [m.kind for clock in range(20101, 27000, 50) if (m := policy.observe(10, clock))]
        self.assertEqual(kinds, ["long_work"])

    def test_cooldown_and_daily_cap(self):
        policy = MomentPolicy(cooldown_seconds=100, daily_cap=2)
        policy.mark_spoken(day_time(), 0.0)
        self.assertEqual(policy.allow(day_time(), 50.0), (False, "cooldown"))
        policy.mark_spoken(day_time(), 200.0)
        self.assertEqual(policy.allow(day_time(), 900.0), (False, "daily-cap"))
        tomorrow = time.struct_time((2026, 9, 7, 14, 0, 0, 0, 0, 0))
        self.assertEqual(policy.allow(tomorrow, 900.0), (True, ""))


def late_time():
    return time.struct_time((2026, 9, 6, 23, 30, 0, 0, 0, 0))
