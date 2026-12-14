
"""Local case metadata. Images and face embeddings have no storage representation."""

from contextlib import contextmanager
from dataclasses import asdict
import json
from pathlib import Path
import secrets
import sqlite3
import time
from uuid import uuid4

from .screening import Direction, Result

CHALLENGE_SECONDS = 180
RETENTION_SECONDS = 7 * 86400
PRIVACY_VERSION = "local-synthetic-v1"


class Conflict(ValueError):
    pass


class CaseStore:
    def __init__(self, path: Path):
        self.path = path

    @contextmanager
    def transaction(self):
        connection = sqlite3.connect(self.path, timeout=5)
        connection.row_factory = sqlite3.Row
        try:
            connection.execute("PRAGMA foreign_keys = ON")
            connection.execute("PRAGMA secure_delete = ON")
            connection.execute("BEGIN IMMEDIATE")
            with connection:
                yield connection
        finally:
            connection.close()

    def initialize(self) -> None:
        self.path.parent.mkdir(parents=True, exist_ok=True)
        with self.transaction() as db:
            db.execute("""CREATE TABLE IF NOT EXISTS challenges (
                id TEXT PRIMARY KEY, resident TEXT NOT NULL, direction TEXT NOT NULL,
                expires_at INTEGER NOT NULL
            )""")
            db.execute("""CREATE TABLE IF NOT EXISTS cases (
                id TEXT PRIMARY KEY, resident TEXT NOT NULL, id_type TEXT NOT NULL,
                privacy_version TEXT NOT NULL, submitted_at INTEGER NOT NULL,
                status TEXT NOT NULL, screening TEXT, decision TEXT
            )""")
            db.execute("""CREATE TABLE IF NOT EXISTS audit (
                id INTEGER PRIMARY KEY, case_id TEXT NOT NULL REFERENCES cases(id) ON DELETE CASCADE,
                actor TEXT NOT NULL, action TEXT NOT NULL, at INTEGER NOT NULL
            )""")
            for case in db.execute("SELECT id FROM cases WHERE status = 'processing'").fetchall():
                self._finish(db, case["id"], Result("processing_error", "screening_interrupted"))
        self.purge()

    def purge(self) -> None:
        now = int(time.time())
        with self.transaction() as db:
            db.execute("DELETE FROM challenges WHERE expires_at <= ?", (now,))
            db.execute("DELETE FROM cases WHERE submitted_at <= ?", (now - RETENTION_SECONDS,))

    @staticmethod
    def _event(db, case_id: str, actor: str, action: str) -> None:
        db.execute(
            "INSERT INTO audit (case_id, actor, action, at) VALUES (?, ?, ?, ?)",
            (case_id, actor, action, int(time.time())),
        )

    @staticmethod
    def _guard_pending(db, resident: str) -> None:
        pending = db.execute(
            "SELECT 1 FROM cases WHERE resident = ? AND status IN ('processing','pending_review')",
            (resident,),
        ).fetchone()
        if pending:
            raise Conflict("pending_case_exists")

    def challenge(self, resident: str) -> dict:
        challenge_id = str(uuid4())
        direction: Direction = secrets.choice(("left", "right"))
        expires_at = int(time.time()) + CHALLENGE_SECONDS
        with self.transaction() as db:
            self._guard_pending(db, resident)
            # The newest challenge supersedes any unfinished capture for this resident.
            db.execute("DELETE FROM challenges WHERE resident = ?", (resident,))
            db.execute(
                "INSERT INTO challenges VALUES (?, ?, ?, ?)",
                (challenge_id, resident, direction, expires_at),
            )
        return {"id": challenge_id, "direction": direction, "expires_at": expires_at}

    def start(self, resident: str, challenge_id: str, id_type: str) -> tuple[str, Direction]:
        case_id = str(uuid4())
        now = int(time.time())
        with self.transaction() as db:
            self._guard_pending(db, resident)
            row = db.execute(
                "DELETE FROM challenges WHERE id=? AND resident=? AND expires_at>? RETURNING direction",
                (challenge_id, resident, now),
            ).fetchone()
            if row is None:
                raise Conflict("capture_challenge_expired")
            db.execute(
                "INSERT INTO cases VALUES (?, ?, ?, ?, ?, 'processing', NULL, NULL)",
                (case_id, resident, id_type, PRIVACY_VERSION, now),
            )
            self._event(db, case_id, "resident", "submitted")
        return case_id, row["direction"]

    def _finish(self, db, case_id: str, result: Result) -> None:
        status = "pending_review" if result.outcome in ("passed", "review_required") else "capture_pending"
        db.execute(
            "UPDATE cases SET status=?, screening=? WHERE id=? AND status='processing'",
            (status, json.dumps(asdict(result)), case_id),
        )
        self._event(db, case_id, "screening_service", result.outcome)

    def finish(self, case_id: str, result: Result) -> dict:
        with self.transaction() as db:
            self._finish(db, case_id, result)
            return self._case(db, case_id)

    @staticmethod
    def _summary(row) -> dict:
        return {
            "id": row["id"],
            "id_type": row["id_type"],
            "submitted_at": row["submitted_at"],
            "status": row["status"],
            "screening": json.loads(row["screening"]) if row["screening"] else None,
            "decision": row["decision"],
        }

    def _case(self, db, case_id: str) -> dict:
        return self._summary(db.execute("SELECT * FROM cases WHERE id=?", (case_id,)).fetchone())

    def latest(self, resident: str) -> dict | None:
        with self.transaction() as db:
            row = db.execute(
                "SELECT * FROM cases WHERE resident=? ORDER BY submitted_at DESC, rowid DESC LIMIT 1",
                (resident,),
            ).fetchone()
        return self._summary(row) if row else None

    def queue(self) -> list[dict]:
        with self.transaction() as db:
            rows = db.execute(
                """SELECT * FROM cases WHERE status = 'pending_review'
                   ORDER BY CASE json_extract(screening, '$.outcome') WHEN 'review_required' THEN 0 ELSE 1 END,
                            submitted_at, rowid LIMIT 100"""
            ).fetchall()
        return [self._summary(row) for row in rows]

    def decide(self, case_id: str, decision: str) -> dict:
        status = "capture_pending" if decision == "request_recapture" else "review_recorded"
        with self.transaction() as db:
            updated = db.execute(
                "UPDATE cases SET status=?, decision=? WHERE id=? AND status='pending_review'",
                (status, decision, case_id),
            )
            if updated.rowcount != 1:
                raise Conflict("case_unavailable")
            self._event(db, case_id, "community_affairs_reviewer", decision)
            return self._case(db, case_id)

    def audit(self, case_id: str) -> list[dict]:
        with self.transaction() as db:
            return [
                dict(row) for row in db.execute(
                    "SELECT actor, action, at FROM audit WHERE case_id=? ORDER BY id", (case_id,),
                )
            ]
