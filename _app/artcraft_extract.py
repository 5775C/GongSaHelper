#!/usr/bin/env python3
"""Read-only DWG/PDF evidence extraction for ArtCraft. No model/network calls."""
import argparse
from datetime import datetime, timezone
import base64
import hashlib
import importlib.util
import json
import math
import os
from pathlib import Path
import queue
import re
import shutil
import sqlite3
from contextlib import closing, ExitStack
import struct
import subprocess
import sys
import tempfile
import threading
import time
import xml.etree.ElementTree as ET

CAD_COMMIT = "8c0f7658a3cadea9c9b303bd1cc80b5108328bc6"
LIMIT = 64 * 1024**2
# Keep in sync with Get-ArtCraftPdfFileLimit (ArtCraftPdfExtraction.ps1).
PDF_FILE_LIMIT = 128 * 1024**2

class ExtractionError(Exception):
    pass


class OutputLimitError(ExtractionError):
    pass


class ToolTimeoutError(ExtractionError):
    pass


class ListExtractionError(ExtractionError):
    def __init__(self, reason, expected, observed):
        super().__init__(reason)
        self.expected = expected
        self.observed = observed

def describe(exc):
    return str(exc).replace("\x00", "")[:1800]

def emit(path, value):
    temp = path.with_suffix(path.suffix + ".tmp")
    with temp.open("x", encoding="utf-8", newline="\n") as out:
        json.dump(value, out, ensure_ascii=False, indent=2, allow_nan=False)
        out.write("\n")
    os.replace(temp, path)

def record_progress(output, stage, *counts):
    # Diagnostics only: never include paths, file contents, or subprocess output.
    try:
        with (output / "progress.log").open("a", encoding="ascii", newline="\n") as log:
            print(datetime.now(timezone.utc).isoformat(timespec="seconds"), stage, *counts, file=log)
    except OSError:
        pass  # Progress logging must not stop extraction.


def digest(path):
    sha = hashlib.sha256()
    with path.open("rb") as src:
        for data in iter(lambda: src.read(1024**2), b""):
            sha.update(data)
    return sha.hexdigest()

def verified(row, path):
    if not path.is_file() or path.is_symlink():
        raise ExtractionError("source missing, symbolic, or not a regular file")
    if path.stat().st_size != row["bytes"] or digest(path) != row["sha256"]:
        raise ExtractionError("source bytes or SHA-256 differ from the frozen manifest")

def run(argv, timeout=45, cwd=None):
    """Bound temporary capture while the child is running, not after it exits."""
    env = os.environ.copy()
    env["LC_ALL"] = "C"
    with tempfile.TemporaryFile() as stdout, tempfile.TemporaryFile() as stderr:
        p = subprocess.Popen([str(x) for x in argv], cwd=cwd, env=env, stdin=subprocess.DEVNULL,
                             stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                             creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
        failures = []
        failed = threading.Event()

        def capture(pipe, target, cap, label):
            try:
                remaining = cap
                with pipe:
                    while True:
                        block = pipe.read1(min(256 * 1024, remaining + 1))
                        if not block:
                            return
                        if len(block) > remaining:
                            raise OutputLimitError(f"tool {label} exceeded {cap // (1024**2)} MiB")
                        target.write(block)
                        remaining -= len(block)
            except (ExtractionError, OSError, ValueError) as e:
                failures.append(e)
                failed.set()

        workers = [threading.Thread(target=capture, args=(p.stdout, stdout, LIMIT, "stdout"), daemon=True),
                   threading.Thread(target=capture, args=(p.stderr, stderr, 8 * 1024**2, "stderr"), daemon=True)]
        deadline = time.monotonic() + timeout
        for worker in workers:
            worker.start()
        try:
            while p.poll() is None:
                if failures:
                    raise failures[0]
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    raise ToolTimeoutError(Path(argv[0]).name + " timed out")
                failed.wait(min(0.05, remaining))
            for worker in workers:
                worker.join(max(0, deadline - time.monotonic()))
            if failures:
                raise failures[0]
            if any(worker.is_alive() for worker in workers):
                raise ExtractionError(Path(argv[0]).name + " output capture timed out")
            stdout.seek(0); stderr.seek(0)
            output = stdout.read().decode("utf-8", errors="strict")
            notes = stderr.read(16384).decode("utf-8", errors="replace").strip()
            if p.returncode:
                raise ExtractionError(f"{Path(argv[0]).name} failed ({p.returncode}): {notes[:1000]}")
            return output, notes
        finally:
            if p.poll() is None:
                p.kill()
                p.wait(timeout=5)
            for worker in workers:
                if worker.is_alive():
                    worker.join(0.25)


def tool(name, folder=None, explicit=None):
    if explicit:
        p = Path(explicit).expanduser().resolve()
        return p if p.is_file() else None
    if folder:
        p = folder / (name + (".exe" if os.name == "nt" else ""))
        return p if p.is_file() else None
    found = shutil.which(name)
    return Path(found).resolve() if found else None

def png_size(path):
    with path.open("rb") as f:
        header = f.read(24)
    if len(header) != 24 or header[:8] != b"\x89PNG\r\n\x1a\n" or header[12:16] != b"IHDR":
        raise ExtractionError("invalid PNG output")
    return list(struct.unpack(">II", header[16:24]))

def pdf_load(name):
    spec = importlib.util.spec_from_file_location(name, Path(__file__).with_name(name+".py"))
    if spec is None or spec.loader is None:
        raise ExtractionError("PDF provider module missing")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module.extract


def pdf_extract(path, out, args, *, role=""):
    # The user selected PDFium as the sole PDF engine. A rendering failure is
    # reported as unavailable, never retried through another parser.
    methods = {"run": run, "error": ExtractionError, "emit": emit, "digest": digest,
               "png_size": png_size, "tool": tool, "describe": describe}
    try:
        return pdf_load("artcraft_pdfium_extract")(path, out, args, role=role, **methods)
    except (ExtractionError, OSError, ValueError, TypeError, KeyError, ImportError) as e:
        raise ExtractionError("PDFium could not process this PDF: " + describe(e)) from e
def cad_commands(cli, config, staging, drawing, commands):
    args = [cli, "run", "--config-dir", config]
    for name, data in commands:
        args += ["--cmd", f"{name} {json.dumps(data, ensure_ascii=False, separators=(',', ':'))}"]
    return run([*args, drawing], timeout=90, cwd=staging)

def json_lines(raw):
    return [json.loads(x) for x in raw.splitlines() if x.strip()]

def assert_space(rows, layout):
    lists = [row for row in rows if isinstance(row, list)]
    if len(lists) != 1 or any(not isinstance(x, dict) or "current" not in x for x in lists[0]):
        raise ExtractionError("layout.list could not verify active space")
    currents = [x.get("name") for x in lists[0] if x.get("current")]
    if currents != ([] if layout == "Model" else [layout]):
        raise ExtractionError("different active space than requested")
    return lists[0]

def extract_list(cli, config, staging, drawing, layout, kind, fout, max_items=None, on_batch=None):
    cmd = [("layout.set", {"name": layout}), ("layout.list", {})]
    limit, window = 256, 8
    offset, expected = 0, None
    warnings = []
    tuned = False
    try:
        while expected is None or (offset < expected and (max_items is None or offset < max_items)):
            stop = offset + limit if expected is None else min(offset + window * limit, expected)
            if max_items is not None:
                stop = min(stop, max_items)
            offsets = list(range(offset, stop, limit))
            if not offsets:
                break
            sizes = [limit if max_items is None else min(limit, max_items - off) for off in offsets]
            try:
                raw, notes = cad_commands(cli, config, staging, drawing,
                                          cmd + [(kind, {"limit": size, "offset": off})
                                                 for off, size in zip(offsets, sizes)])
            except (OutputLimitError, ToolTimeoutError) as error:
                if isinstance(error, ToolTimeoutError) and len(offsets) <= 8:
                    raise
                # Dense hatches and splines can make a single response much larger.
                # Retry the same range in smaller chunks; never drop it or raise the byte ceiling.
                if len(offsets) > 1:
                    window = max(1, len(offsets) // 2)
                elif limit > 1:
                    limit = max(1, limit // 2)
                else:
                    raise
                continue
            rows = json_lines(raw)
            assert_space(rows, layout)
            pages = [r for r in rows if isinstance(r, dict) and kind in r]
            if len(pages) != len(offsets):
                raise ExtractionError("unexpected page count from CADCraft " + kind)
            if notes and notes not in warnings and len(warnings) < 16:
                warnings.append(notes[:1200])
            for row, off, size in zip(pages, offsets, sizes):
                reported = row.get("count")
                if expected is None:
                    if type(reported) is not int or reported < 0:
                        raise ExtractionError("invalid CAD count")
                    expected = reported
                items = row[kind]
                if (type(reported) is not int or expected != reported or row.get("offset") != off or
                        not isinstance(items, list) or row.get("returned") != len(items) or
                        len(items) != min(size, max(0, expected - off))):
                    raise ExtractionError("unstable or incomplete CAD page")
                for item in items:
                    if not isinstance(item, dict) or not item.get("handle"):
                        raise ExtractionError("CAD row lacks stable handle")
                    fout.write(json.dumps(item, ensure_ascii=False, allow_nan=False) + "\n")
                    offset += 1
            if on_batch:
                on_batch(offset, expected)
            if not tuned:
                tuned = True
                # Larger batches reduce repeated DWG imports; the worker still bounds each reply.
                if expected >= 100_000:
                    window = max(window, 64)
                elif expected >= 20_000:
                    window = max(window, 32)
    except (ExtractionError, ValueError, OSError) as e:
        raise ListExtractionError(describe(e), expected, offset) from e
    result = {"expected": expected, "observed": offset, "notes": warnings,
              "row_limit": max_items, "status": "complete" if expected == offset else "partial"}
    if expected != offset and max_items is not None and offset == max_items:
        result["reason"] = "explicit_row_limit"
    return result



class CadSessionError(ExtractionError):
    pass


class CadHeadless:
    """One read-only, private CADCraft stdio session per staged drawing."""
    def __init__(self, cli, config, staging):
        env = dict(os.environ, LC_ALL="C", CADCRAFT_CONFIG_DIR=str(config))
        self.proc = subprocess.Popen(
            [str(cli), "mcp", "--automation-read-root", str(staging)],
            cwd=staging, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
            stderr=subprocess.PIPE, creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
        self.seq = 0
        self.out = queue.Queue(maxsize=2)
        self.stop = threading.Event()
        self.stderr = bytearray()
        self.threads = [threading.Thread(target=self.read_out, daemon=True),
                        threading.Thread(target=self.read_err, daemon=True)]
        for th in self.threads:
            th.start()

    def submit(self, item):
        while not self.stop.is_set():
            try:
                self.out.put(item, timeout=.05)
                return
            except queue.Full:
                pass

    def read_out(self):
        try:
            while not self.stop.is_set():
                line = self.proc.stdout.readline(LIMIT + 1)
                if not line:
                    self.submit(None)
                    return
                if len(line) > LIMIT:
                    while not line.endswith(b"\n"):
                        line = self.proc.stdout.readline(256 * 1024)
                        if not line or self.stop.is_set():
                            self.submit(None)
                            return
                    self.submit(OutputLimitError("headless CAD reply exceeds output limit"))
                elif not line.endswith(b"\n"):
                    self.submit(None)
                    return
                else:
                    self.submit(line)
        except (OSError, ValueError):
            self.submit(None)

    def read_err(self):
        try:
            while True:
                data = self.proc.stderr.read1(8192)
                if not data:
                    return
                n = max(0, 16384 - len(self.stderr))
                self.stderr.extend(data[:n])
        except (OSError, ValueError):
            return

    def send(self, message):
        try:
            self.proc.stdin.write((json.dumps(message, ensure_ascii=True) + "\n").encode("ascii"))
            self.proc.stdin.flush()
        except (OSError, ValueError) as exc:
            raise CadSessionError("CAD session disconnected") from exc

    def rpc(self, method, params, timeout=90):
        self.seq += 1
        self.send({"jsonrpc": "2.0", "id": self.seq, "method": method, "params": params})
        deadline = time.monotonic() + timeout
        try:
            while True:
                left = deadline - time.monotonic()
                if left <= 0:
                    raise queue.Empty
                raw = self.out.get(timeout=left)
                if raw is None:
                    raise CadSessionError("CAD session closed its output")
                if isinstance(raw, OutputLimitError):
                    raise raw
                data = json.loads(raw.decode("utf-8"))
                if isinstance(data, dict) and "method" in data and "id" not in data:
                    continue
                if not isinstance(data, dict) or type(data.get("id")) is not int or data["id"] != self.seq:
                    raise CadSessionError("CAD session response id mismatch")
                if "error" in data or not isinstance(data.get("result"), dict):
                    raise CadSessionError("CAD session RPC did not return a result")
                return data["result"]
        except queue.Empty as exc:
            raise CadSessionError("CAD session command timed out") from exc
        except (UnicodeError, ValueError) as exc:
            raise CadSessionError("CAD session response was not valid JSON") from exc

    def call(self, tool, arguments):
        obj = self.rpc("tools/call", {"name": tool, "arguments": arguments})
        if obj.get("isError"):
            raise CadSessionError("CAD session rejected " + tool)
        if "structuredContent" in obj:
            return obj["structuredContent"]
        chunks = obj.get("content")
        if (not isinstance(chunks, list) or len(chunks) != 1 or
                not isinstance(chunks[0], dict) or chunks[0].get("type") != "text"):
            raise CadSessionError("CAD session response content is unsupported")
        try:
            return json.loads(chunks[0]["text"])
        except (KeyError, ValueError, TypeError) as exc:
            raise CadSessionError("CAD session result was not valid JSON") from exc

    def start(self, drawing):
        self.rpc("initialize", {"protocolVersion": "2024-11-05", "capabilities": {},
                                "clientInfo": {"name": "artcraft-local-extract", "version": "1"}}, timeout=10)
        self.send({"jsonrpc": "2.0", "method": "notifications/initialized"})
        return self.call("open", {"path": str(drawing)})

    def execute(self, name, data):
        return self.call("execute", {"command": name, "params": data})

    def close(self):
        self.stop.set()
        if self.proc.poll() is None:
            try:
                self.proc.kill()
            except ProcessLookupError:
                pass
        self.proc.wait(timeout=5)
        for th in self.threads:
            th.join(.5)
        for pipe in (self.proc.stdin, self.proc.stdout, self.proc.stderr):
            pipe.close()


def extract_headless(session, kind, fout, max_items=None, on_batch=None):
    # Keep one request in flight, with adaptive size for unusually dense entities.
    page_size, offset, expected = 1024, 0, None
    try:
        while expected is None or (offset < expected and (max_items is None or offset < max_items)):
            size = min(page_size, max_items - offset) if max_items is not None else page_size
            try:
                row = session.execute(kind, {"limit": size, "offset": offset})
            except OutputLimitError:
                if size <= 1:
                    raise
                page_size = max(1, size // 2)
                continue
            if not isinstance(row, dict):
                raise CadSessionError("invalid CAD page")
            reported = row.get("count")
            if expected is None:
                if type(reported) is not int or reported < 0:
                    raise CadSessionError("invalid CAD count")
                expected = reported
            items = row.get(kind)
            if (type(reported) is not int or expected != reported or row.get("offset") != offset or
                    not isinstance(items, list) or row.get("returned") != len(items) or
                    len(items) != min(size, max(0, expected - offset))):
                raise CadSessionError("unstable or incomplete CAD page")
            for item in items:
                if not isinstance(item, dict) or not item.get("handle"):
                    raise CadSessionError("CAD row lacks stable handle")
                fout.write(json.dumps(item, ensure_ascii=False, allow_nan=False) + "\n")
                offset += 1
            if on_batch:
                on_batch(offset, expected)
    except (ExtractionError, ValueError, OSError) as exc:
        raise ListExtractionError(describe(exc), expected, offset) from exc
    result = {"expected": expected, "observed": offset, "notes": [],
              "row_limit": max_items, "status": "complete" if expected == offset else "partial"}
    if expected != offset and max_items is not None and offset == max_items:
        result["reason"] = "explicit_row_limit"
    return result


def model_length_rows(path, output, sha):
    """Lengths only for explicit straight model geometry, raw CAD units."""
    measured = 0
    omitted = {}
    def skip(reason):
        omitted[reason] = omitted.get(reason, 0) + 1
    def vec(p, dims):
        return tuple(float(p[k]) for k in dims)
    with tempfile.TemporaryDirectory(prefix="artcraft-length-") as scratch, \
            closing(sqlite3.connect(str(Path(scratch) / "handles.sqlite3"))) as seen, \
            path.open(encoding="utf-8") as f, output.open("x", encoding="utf-8", newline="\n") as dst:
        seen.execute("PRAGMA cache_size=-4096")
        seen.execute("CREATE TABLE handle(id TEXT PRIMARY KEY) WITHOUT ROWID")
        for line in f:
            row = json.loads(line)
            g = row.get("geometry")
            handle = row.get("handle")
            if not isinstance(handle, str) or not re.fullmatch(r"[0-9a-fA-F]{1,32}", handle):
                skip("invalid_handle"); continue
            handle = handle.upper()
            if seen.execute("INSERT OR IGNORE INTO handle VALUES (?)", (handle,)).rowcount == 0:
                skip("duplicate_handle"); continue
            if not isinstance(g, dict):
                skip("missing_geometry"); continue
            typ = g.get("type")
            try:
                if typ == "line":
                    points, closed = [vec(g["a"], "xyz"), vec(g["b"], "xyz")], False
                elif typ == "lwPolyline":
                    vv = g["vertices"]
                    if not isinstance(vv, list) or not 2 <= len(vv) <= 10000:
                        skip("invalid_vertices"); continue
                    if any(float(x["bulge"]) != 0 for x in vv):
                        skip("curved_polyline"); continue
                    if not isinstance(g["closed"], bool):
                        skip("unknown_closure"); continue
                    points, closed = [vec(x["p"], "xy") for x in vv], g["closed"]
                else:
                    skip("unsupported_geometry"); continue
                if not all(math.isfinite(v) for pt in points for v in pt):
                    skip("nonfinite_coordinates"); continue
                length = math.fsum(math.dist(a, b) for a, b in zip(points, points[1:]))
                if closed:
                    length += math.dist(points[-1], points[0])
                if not math.isfinite(length):
                    skip("nonfinite_length"); continue
                entry = {"sha256": sha, "layout": "Model", "handle": handle, "layer": row.get("layer"),
                         "geometry": typ, "length": length, "unit": "drawing_coordinate_unit",
                         "closed": closed, "segment_count": len(points) - 1 + int(closed)}
                dst.write(json.dumps(entry, ensure_ascii=False, separators=(",", ":"), allow_nan=False) + "\n")
                measured += 1
            except (AttributeError, KeyError, IndexError, TypeError, ValueError, OverflowError):
                skip("malformed_geometry")
    return {"file": output.name, "sha256": digest(output), "measured": measured, "omitted": omitted,
            "unit": "drawing_coordinate_unit", "status": "supported_objects_only",
            "note": "Not meters or takeoff quantities; only straight Model geometry; does not add vertical allowances or material waste."}


def cad_extract(path, out, args, row):
    cli = tool("cadcraft-cli", explicit=args.cad_cli)
    if not cli: raise ExtractionError("CADCraft CLI not found")
    version, _ = run([cli, "--version"], timeout=10)
    if version.strip() != "cadcraft-cli 0.21.0 (" + CAD_COMMIT + ")":
        raise ExtractionError("CADCraft CLI build does not match pinned 0.21.0")
    issues, layouts, xref_inventory = [], [], []
    # Standalone disposable copy, never issue commands to the operator window.
    # Relative references are not copied from discovered arbitrary paths.
    with tempfile.TemporaryDirectory(prefix="artcraft-cad-") as scratch, ExitStack() as closers:
        stage = Path(scratch)
        config = stage / "config"; config.mkdir()
        drawing = stage / ("source" + path.suffix.lower())
        shutil.copyfile(path, drawing)
        verified(row, drawing)
        raw, notes = run([cli, "info", "--compact", drawing], timeout=90, cwd=stage)
        info = json.loads(raw)
        if not isinstance(info.get("layouts"), list) or not all(isinstance(x, str) and x for x in info["layouts"]):
            raise ExtractionError("CAD import has no trustworthy layout inventory")
        planned = ["Model"] + info["layouts"]
        xref_verified = False
        if len({x.casefold() for x in planned}) != len(planned):
            raise ExtractionError("ambiguous CAD layout names")
        if info.get("skipped", {}).get("count") != 0 or info.get("readNotes") != [] or notes:
            issues.append("cad_import_omissions_or_warnings")
        info.pop("path", None)
        metadata = {"reported_space": info.get("space"), "model_entity_total": None,
                    "document_entity_total": info.get("entityCount"),
                    "model_units": "not_exposed_by_verified_cli_contract", "layer_inventory_status": "unverified"}
        # CADCraft inspect.entityCount is document-level, while counts is active-space inventory.
        counts = info.get("counts")
        if info.get("space") == "Model" and isinstance(counts, dict) and all(type(n) is int and n >= 0 for n in counts.values()):
            metadata["model_entity_total"] = sum(counts.values())
        else:
            issues.append("cad_model_entity_inventory_unverified")
        layer_rows = info.get("layers")
        if isinstance(layer_rows, list) and all(isinstance(x, dict) and isinstance(x.get("name"), str)
                                                and x["name"] for x in layer_rows):
            names = {x["name"].casefold() for x in layer_rows}
            if len(names) == len(layer_rows):
                metadata.update(layer_inventory_status="cli_list", layer_count=len(layer_rows),
                                layers_off=sum(x.get("on") is False for x in layer_rows),
                                layers_frozen=sum(x.get("frozen") is True for x in layer_rows))
        if metadata["layer_inventory_status"] != "cli_list":
            issues.append("cad_layer_inventory_unverified")
        emit(out / "cad-info.json", {"sha256": row["sha256"], "version": version.strip(), "info": info, "stderr": notes,
                                     "coverage_metadata": metadata})
        session = None
        backend = "legacy_cli"
        peak = max((n for n in (metadata["model_entity_total"], metadata["document_entity_total"])
                    if type(n) is int), default=0)
        if peak >= 20_000 and not getattr(args, "legacy_cad", False):
            candidate = CadHeadless(cli, config, stage)
            closers.callback(candidate.close)
            opened = candidate.start(drawing)
            if not isinstance(opened, dict) or type(opened.get("entities")) is not int:
                raise CadSessionError("headless CAD session could not confirm the opened drawing")
            if opened.get("warnings"):
                if "cad_import_omissions_or_warnings" not in issues:
                    issues.append("cad_import_omissions_or_warnings")
            session, backend = candidate, "private_headless"
        try:
            if session:
                xrefs = session.execute("xref", {})["xrefs"]
                notes = ""
            else:
                raw, notes = cad_commands(cli, config, stage, drawing, [("xref", {})])
                xrefs = next(r["xrefs"] for r in json_lines(raw) if isinstance(r, dict) and "xrefs" in r)
            if not isinstance(xrefs, list): raise ExtractionError("invalid CAD XREF inventory")
            for x in xrefs:
                if not isinstance(x, dict): raise ExtractionError("invalid CAD XREF row")
                xref_inventory.append({**x, "coverage": "not_traversed_from_host", "resolved_and_hashed": False})
            if xref_inventory: issues.append("xref_dependencies_not_traversed")
            xref_verified = True
            emit(out / "xrefs.json", {"inventory": xref_inventory, "note": notes[:1200],
                 "policy": "reference inventory only; not dependency traversal"})
        except (ExtractionError, StopIteration, OSError, ValueError, KeyError, TypeError) as e:
            issues.append("xref_inventory_unavailable")
            emit(out / "xrefs.json", {"coverage": "unknown", "error": describe(e)})
        for i, layout in enumerate(planned, 1):
            args.progress("cad_layout", i, len(planned))
            at = out / f"space-{i:03d}"
            at.mkdir()
            result = {"name": layout, "space": "model" if i == 1 else "paper", "folder": at.name, "issues": []}
            ls = result["issues"]
            try:
                if session:
                    session.execute("layout.set", {"name": layout})
                    inventory = assert_space([session.execute("layout.list", {})], layout)
                else:
                    raw, _ = cad_commands(cli, config, stage, drawing, [("layout.set", {"name": layout}), ("layout.list", {})])
                    inventory = assert_space(json_lines(raw), layout)
                if sorted(str(l.get("name")) for l in inventory) != sorted(planned[1:]):
                    raise ExtractionError("CLI layout inventory differs from import summary")
                current = next((r for r in inventory if r.get("current")), None)
                if current: result["paper_layout"] = current
            except (ExtractionError, ValueError, OSError) as e:
                ls.append("layout_unverified")
                result["layout_error"] = describe(e)
            if not ls:
                for kind in ("entities", "texts"):
                    item_path = at / (kind + ".jsonl")
                    try:
                        args.progress("cad_" + kind, i, 0, 0)
                        with item_path.open("x", encoding="utf-8", newline="\n") as f:
                            progress = lambda done, total: args.progress("cad_" + kind, i, done, total)
                            if session:
                                c = extract_headless(session, kind, f, args.max_cad_rows, progress)
                            else:
                                c = extract_list(cli, config, stage, drawing, layout, kind, f, args.max_cad_rows, progress)
                        c["file"] = item_path.name
                        c["sha256"] = digest(item_path)
                        result[kind] = c
                        if c["expected"] != c["observed"]: ls.append(kind + "_partial")
                        if c["notes"]: ls.append(kind + "_cli_warnings")
                        if i == 1 and kind == "entities" and metadata["model_entity_total"] is not None:
                            if c["expected"] != metadata["model_entity_total"]:
                                ls.append("model_entity_count_mismatch")
                    except (ExtractionError, ValueError, OSError) as e:
                        result[kind] = {"error": describe(e), "partial_file": kind + ".jsonl",
                                        "status": "partial", "row_limit": args.max_cad_rows}
                        if isinstance(e, ListExtractionError):
                            result[kind].update(expected=e.expected, observed=e.observed)
                        if item_path.is_file():
                            result[kind]["partial_sha256"] = digest(item_path)
                        ls.append(kind + "_partial")
                if i == 1 and not ls:
                    if xref_verified and not xref_inventory and not issues:
                        try:
                            args.progress("cad_lengths")
                            result["length_checks"] = model_length_rows(at / "entities.jsonl", at / "length-checks.jsonl", row["sha256"])
                        except (ValueError, OSError, TypeError, sqlite3.Error) as e:
                            ls.append("length_checks_unavailable")
                            result["length_checks"] = {"status": "unavailable", "error": describe(e)}
                    else:
                        result["length_checks"] = {"status": "withheld", "note": "CAD import or dependency coverage incomplete"}
                args.progress("cad_preview", i, len(planned))
                # Force paper-aware preview; generic conversion fits model only.
                try:
                    if not xref_verified or xref_inventory:
                        raise ExtractionError("layout image withheld: external references are not frozen")
                    if session:
                        try:
                            obj = session.execute("preview", {"layout": layout, "width": 1600})
                            if not isinstance(obj, dict) or "data" not in obj:
                                raise CadSessionError("headless CAD preview payload missing")
                        except (CadSessionError, OutputLimitError):
                            # Rendering is optional; only retry the preview, not the extraction.
                            raw, _ = cad_commands(cli, config, stage, drawing,
                                [("layout.set", {"name": layout}), ("preview", {"layout": layout, "width": 1600})])
                            obj = next(x for x in json_lines(raw) if isinstance(x, dict) and "data" in x)
                    else:
                        raw, _ = cad_commands(cli, config, stage, drawing,
                            [("layout.set", {"name": layout}), ("preview", {"layout": layout, "width": 1600})])
                        obj = next(x for x in json_lines(raw) if isinstance(x, dict) and "data" in x)
                    if obj.get("layout") != layout: raise ExtractionError("preview reported different layout")
                    png = base64.b64decode(obj["data"], validate=True)
                    if not png or len(png) > LIMIT: raise ExtractionError("invalid CAD preview size")
                    image = at / "preview.png"; image.write_bytes(png)
                    result["preview"] = {"file": "preview.png", "png_sha256": digest(image), "pixels": png_size(image), "layout": layout}
                except (ExtractionError, StopIteration, ValueError, TypeError, OSError) as e:
                    result["preview_error"] = describe(e)
                    ls.append("layout_preview_unavailable")
            layouts.append(result)
            emit(out / "layouts.json", {"expected": planned, "processed": layouts,
                 "note": "Paper viewport occurrences are not extra model entities."})
    if any(x["issues"] for x in layouts): issues.append("one_or_more_layouts_partial")
    return {"cad_backend": backend, "spaces_expected": len(planned), "spaces_processed": len(layouts), "layout_index": "layouts.json",
            "xref_index": "xrefs.json", "xref_dependencies": len(xref_inventory), "issues": issues,
            "completeness": "CADCraft-supported records only; counts do not prove installation"}

def map_path(path, mappings):
    for mapping in mappings:
        a, eq, b = mapping.partition("=")
        if not eq or not a or not b: raise ExtractionError("invalid --map-root FROM=TO")
        source = path.replace("\\", "/")
        prefix = a.replace("\\", "/").rstrip("/")
        if source.casefold().startswith(prefix.casefold() + "/"):
            tail = source[len(prefix)+1:].split("/")
            if any(x in ("", ".", "..") for x in tail): raise ExtractionError("unsafe mapped path")
            return Path(b).joinpath(*tail).absolute()
    return Path(path).expanduser().absolute()

def extract_workbook(path, out, args, row):
    spec = importlib.util.spec_from_file_location("artcraft_xlsx", Path(__file__).with_name("artcraft_xlsx.py"))
    if spec is None or spec.loader is None:
        raise ExtractionError("XLSX index module unavailable")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module.index_workbook(path, out, args, row, lambda: verified(row, path))

def read_hancom_report(path, manifest_path, manifest_bytes, case):
    if path is None:
        return {}
    run_dir = manifest_path.parent.absolute()
    if path.absolute() != run_dir / "hwp-conversion.json":
        raise ExtractionError("invalid Hancom conversion report location")
    reject_reparse(path, run_dir)
    data = path.read_bytes()
    if len(data) > 1024**2:
        raise ExtractionError("Hancom conversion report too large")
    report = json.loads(data.decode("utf-8-sig"))
    if (report.get("schema") != "artcraft.hancom-conversion.v1" or report.get("case") != case or
            report.get("manifest_sha256") != hashlib.sha256(manifest_bytes).hexdigest()):
        raise ExtractionError("Hancom conversion report does not bind this source list")
    rows = report.get("sources")
    if not isinstance(rows, list) or len(rows) > 300:
        raise ExtractionError("invalid Hancom conversion report")
    results = {}
    for row in rows:
        if (not isinstance(row, dict) or not re.fullmatch(r"[a-f0-9]{24}", str(row.get("id"))) or
                not re.fullmatch(r"[a-f0-9]{64}", str(row.get("source_sha"))) or row["id"] in results):
            raise ExtractionError("invalid Hancom conversion source")
        results[row["id"]] = row
    return results


def reject_reparse(path, root):
    current = path.absolute()
    while True:
        st = current.lstat()
        if current.is_symlink() or getattr(st, "st_file_attributes", 0) & 0x400:
            raise ExtractionError("linked Hancom artifact is not permitted")
        if current == root:
            return
        if current.parent == current:
            raise ExtractionError("Hancom artifact escaped the run directory")
        current = current.parent


def extract_hancom(path, row, sub, args, conversions):
    conversion = conversions.get(path.stem)
    if not conversion or conversion.get("source_sha") != row["sha256"]:
        return {"issues": ["hancom_pdf_unavailable"], "hancom_state": "unavailable"}
    status = conversion.get("status")
    if status != "converted":
        status = status if status in {"unavailable","input_rejected","blocked_or_failed","timeout","pdf_size_limit"} else "blocked_or_failed"
        reason = conversion.get("reason")
        if not isinstance(reason, str) or reason not in {
            "registration_not_usable", "not_installed_or_registration_missing", "security_preflight",
            "local_path_or_worker", "worker_not_started", "preflight", "activate", "new_document",
            "open_document", "save_pdf", "closing_document", "adapter_missing", "worker_validation_failed",
        }:
            reason = ""
        return {"issues": ["hancom_pdf_" + status], "hancom_state": status, "hancom_reason": reason}
    sha = conversion.get("pdf_sha")
    size = conversion.get("pdf_bytes")
    if not re.fullmatch(r"[a-f0-9]{64}", str(sha)) or type(size) is not int or not 12 <= size <= PDF_FILE_LIMIT:
        raise ExtractionError("invalid Hancom PDF digest or size")
    root = args.manifest.parent.absolute()
    pdf = root / "한글 PDF" / (path.stem + ".pdf")
    reject_reparse(pdf, root)
    verified_pdf = {"bytes": size, "sha256": sha}
    try:
        verified(verified_pdf, pdf)
        with pdf.open("rb") as source:
            if source.read(5) != b"%PDF-":
                raise ExtractionError("invalid Hancom PDF signature")
    except (ExtractionError, OSError, ValueError, TypeError, KeyError):
        return {"issues":["hancom_pdf_artifact_invalid"], "hancom_state":"artifact_invalid"}
    version = conversion.get("version")
    if not isinstance(version,str) or not re.fullmatch(r"[a-zA-Z0-9.,_()+ -]{0,64}",version):
        version = ""
    try:
        details = pdf_extract(pdf, sub, args, role=row.get("role", ""))
    except (ExtractionError, OSError, ValueError, TypeError, KeyError) as e:
        return {"issues": ["hancom_pdf_extraction_failed"], "hancom_state": "extraction_failed",
                "hancom_pdf_sha": sha, "hancom_version":version, "error":describe(e)}
    verified(verified_pdf, pdf)
    details.update(hancom_state="converted", hancom_pdf_sha=sha, hancom_version=version)
    return details


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--manifest", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--cad-cli")
    parser.add_argument("--project-db", type=Path)
    parser.add_argument("--hancom-report", type=Path)
    parser.add_argument("--pdf-engine",choices=["auto","pdfium"],default="pdfium")
    parser.add_argument("--map-root", action="append", default=[])
    parser.add_argument("--dpi", type=int, default=145)
    parser.add_argument("--legacy-cad", action="store_true", help=argparse.SUPPRESS)
    parser.add_argument("--max-cad-rows", type=int, default=None,
                        help="optional QA cap per layout and per record type; otherwise read all reported rows")
    args = parser.parse_args(argv)
    if not (72 <= args.dpi <= 350 and
            (args.max_cad_rows is None or args.max_cad_rows > 0)):
        parser.error("extraction limits or OCR language are invalid")
    try:
        if args.manifest.stat().st_size > 4 * 1024**2: raise ExtractionError("manifest larger than 4 MiB")
        manifest_bytes = args.manifest.read_bytes()
        if len(manifest_bytes) > 4 * 1024**2: raise ExtractionError("manifest larger than 4 MiB")
        manifest = json.loads(manifest_bytes.decode("utf-8-sig"))
        if manifest.get("schema") != "artcraft.review-prep.v1": raise ExtractionError("unsupported manifest schema")
        inputs = manifest.get("sources")
        if not isinstance(inputs, list) or not 1 <= len(inputs) <= 300: raise ExtractionError("invalid source list")
        for row in inputs:
            if (not isinstance(row, dict) or type(row.get("path")) is not str or type(row.get("name")) is not str or
                    type(row.get("bytes")) is not int or row["bytes"] < 0 or
                    not re.fullmatch(r"[a-f0-9]{64}", str(row.get("sha256")))):
                raise ExtractionError("invalid source path, byte count or SHA-256")
            row["_path"] = map_path(row["path"], args.map_root)
        conversions = read_hancom_report(args.hancom_report, args.manifest, manifest_bytes, manifest.get("project"))
        args.output.mkdir(mode=0o700, parents=False, exist_ok=False)
    except (AttributeError, ExtractionError, OSError, ValueError) as e:
        print(f"ARTCRAFT_EXTRACT_FAILED {describe(e)}", file=sys.stderr)
        return 2
    args.progress = lambda stage, *counts: record_progress(args.output, stage, *counts)
    args.progress("started", len(inputs))
    report = {"schema": "artcraft.review-extract.v1", "status": "running", "manifest_sha256": hashlib.sha256(manifest_bytes).hexdigest(),
              "source_count": len(inputs), "sources": [], "analysis_complete": False}
    emit(args.output / "coverage.json", report)
    for i, row in enumerate(inputs, 1):
        args.progress("source", i, len(inputs))
        path = row["_path"]
        sub = args.output / f"source-{i:03d}"
        sub.mkdir()
        receipt = {"id": f"S{i}", "name": row["name"], "sha256": row["sha256"], "folder": sub.name,
                   "kind": row.get("kind"), "status": "partial", "issues": []}
        role = row.get("role")
        if isinstance(role, str) and role in {
            "시방서", "내역·수량", "도면 PDF", "표·시트", "검토·공문", "사진·이미지", "참고자료", "CAD 도면"
        } and (role != "도면 PDF" or path.suffix.lower() == ".pdf"):
            receipt["role"] = role
        try:
            verified(row, path)
            try:
                if path.suffix.lower() == ".pdf": details = pdf_extract(path, sub, args, role=row.get("role", ""))
                elif path.suffix.lower() in (".hwp", ".hwpx"): details = extract_hancom(path, row, sub, args, conversions)
                elif path.suffix.lower() in (".dwg", ".dxf"): details = cad_extract(path, sub, args, row)
                elif path.suffix.lower() == ".xlsx": details = extract_workbook(path, sub, args, row)
                else: details = {"issues": ["format_not_extracted_by_this_tool"]}
                receipt.update(details)
            except (ExtractionError, OSError, ValueError, TypeError, KeyError) as e:
                receipt["issues"].append("extraction_failed")
                receipt["error"] = describe(e)
            args.progress("verify_source", i, len(inputs))
            verified(row, path)
            if path.suffix.lower() == ".pdf" and receipt.get("page_index") == "pages.json":
                receipt["page_index_sha256"] = digest(sub / "pages.json")
            receipt["source_reverified"] = True
            if not receipt["issues"]: receipt["status"] = "artifacts_ready"
        except (ExtractionError, OSError, ValueError, TypeError, KeyError) as e:
            receipt["issues"].append("source_integrity_failed")
            receipt["error"] = describe(e)
        report["sources"].append(receipt)
        emit(args.output / "coverage.json", report)
    report["status"] = "partial" if any(x["status"] != "artifacts_ready" for x in report["sources"]) else "artifacts_ready"
    emit(args.output / "coverage.json", report)
    args.progress(report["status"], len(inputs))
    print(json.dumps({"status": report["status"], "coverage": str(args.output / "coverage.json")}, ensure_ascii=True))
    return 3 if report["status"] == "partial" else 0

if __name__ == "__main__":
    sys.exit(main())
