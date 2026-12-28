"""When she speaks first, and what about. Pure logic; it never speaks or calls a model.

She speaks when something happened (the user came back, or has worked for a long
stretch), never to an empty chair, and at most a few times a day.
"""
from __future__ import annotations

from dataclasses import dataclass, field
from datetime import datetime, timedelta
import random
import re
import time

from .companion import daypart, gap_phrase
from .proactive import ProactivePolicy


@dataclass(frozen=True)
class Moment:
    kind: str  # "return" or "long_work"
    seconds: float


@dataclass
class MomentPolicy:
    away_seconds: float = 1800.0
    long_work_seconds: float = 6000.0
    short_break_seconds: float = 300.0
    cooldown_seconds: float = 2700.0
    daily_cap: int = 4
    quiet_start: str = "23:00"
    quiet_end: str = "08:00"
    _away: float = 0.0
    _active_since: float | None = None
    _reminded: bool = False
    _last_spoken: float | None = None
    _day: str = ""
    _count: int = 0

    def observe(self, idle_seconds: float, clock: float | None = None) -> Moment | None:
        now = time.monotonic() if clock is None else clock
        if idle_seconds >= self.away_seconds:
            self._away = max(self._away, idle_seconds)
            self._active_since = None
            return None
        if self._away:
            if idle_seconds > 5:
                return None
            away, self._away = self._away, 0.0
            self._active_since, self._reminded = now, False
            return Moment("return", away)
        if idle_seconds >= self.short_break_seconds or self._active_since is None:
            self._active_since, self._reminded = now, False
            return None
        if not self._reminded and now - self._active_since >= self.long_work_seconds:
            self._reminded = True
            return Moment("long_work", now - self._active_since)
        return None

    def allow(self, now: time.struct_time | None = None, clock: float | None = None) -> tuple[bool, str]:
        now = now or time.localtime()
        clock = time.monotonic() if clock is None else clock
        if ProactivePolicy(quiet_start=self.quiet_start, quiet_end=self.quiet_end).in_quiet_hours(now):
            return False, "quiet-hours"
        if self._last_spoken is not None and clock - self._last_spoken < self.cooldown_seconds:
            return False, "cooldown"
        if self._day == time.strftime("%Y-%m-%d", now) and self._count >= self.daily_cap:
            return False, "daily-cap"
        return True, ""

    def mark_spoken(self, now: time.struct_time | None = None, clock: float | None = None) -> None:
        day = time.strftime("%Y-%m-%d", now or time.localtime())
        self._count = self._count + 1 if day == self._day else 1
        self._day = day
        self._last_spoken = time.monotonic() if clock is None else clock


# --- ready-made lines -------------------------------------------------------------
# Kept short: they are voiced ahead of time so she can answer at once.

GREETINGS: dict[str, tuple[str, ...]] = {
    "早上": ("早呀，睡得好吗？", "早上好。今天的光好像挺舒服的。", "早，先吃点东西再忙嘛。"),
    "上午": ("来啦，上午好呀。", "嗨，我在呢。"),
    "中午": ("中午好呀，吃过饭了吗？", "来啦。我刚好在想中午吃什么。"),
    "下午": ("下午好呀。", "来啦，下午有点容易犯困呢。"),
    "晚上": ("晚上好呀，今天过得怎么样？", "回来啦，今天辛苦了。", "晚上好，我在这儿呢。"),
    "深夜": ("这么晚还没睡呀。", "夜猫子，来啦。"),
}
LONG_GAP_GREETINGS = ("好几天没见啦，最近还好吗？", "你来啦！好久没听到你说话了。")
SAME_DAY_GREETINGS = ("又见面啦。", "嗯？这么快就回来啦。")
RETURN_LINES = ("回来啦。", "你回来啦，刚才去忙什么了？", "欢迎回来呀。")
LONG_WORK_LINES = ("你已经坐了好久啦，起来走两步吧。", "歇一会儿嘛，眼睛都要看花了。")
WAKE_LINES = ("在呢，你说。", "我在，怎么啦？", "嗯，听着呢。")
FILLER_LINES = ("唔，让我想想哦。", "嗯，等我一下下。", "这个嘛，我想想看。", "稍等，我理一理。")
TOUCH_LINES: dict[str, tuple[str, ...]] = {
    "head": ("嘿嘿。", "唔，头发要乱啦。", "我又不是猫。", "嗯？怎么啦。"),
    "head_many": ("好啦好啦，再摸就要长不高了。", "你今天很喜欢摸头嘛。"),
    "poke": ("呀！", "怎么啦？", "嗯？在叫我吗？"),
    "poke_many": ("别戳啦，我在听呢。", "再戳我就要戳回去了哦。"),
}


def line_mood(line: str) -> str:
    """How a ready-made line is voiced. Late at night, while she is thinking, and
    when she asks for a break, her everyday tone fits better than a cheerful one."""
    if line in GREETINGS["深夜"] or line in FILLER_LINES or line in LONG_WORK_LINES:
        return "plain"
    return "asking" if line.endswith("？") else "lively"


def startup_line(now: datetime, gap: timedelta | None, avoid: str = "", rng: random.Random | None = None) -> str:
    if gap is not None and gap >= timedelta(days=3):
        pool = LONG_GAP_GREETINGS
    elif gap is not None and gap < timedelta(hours=2):
        pool = SAME_DAY_GREETINGS
    else:
        pool = GREETINGS[daypart(now.hour)]
    return pick(pool, avoid, rng)


def pick(pool: tuple[str, ...], avoid: str = "", rng: random.Random | None = None) -> str:
    choices = [line for line in pool if line != avoid] or list(pool)
    return (rng or random).choice(choices)


def bank_lines() -> list[str]:
    """Everything worth voicing ahead of time, most useful first."""
    pools = [*GREETINGS.values(), SAME_DAY_GREETINGS, LONG_GAP_GREETINGS, WAKE_LINES, FILLER_LINES,
             RETURN_LINES, *TOUCH_LINES.values(), LONG_WORK_LINES]
    return list(dict.fromkeys(line for pool in pools for line in pool))


# --- asking the model for a line that fits today ------------------------------------

def moment_request(moment: str, detail: str) -> str:
    return (f"【主动开口】用户没有对你说话。{moment}{detail}\n"
            "现在由你先开口，说一句就够，最多40个字，像坐在旁边的人随口说的。"
            "可以接上记忆或小结里的事，但只挑一件，不要罗列，不要问一串问题，不要说教。"
            "只输出这句话本身，不要JSON、引号或说明。实在没有值得说的，就只输出一个“无”字。")


def clean_line(raw: str) -> str | None:
    """None means she has nothing to say, or the answer is not usable as speech."""
    text = (raw or "").strip().strip("“”\"「」").strip()
    if not text or re.fullmatch(r"无[。.]?", text):
        return None
    if len(text) > 70 or "\n" in text or re.search(r"[{}\[\]<>]|https?://|【", text):
        return None
    return text


def moment_text(moment: Moment, now: datetime) -> str:
    if moment.kind == "return":
        away = gap_phrase(timedelta(seconds=moment.seconds)).removesuffix("前")
        return f"用户离开电脑{away}，刚刚回来，现在是{daypart(now.hour)}。"
    return f"用户已经连续用了大约{int(moment.seconds // 60)}分钟电脑，中间几乎没停，现在是{daypart(now.hour)}。"
