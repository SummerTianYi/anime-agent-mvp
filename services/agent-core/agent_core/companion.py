"""Companion behaviour: sense of time, spoken length, toolboxes, everyday wording.

Pure functions only. Nothing here talks to a provider, the database or the UI,
so each rule can be tested offline.
"""
from __future__ import annotations

from collections.abc import Iterable, Sequence
from dataclasses import dataclass
from datetime import date, datetime, timedelta
import re

WEEKDAYS = ("星期一", "星期二", "星期三", "星期四", "星期五", "星期六", "星期日")
# Replies up to this length are spoken in full (about 25 seconds of voice).
SPOKEN_FULL_CHARS = 110
SPOKEN_EXCERPT_CHARS = 80


# --- time -----------------------------------------------------------------

def daypart(hour: int) -> str:
    if hour < 5:
        return "深夜"
    if hour < 9:
        return "早上"
    if hour < 11:
        return "上午"
    if hour < 14:
        return "中午"
    if hour < 18:
        return "下午"
    if hour < 23:
        return "晚上"
    return "深夜"


def gap_phrase(gap: timedelta | None) -> str:
    if gap is None:
        return ""
    minutes = int(gap.total_seconds() // 60)
    if minutes < 5:
        return "刚刚"
    if minutes < 60:
        return f"{minutes}分钟前"
    if minutes < 60 * 24:
        return f"{minutes // 60}小时前"
    return f"{minutes // (60 * 24)}天前"


def week_span(today: date, weeks: int = 0) -> str:
    monday = today - timedelta(days=today.weekday()) + timedelta(weeks=weeks)
    sunday = monday + timedelta(days=6)
    return f"{monday.year}年{monday.month}月{monday.day}日到{sunday.year}年{sunday.month}月{sunday.day}日"


_DAY_WORDS = {"大前天": -3, "前天": -2, "昨天": -1, "今天": 0, "今晚": 0, "明天": 1, "明晚": 1, "后天": 2, "大后天": 3}
_WEEKS = {"上": -1, "这": 0, "本": 0, "这个": 0, "下": 1, "下个": 1, "下下": 2, "上个": -1}
_RELATIVE = re.compile(r"大前天|大后天|前天|昨天|今天|今晚|明天|明晚|后天|(下下|上个|下个|这个|上|这|本|下)(?:周|星期|礼拜)([一二三四五六日天])")


def date_hints(text: str, today: date) -> list[str]:
    """Work out 明天 or 下周三 in code; models get the weekday arithmetic wrong."""
    hints = {}
    for match in _RELATIVE.finditer(text or ""):
        if match[1]:
            monday = today - timedelta(days=today.weekday()) + timedelta(weeks=_WEEKS[match[1]])
            day = monday + timedelta(days="一二三四五六日天".index(match[2]) if match[2] != "天" else 6)
        else:
            day = today + timedelta(days=_DAY_WORDS[match[0]])
        hints[match[0]] = f"{match[0]}是{day.year}年{day.month}月{day.day}日"
    return list(hints.values())


def now_context(now: datetime, last_chat: datetime | None = None, last_said: str = "", said: str = "") -> str:
    lines = [f"现在是{now.year}年{now.month}月{now.day}日{WEEKDAYS[now.weekday()]}，"
             f"{daypart(now.hour)}{now.hour}点{now.minute:02d}分（本机时间，可以直接用，不用再查）。"
             f"一周从星期一算起，这周是{week_span(now.date())}，下周是{week_span(now.date(), 1)}。"]
    hints = date_hints(said, now.date())
    if hints:
        lines.append("用户说的" + "，".join(hints) + "。")
    if last_chat is None:
        lines.append("这是用户第一次和你说话。")
    else:
        gap = gap_phrase(now - last_chat)
        if gap != "刚刚":
            lines.append(f"用户上一次和你说话是{gap}。")
    if last_said:
        lines.append(f"你刚才主动对用户说过：「{last_said}」，用户这句话可能是在回应它。")
    lines.append("时间只是帮你把握分寸，和话题没关系就别提，也不要拿它盘问用户。")
    return "【此刻】" + "".join(lines)


def day_distance(day: date, today: date) -> str:
    delta = (day - today).days
    names = {-2: "前天", -1: "昨天", 0: "今天", 1: "明天", 2: "后天"}
    if delta in names:
        return names[delta]
    return f"还有{delta}天" if delta > 0 else f"过去{-delta}天"


# --- voice ----------------------------------------------------------------

_CODE = re.compile(r"`{3}[\s\S]*?(?:`{3}|$)")
_LINK = re.compile(r"\[([^\]]+)\]\([^)]+\)")
_URL = re.compile(r"https?://[^\s，。；、）)】」]+")
_LIST_MARK = re.compile(r"^\s*(?:[-*•]\s+|#{1,6}\s*|>\s*|\d{1,2}[.、)]\s*)", re.M)
_TABLE_ROW = re.compile(r"^\s*\|.*\|\s*$", re.M)
_EMOJI = re.compile("[\U0001F000-\U0001FAFF\u2600-\u27BF\uFE0F\u200D]+")
_SENTENCE = re.compile(r"[^。！？!?…\n]+[。！？!?…]*")


def speakable(text: str) -> str:
    """Drop what only makes sense on screen. Plain sentences pass unchanged."""
    text = _CODE.sub("\n", text)
    text = _TABLE_ROW.sub("", text)
    text = _LINK.sub(r"\1", text)
    text = _URL.sub("链接", text)
    text = _LIST_MARK.sub("", text)
    text = _EMOJI.sub("", text)
    text = re.sub(r"\*\*|__|`", "", text)
    return re.sub(r"\n{2,}", "\n", text).strip()


def spoken_version(reply: str, spoken: str | None = None) -> str:
    """What she says aloud. Long replies stay on screen; the voice carries the point."""
    full = speakable(reply)
    if spoken and spoken.strip() and len(full) > SPOKEN_FULL_CHARS:
        short = speakable(spoken)
        if short and len(short) <= SPOKEN_FULL_CHARS + 30:
            return short
    if not full:
        return "我写在聊天框里啦，你看一下。"
    if len(full) <= SPOKEN_FULL_CHARS:
        return full
    picked = ""
    for sentence in _SENTENCE.findall(full):
        sentence = sentence.strip()
        if picked and len(picked) + len(sentence) > SPOKEN_EXCERPT_CHARS:
            break
        picked += sentence
        if len(picked) >= SPOKEN_EXCERPT_CHARS:
            break
    if len(picked) > SPOKEN_FULL_CHARS + 30:
        cut = max(picked.rfind(mark, 0, SPOKEN_FULL_CHARS) for mark in "，、；：,")
        picked = picked[:cut if cut > 20 else SPOKEN_FULL_CHARS].rstrip("，、；：,") + "。"
    if picked[-1:] not in "。！？!?…～~":
        picked += "。"
    return picked + "剩下的我写在聊天框里啦。"


# --- working or chatting --------------------------------------------------

_WORK = re.compile(
    r"文件|文件夹|目录|路径|桌面上的|剪贴板|屏幕|截图|窗口|命令|脚本|运行|代码|报错|仓库|github|issue|pull request|\bpr\b|"
    r"邮件|邮箱|gmail|收件|发给|网页|网站|浏览器|链接|https?://|搜索|搜一?下|查一?下|查查|查询|检索|下载|上传|云盘|drive|"
    r"写入|保存到|新建|创建|整理|统计|翻译|总结|润色|改写|写一[封篇份段个]|列(?:一?个|出)|表格|清单|方案|计划书|"
    r"帮我(?!想|选|记)|替我|给我(?:做|写|查|找|看看)|[a-z]:\\|\.(?:txt|md|csv|json|py|docx?|xlsx?|pdf)\b",
    re.I)


def looks_like_work(text: str) -> bool:
    return bool(_WORK.search(text or ""))


@dataclass(frozen=True)
class Toolbox:
    server: str
    summary: str
    cue: re.Pattern[str]


def _cue(pattern: str) -> re.Pattern[str]:
    return re.compile(pattern, re.I)


TOOLBOXES: tuple[Toolbox, ...] = (
    Toolbox("search", "联网搜索公开资料", _cue(r"搜|查|最新|新闻|资料|比赛|赛程|天气|价格|多少钱|官网|联网|网上|search")),
    Toolbox("browser", "打开并操作网页", _cue(r"网页|网站|浏览器|链接|https?://|www\.|打开.{0,12}(?:页|站)|点击|登录|browser")),
    Toolbox("github", "GitHub 仓库、议题、代码", _cue(r"github|仓库|issue|议题|工单|pull request|\bpr\b|commit|提交记录|分支|\brepo")),
    Toolbox("gmail", "读取和发送邮件", _cue(r"邮件|邮箱|收件|发信|寄给|发给|gmail|mail|[\w.+-]+@[\w-]+\.")),
    Toolbox("drive", "Google 云盘文件", _cue(r"云盘|网盘|drive|google ?文档")),
)
OPEN_TOOLBOX = "open_toolbox"


def toolboxes_for(text: str, servers: Iterable[str]) -> set[str]:
    """Servers whose tools should already be on the table for this message."""
    known = {box.server: box for box in TOOLBOXES}
    wanted = set()
    for server in servers:
        box = known.get(server)
        # A server this module does not know is always offered; hiding it would
        # silently remove something the owner configured.
        if box is None or box.cue.search(text or ""):
            wanted.add(server)
    return wanted


def toolbox_schema(closed: Sequence[str]) -> dict[str, object]:
    known = {box.server: box.summary for box in TOOLBOXES}
    listing = "；".join(f"{name}：{known.get(name, name)}" for name in closed)
    return {"type": "function", "function": {
        "name": OPEN_TOOLBOX,
        "description": "打开一组暂时收起的工具，打开后本轮就能调用。只有确实要做这类事时才打开。可打开：" + listing,
        "parameters": {"type": "object", "properties": {
            "name": {"type": "string", "enum": list(closed)}}, "required": ["name"]}}}


# --- wording when something goes wrong --------------------------------------

def failure_line(message: str, *, working: bool) -> str:
    """An honest line in her own voice. The raw reason stays in the event log."""
    text = message or ""
    if re.search(r"401|403|鉴权|密钥|api key|未配置", text, re.I):
        line = "我这边连不上大脑了，好像是模型的密钥不对，要麻烦你看一下设置。"
    elif re.search(r"429|402|余额|quota|套餐|使用上限", text, re.I):
        line = "模型的额度好像用完了，我一时想不出话来，要等你充一下或者换一个。"
    elif re.search(r"超时|timeout|timed out", text, re.I):
        line = "唔，我想了好久没想出来，像是网络太慢了。你再说一次好不好？"
    elif re.search(r"HTTP [45]\d\d", text):
        line = "模型那边好像出了点状况，刚才没答上来。过一会儿你再说一次试试？"
    elif re.search(r"网络|连接|connect|dns|ssl|reset", text, re.I):
        line = "哎呀，网络断了一下，刚才那句我没接住。你再说一次好不好？"
    else:
        line = "唔，这次模型给我的回答是坏的，我没敢用。你再说一次好不好？"
    return line + ("前面已经做完的都还在，我不会重复去做。" if working else "")
