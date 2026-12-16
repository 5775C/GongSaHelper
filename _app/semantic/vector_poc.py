"""Offline, standalone retrieval POC; not wired into ArtCraft 1.0 or 1.1 UI."""
from dataclasses import dataclass
from array import array
import hashlib
import json
import math
import re
import sqlite3
import sys

@dataclass(frozen=True)
class Source:
    project: str
    registration: str
    sha256: str

@dataclass(frozen=True)
class Chunk:
    source: Source
    locator: str
    text_sha256: str
    # locator must be an opaque, immutable anchor ID minted by the host.
    @property
    def key(self):
        data = (self.source.project, self.source.registration,
                self.source.sha256, self.locator, self.text_sha256)
        return hashlib.sha256(json.dumps(data, ensure_ascii=False).encode()).hexdigest()

def unit(values, dimension):
    values = tuple(float(x) for x in values)
    if len(values) != dimension or not all(map(math.isfinite, values)):
        raise ValueError("invalid vector")
    length = math.hypot(*values)
    if length == 0 or not math.isfinite(length):
        raise ValueError("invalid norm")
    return tuple(x / length for x in values)

def encode(values):
    a = array("f", values)
    if a.itemsize != 4:
        raise ValueError("float32 unavailable")
    if sys.byteorder != "little":
        a.byteswap()
    return a.tobytes()

def decode(blob):
    a = array("f")
    a.frombytes(blob)
    if sys.byteorder != "little":
        a.byteswap()
    return a

class Index:
    def __init__(self, db, project, signature, dimension):
        if not project or not signature or dimension not in range(1, 2049):
            raise ValueError("invalid index configuration")
        self.db, self.project, self.dimension = db, project, dimension
        with db:
            db.execute("""CREATE TABLE IF NOT EXISTS meta(
              slot INTEGER PRIMARY KEY CHECK(slot=1),
              project TEXT NOT NULL, signature TEXT NOT NULL, dimension INTEGER NOT NULL)""")
            db.execute("INSERT OR IGNORE INTO meta VALUES(1,?,?,?)", (project, signature, dimension))
            if db.execute("SELECT project,signature,dimension FROM meta WHERE slot=1").fetchone() != (
                project, signature, dimension
            ):
                raise ValueError("index project/model/recipe mismatch; build new sidecar")
            db.execute("""CREATE TABLE IF NOT EXISTS chunks(
              key TEXT PRIMARY KEY, registration TEXT NOT NULL, sha TEXT NOT NULL,
              locator TEXT NOT NULL, text_sha TEXT NOT NULL, vector BLOB NOT NULL)""")
            db.execute("CREATE INDEX IF NOT EXISTS scope ON chunks(registration,sha)")

    def put(self, rows, allowed):
        """Atomic batch. Caller supplies current authorized sources, never user SQL."""
        allowed = frozenset(allowed)
        packed = []
        for chunk, vec in rows:
            if (chunk.source.project != self.project or chunk.source not in allowed or
                not re.fullmatch(r"[0-9a-f]{64}", chunk.source.sha256) or
                not re.fullmatch(r"[0-9a-f]{64}", chunk.text_sha256) or not chunk.locator):
                raise ValueError("chunk outside active scope or missing provenance")
            packed.append((chunk.key, chunk.source.registration, chunk.source.sha256,
                           chunk.locator, chunk.text_sha256, encode(unit(vec, self.dimension))))
        with self.db:
            self.db.executemany("INSERT OR REPLACE INTO chunks VALUES(?,?,?,?,?,?)", packed)
        return len(packed)

    def prune(self, allowed):
        """Logical deletion only; not a secure erase of DB/WAL/backups."""
        allowed = frozenset(allowed)
        with self.db:
            pairs = self.db.execute("SELECT DISTINCT registration,sha FROM chunks").fetchall()
            gone = [p for p in pairs if Source(self.project, *p) not in allowed]
            self.db.executemany("DELETE FROM chunks WHERE registration=? AND sha=?", gone)

    def search(self, query, allowed, limit=20):
        """Return IDs/locators only. Scope before scoring, not after top-k."""
        if not 1 <= limit <= 100:
            raise ValueError("invalid candidate limit")
        v = unit(query, self.dimension)
        pairs = sorted((s.registration, s.sha256) for s in frozenset(allowed) if s.project == self.project)
        # Exact CPU oracle. SQLite loads only eligible pairs; bounded heap retains the top-k.
        from heapq import nsmallest
        def ranked():
            for registration, sha in pairs:
                for key, locator, text_sha, blob in self.db.execute(
                        "SELECT key,locator,text_sha,vector FROM chunks WHERE registration=? AND sha=?",
                        (registration, sha)):
                    if len(blob) != self.dimension * 4:
                        raise ValueError("invalid vector length; rebuild sidecar")
                    data = decode(blob)
                    score = math.fsum(x*y for x, y in zip(v, data))
                    if not math.isfinite(score):
                        raise ValueError("invalid score; rebuild sidecar")
                    yield (-score, key, Chunk(Source(self.project, registration, sha), locator, text_sha))
        return [chunk for _, _, chunk in nsmallest(limit, ranked())]

def resolve(candidates, live_allowed, read_verified):
    """Host resolves each locator and its text digest against the current authorized revision.
    The integration must also recheck scope at the actual return/dispatch boundary."""
    results = []
    for chunk in candidates:
        if chunk.source not in live_allowed():
            continue
        text = read_verified(chunk)
        if (isinstance(text, str) and
            hashlib.sha256(text.encode()).hexdigest() == chunk.text_sha256 and
            chunk.source in live_allowed()):
            results.append((chunk, text))
    return results

def retrieve(lexical, exact_query, semantic, *, limit=20, log_code=lambda _: None):
    """Exact/structured queries keep the original lane; semantic is a candidate-only addition."""
    lexical = list(dict.fromkeys(lexical))
    if exact_query:
        return lexical[:limit]
    try:
        vector = list(dict.fromkeys(semantic()))
    except (OSError, sqlite3.Error, ValueError, RuntimeError):
        log_code("SEMANTIC_UNAVAILABLE")
        return lexical[:limit]
    scores = {}
    for lane in (lexical, vector):
        for rank, item in enumerate(lane, 1):
            scores[item] = scores.get(item, 0) + 1 / (60 + rank)
    return sorted(scores, key=lambda item: (-scores[item], item.key))[:limit]
