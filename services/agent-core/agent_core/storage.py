from __future__ import annotations

import os

import re
import sqlite3
from pathlib import Path
from typing import Any


def default_data_dir() -> Path:
    configured = os.getenv("ANIME_AGENT_DATA_DIR", "").strip()
    if configured:
        return Path(configured)
    local_app_data = os.getenv("LOCALAPPDATA", "")
    if local_app_data:
        return Path(local_app_data) / "AnimeAgent" / "data"
    return Path("data")


# zcode (2026-09-07): above this bigram-Dice similarity a new confirmed fact for
# the same attribute is treated as an update; the old one becomes 'superseded'.
FACT_SUPERSEDE_SIMILARITY = 0.55

# Pending facts are injected tagged so life events stay reachable before the
# review UI exists — except sensitive ones (the original privacy contract:
# bank-card style pending facts must never reach the prompt).
_PENDING_SENSITIVE_MARKERS = ("密码", "银行卡", "卡号", "身份证", "尾号", "验证码")
_SENSITIVE_DIGIT_RUN = re.compile(r"\d{6,}")


def _pending_recallable(content: str) -> bool:
    if any(marker in content for marker in _PENDING_SENSITIVE_MARKERS):
        return False
    return _SENSITIVE_DIGIT_RUN.search(content) is None


# "<attribute>是<value>": the attribute is what a newer fact may overwrite.
# Markers inside ordinary words (认为, 总是, 叫醒) are not attribute boundaries.
_FACT_SLOT = re.compile(r"^(.+?)(?:改为|改成|变成了?|变为|(?<![认因作成])为|(?<![总但只于还就])是|叫(?!醒)|[:：])(.+)$")
# Adverbs a correction adds without changing the attribute ("其实是", "现在是").
_FACT_FILLER = re.compile(r"其实|现在|目前|如今|已经|已")
# Compared with these removed, "有驾照" equals "没有驾照" and "有糖" equals "没有糖".
_FACT_NEGATION = re.compile(r"不再|不|没有|没|有")
# Values directly after one of these verbs can all hold at once ("用户喜欢猫" /
# "用户喜欢狗", "养了两只猫" / "养了两只狗"), so the shared prefix must END in
# the verb phrase; "爱人在" or "有一份工作在" do not count. "最喜欢" and the like
# make the slot single-valued again.
_COUNT = r"(?:[0-9一二两三四五六七八九十几]*[只条个本首部])?"
_MULTI_VALUED = re.compile(
    rf"(?:(?:喜欢|爱|讨厌|害怕)(?:听|看|玩|吃|喝|去|用)?|想去|去过|看过|听过|吃过|玩过|认为|觉得|会说|会|养了?|有){_COUNT}$")
_SINGLE_VALUED = re.compile(r"最(?:喜欢|爱|讨厌|害怕|想)")
# A changed count ("一只猫" -> "两只猫") needs a measure word after the number,
# so titles such as 七里香 or 90年代 are not read as counts.
_COUNTED = re.compile(r"[0-9一二两三四五六七八九十几]+[只条个本首部岁次辆套]")


def _supersedes(new: str, old: str) -> bool:
    """Whether a newly confirmed fact replaces an older confirmed one.

    Starts from the original bigram-Dice rule (similar wording supersedes) and
    only adds: exact duplicates, negations of the same statement and changed
    counts supersede; facts naming different "<attribute>是<value>" attributes,
    or further items of a multi-valued preference, are kept side by side."""
    if new == old:
        return True
    a, b = _FACT_FILLER.sub("", new), _FACT_FILLER.sub("", old)
    if _FACT_NEGATION.sub("", a) == _FACT_NEGATION.sub("", b):
        return True
    if _fact_similarity(a, b) < FACT_SUPERSEDE_SIMILARITY:
        return False
    slot_a, slot_b = _FACT_SLOT.match(a), _FACT_SLOT.match(b)
    if slot_a and slot_b:
        return slot_a.group(1) == slot_b.group(1)
    shared = os.path.commonprefix([a, b])
    if _COUNTED.match(a[len(shared):]) and _COUNTED.match(b[len(shared):]):
        return True
    return not (_MULTI_VALUED.search(shared) and not _SINGLE_VALUED.search(shared))


def _fact_similarity(a: str, b: str) -> float:
    bigrams_a = {a[i : i + 2] for i in range(len(a) - 1)}
    bigrams_b = {b[i : i + 2] for i in range(len(b) - 1)}
    if not bigrams_a or not bigrams_b:
        return 0.0
    return 2 * len(bigrams_a & bigrams_b) / (len(bigrams_a) + len(bigrams_b))


class MemoryStore:
    def __init__(self, data_dir: Path | None = None) -> None:
        directory = data_dir or default_data_dir()
        directory.mkdir(parents=True, exist_ok=True)
        self.path = directory / "anime-agent.sqlite3"
        self.connection = sqlite3.connect(self.path, check_same_thread=False)
        self.connection.row_factory = sqlite3.Row
        self.connection.execute("PRAGMA journal_mode=WAL")
        self._migrate()

    def _migrate(self) -> None:
        self.connection.executescript(
            """
            CREATE TABLE IF NOT EXISTS messages (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                role TEXT NOT NULL,
                content TEXT NOT NULL,
                request_id TEXT NOT NULL DEFAULT '',
                created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
            );
            CREATE TABLE IF NOT EXISTS events (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                event_type TEXT NOT NULL,
                payload TEXT NOT NULL DEFAULT '{}',
                created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
            );
            CREATE TABLE IF NOT EXISTS settings (
                key TEXT PRIMARY KEY,
                value TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS sessions (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                title TEXT NOT NULL DEFAULT '新对话',
                created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
                updated_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
            );
            CREATE TABLE IF NOT EXISTS facts (
                fact_id INTEGER PRIMARY KEY AUTOINCREMENT,
                session_id INTEGER,
                scope TEXT NOT NULL DEFAULT 'global',
                content TEXT NOT NULL,
                status TEXT NOT NULL DEFAULT 'pending',
                source_request_id TEXT NOT NULL DEFAULT '',
                created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
            );
            """
        )
        columns = {row[1] for row in self.connection.execute("PRAGMA table_info(messages)")}
        if "conversation_id" not in columns:
            self.connection.execute(
                "ALTER TABLE messages ADD COLUMN conversation_id INTEGER NOT NULL DEFAULT 0"
            )
        session_count = self.connection.execute("SELECT COUNT(*) AS n FROM sessions").fetchone()["n"]
        if session_count == 0:
            has_messages = self.connection.execute(
                "SELECT COUNT(*) AS n FROM messages"
            ).fetchone()["n"] > 0
            cursor = self.connection.execute(
                "INSERT INTO sessions (title) VALUES (?)",
                ("初始会话" if has_messages else "新对话",),
            )
            self.connection.execute(
                "UPDATE messages SET conversation_id = ? WHERE conversation_id = 0",
                (cursor.lastrowid,),
            )
        self.connection.commit()

    def get_session(self, session_id: int) -> dict[str, Any]:
        row = self.connection.execute(
            "SELECT id, title, created_at, updated_at FROM sessions WHERE id = ?",
            (session_id,),
        ).fetchone()
        return dict(row)

    def create_session(self, title: str = "新对话") -> dict[str, Any]:
        cursor = self.connection.execute(
            "INSERT INTO sessions (title, updated_at) VALUES (?, strftime('%Y-%m-%d %H:%M:%f', 'now'))",
            (title,),
        )
        self.connection.commit()
        return self.get_session(cursor.lastrowid)

    def delete_session(self, session_id: int) -> bool:
        row = self.connection.execute(
            "SELECT 1 FROM sessions WHERE id = ?", (session_id,)
        ).fetchone()
        if row is None:
            return False
        self.connection.execute(
            "DELETE FROM messages WHERE conversation_id = ?", (session_id,)
        )
        self.connection.execute(
            "DELETE FROM sessions WHERE id = ?", (session_id,)
        )
        self.connection.commit()
        if self.latest_session_id() is None:
            self.create_session()
        return True

    def rename_session(self, session_id: int, title: str) -> bool:
        clean = " ".join(str(title or "").split())
        if not clean:
            return False
        row = self.connection.execute(
            "SELECT 1 FROM sessions WHERE id = ?", (session_id,)
        ).fetchone()
        if row is None:
            return False
        self.connection.execute(
            "UPDATE sessions SET title = ?, updated_at = strftime('%Y-%m-%d %H:%M:%f', 'now') WHERE id = ?",
            (clean[:24], session_id),
        )
        self.connection.commit()
        return True

    def list_sessions(self) -> list[dict[str, Any]]:
        rows = self.connection.execute(
            "SELECT id, title, created_at, updated_at FROM sessions s WHERE EXISTS (SELECT 1 FROM messages m WHERE m.conversation_id = s.id) ORDER BY updated_at DESC, id DESC"
        ).fetchall()
        return [dict(row) for row in rows]

    def latest_session_id(self) -> int | None:
        row = self.connection.execute(
            "SELECT id FROM sessions ORDER BY updated_at DESC, id DESC LIMIT 1"
        ).fetchone()
        return int(row["id"]) if row else None


    def sweep_empty_sessions(self) -> list[int]:
        """Delete sessions with zero messages; wake and the new-chat button
        create shells eagerly, so empties must never linger (GPT-style)."""
        rows = self.connection.execute(
            "SELECT id FROM sessions WHERE NOT EXISTS (SELECT 1 FROM messages m WHERE m.conversation_id = sessions.id)"
        ).fetchall()
        swept = [int(row["id"]) for row in rows]
        if swept:
            self.connection.execute(
                "DELETE FROM sessions WHERE NOT EXISTS (SELECT 1 FROM messages m WHERE m.conversation_id = sessions.id)"
            )
            self.connection.commit()
        return swept

    def load_messages(
        self, limit: int = 20, conversation_id: int | None = None
    ) -> list[dict[str, str]]:
        session_id = conversation_id if conversation_id is not None else self.latest_session_id()
        if session_id is None:
            return []
        rows = self.connection.execute(
            "SELECT role, content FROM messages WHERE conversation_id = ? ORDER BY id DESC LIMIT ?",
            (session_id, limit),
        ).fetchall()
        return [
            {"role": str(row["role"]), "content": str(row["content"])}
            for row in reversed(rows)
        ]

    def load_history(
        self, limit: int = 50, conversation_id: int | None = None
    ) -> list[dict[str, str]]:
        session_id = conversation_id if conversation_id is not None else self.latest_session_id()
        if session_id is None:
            return []
        rows = self.connection.execute(
            "SELECT role, content, created_at FROM messages WHERE conversation_id = ? ORDER BY id DESC LIMIT ?",
            (session_id, limit),
        ).fetchall()
        return [
            {
                "role": str(row["role"]),
                "text": str(row["content"]),
                "createdAt": str(row["created_at"]),
            }
            for row in reversed(rows)
        ]

    def add_message(
        self,
        role: str,
        content: str,
        request_id: str = "",
        conversation_id: int | None = None,
    ) -> int:
        session_id = conversation_id if conversation_id is not None else self.latest_session_id()
        if session_id is None:
            session_id = self.create_session()["id"]
        self.connection.execute(
            "INSERT INTO messages (role, content, request_id, conversation_id) VALUES (?, ?, ?, ?)",
            (role, content, request_id, session_id),
        )
        if role == "user":
            title = content.strip()[:12]
            if title:
                self.connection.execute(
                    "UPDATE sessions SET title = ? WHERE id = ? AND title = '新对话'",
                    (title, session_id),
                )
        self.connection.execute(
            "UPDATE sessions SET updated_at = strftime('%Y-%m-%d %H:%M:%f', 'now') WHERE id = ?",
            (session_id,),
        )
        self.connection.commit()
        return session_id

    def delete_message(self, request_id: str) -> bool:
        """Remove the user row persisted for a request (superseded turns must
        not linger in history or feed the next LLM context)."""
        cursor = self.connection.execute(
            "DELETE FROM messages WHERE request_id = ? AND role = 'user'",
            (request_id,),
        )
        self.connection.commit()
        return cursor.rowcount > 0

    def add_event(self, event_type: str, payload: dict[str, Any] | None = None) -> None:
        import json

        self.connection.execute(
            "INSERT INTO events (event_type, payload) VALUES (?, ?)",
            (event_type, json.dumps(payload or {}, ensure_ascii=False)),
        )
        self.connection.commit()

    def add_fact(
        self,
        content: str,
        session_id: int | None = None,
        scope: str = "global",
        status: str = "pending",
        source_request_id: str = "",
    ) -> int:
        """Persist a memory candidate. Pending facts are never injected into
        the prompt untagged; only confirmed ones participate in recall
        verbatim. A newly confirmed fact supersedes an older confirmed fact
        of the same scope when the two are lexically near-duplicates (the
        T2+ exam contradiction case: "最喜欢的歌手是A" then "...是B")."""
        cursor = self.connection.execute(
            "INSERT INTO facts (session_id, scope, content, status, source_request_id)"
            " VALUES (?, ?, ?, ?, ?)",
            (session_id, scope, content, status, source_request_id),
        )
        fact_id = int(cursor.lastrowid)
        if status == "confirmed":
            same_scope = (
                "scope = 'global'" if scope == "global" else "scope = 'session' AND session_id = ?",
                (session_id,) if scope != "global" else (),
            )
            rows = self.connection.execute(
                f"SELECT fact_id, content FROM facts WHERE fact_id != ? AND status = 'confirmed' AND {same_scope[0]}",
                (fact_id, *same_scope[1]),
            ).fetchall()
            for row in rows:
                if _supersedes(content, str(row["content"])):
                    self.connection.execute(
                        "UPDATE facts SET status = 'superseded' WHERE fact_id = ?",
                        (row["fact_id"],),
                    )
        self.connection.commit()
        return fact_id

    def set_fact_status(self, fact_id: int, status: str) -> bool:
        cursor = self.connection.execute(
            "UPDATE facts SET status = ? WHERE fact_id = ?",
            (status, fact_id),
        )
        self.connection.commit()
        return cursor.rowcount > 0

    def recall_facts(self, session_id: int | None = None) -> list[str]:
        """Facts visible to a session: confirmed facts verbatim plus the
        session's own pending facts tagged （待确认） (T2+ exam fix: life-event
        facts must stay reachable before the review UI exists). Superseded
        facts are never returned."""
        rows = self.connection.execute(
            "SELECT content, status FROM facts"
            " WHERE status IN ('confirmed', 'pending')"
            " AND (scope = 'global' OR session_id = ?)"
            " ORDER BY CASE status WHEN 'confirmed' THEN 0 ELSE 1 END, fact_id DESC",
            (session_id,),
        ).fetchall()
        return [
            str(row["content"]) if row["status"] == "confirmed"
            else f"{row['content']}（待确认）"
            for row in rows
            if row["status"] == "confirmed" or _pending_recallable(str(row["content"]))
        ]

    def pending_facts(self) -> list[dict[str, Any]]:
        rows = self.connection.execute(
            "SELECT fact_id, session_id, scope, content, source_request_id, created_at"
            " FROM facts WHERE status = 'pending' ORDER BY fact_id DESC"
        ).fetchall()
        return [dict(row) for row in rows]

    def close(self) -> None:
        self.connection.close()
