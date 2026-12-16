"""ArtCraft 1.1 optional offline semantic worker. Stdin/out JSON lines; no network."""
from __future__ import annotations
import argparse
import contextlib
import hashlib
import json
import os
from pathlib import Path
import re
import sqlite3
import sys
import threading
import time

sys.path.insert(0, str(Path(__file__).parent))
from vector_poc import Source, Chunk, Index

PROFILE = "artcraft-semantic-11-native-v1"
MODEL = "ca456c06b3a9505ddfd9131408916dd79290368331e7d76bb621f1cba6bc8665"
TOKENIZER = "0b44a9d7b51c3c62626640cda0e2c2f70fdacdc25bbbd68038369d14ebdf4c39"
ID = re.compile(r"(?:[a-f0-9]{24}|G[a-f0-9]{32})\Z")
HEX = re.compile(r"[a-f0-9]{64}\Z")
KEY = re.compile(r"AT[a-f0-9]{64}\Z")

def digest(data):
    return hashlib.sha256(data.encode("utf-8")).hexdigest()

def safe(path, root, *, missing=False):
    path, root = Path(path).absolute(), Path(root).absolute()
    if not path.is_relative_to(root):
        raise ValueError("outside project")
    for part in [path, *path.parents]:
        if part.is_symlink() or part.is_junction():
            raise ValueError("linked path")
    if not missing and not path.is_file():
        raise ValueError("file unavailable")
    if missing and path.exists() and not path.is_file():
        raise ValueError("not a regular file")
    return path

def open_read(path):
    db = sqlite3.connect(path.as_uri() + "?mode=ro", uri=True, timeout=2)
    db.execute("PRAGMA query_only=ON")
    db.execute("PRAGMA trusted_schema=OFF")
    return db

def contents(project, spec):
    if not re.fullmatch(r"[a-f0-9]{32}", project):
        raise ValueError("invalid project")
    rows = spec["scope"]
    if not isinstance(rows, list):
        raise ValueError("invalid scope")
    ret = {}
    for v in rows:
        i,s,n=v["i"],v["s"],v["n"]
        if not ID.fullmatch(i) or not HEX.fullmatch(s) or not isinstance(n,str) or len(n)>300:
            raise ValueError("invalid source")
        ret[Source(project,i,s)]=n
    return ret

def allowed_rows(db):
    return {r[0] for r in db.execute("SELECT name FROM sqlite_schema WHERE type='table'")}

def native_pdf(db, source, page=0):
    return db.execute("""SELECT p.page,p.lines FROM ac_tree_pdf p JOIN ac_pdf_page_risk f
      ON f.doc_id=p.doc_id AND f.sha=p.sha AND f.page=p.page
      WHERE p.doc_id=? AND p.sha=? AND p.origin='쪽별 추출 본문'
      AND f.policy='pdfium-page-flag-v1' AND f.state='measured' AND f.queueable=0
      AND f.threshold>0 AND f.score<f.threshold AND (?=0 OR p.page=?)
      ORDER BY p.page""", (source.registration,source.sha256,page,page))

def cad_rows(db, source, stable=""):
    return db.execute("""SELECT stable_key,content FROM ac_tree_entry
        WHERE json_extract(content,'$.DrawingId')=? AND json_extract(content,'$.DrawingSha')=?
          AND (?='' OR stable_key=?) AND json_extract(content,'$.Kind') IN ('Text','Attribute')
        ORDER BY stable_key""", (source.registration,source.sha256,stable,stable))

def split_pdf(lines, only=None):
    # Keep physical-page boundaries; bounded windows also retain useful short lines and headings.
    words=" ".join(v for v in json.loads(lines) if isinstance(v,str)).split()
    stride=42
    starts=range(0,len(words),stride) if only is None else (only,)
    for j in starts:
        b=" ".join(words[j:j+55])
        if len(b)>=16:
            yield j,b

def cad_text(data):
    x=json.loads(data)
    v=str(x.get("SourceText") or "")
    if (not x.get("IsLegend") and not (
        len(v)>=20 and len(v.split())>=3 and re.search("[가-힣A-Za-z]",v)
    )):
        return None
    return v.strip()[:1400], str(x.get("Layout") or "")[:170]

def enumerate_chunks(db, scope):
    tables=allowed_rows(db)
    for source,name in scope.items():
        if source.registration.startswith("G"):
            if "ac_tree_entry" not in tables:continue
            for key,raw in cad_rows(db,source):
                if not KEY.fullmatch(key):continue
                result=cad_text(raw)
                if result:
                    text,loc=result
                    yield Chunk(source,key,digest(text)), name+"\n"+loc+"\n"+text
        elif {"ac_tree_pdf","ac_pdf_page_risk"} <= tables:
            for page,lines in native_pdf(db,source):
                for i,text in split_pdf(lines):
                    yield Chunk(source,f"P:{page}:{i}",digest(text)),name+"\n"+text

def recover(db, c):
    s=c.source
    if s.registration.startswith("G") and KEY.fullmatch(c.locator):
        r=next(iter(cad_rows(db,s,c.locator)),None)
        x=cad_text(r[1]) if r else None
        if x and digest(x[0])==c.text_sha256:return {"kind":"cad","location":x[1],"excerpt":x[0][:180],"stable":c.locator}
    elif m:=re.fullmatch(r"P:([1-9][0-9]*):([0-9]+)",c.locator):
        page,start=map(int,m.groups())
        r=next(iter(native_pdf(db,s,page)),None)
        x=next(iter(split_pdf(r[1],start)),None) if r else None
        if x and digest(x[1])==c.text_sha256:return {"kind":"pdf","physical_page":page,"location":f"PDF {page}쪽","excerpt":x[1][:180]}

def load_encoder(model, threads):
    for file,want in (("model.onnx",MODEL),("tokenizer.json",TOKENIZER)):
        with (model/file).open("rb") as f:
            if hashlib.file_digest(f,"sha256").hexdigest()!=want:
                raise ValueError("unverified model files")
    from e5_local import LocalE5
    return LocalE5(model,threads)

def current_private(db, project):
    found=set()
    if "ac_records" not in allowed_rows(db):
        raise ValueError("catalogue unavailable")
    for key,body in db.execute("SELECT key,body FROM ac_records WHERE kind='private_material'"):
        value=json.loads(body)
        sha=value.get("Sha")
        kind=value.get("Kind")
        if (value.get("Project")!=project or kind not in ("documents","drawings")
                or not isinstance(sha,str) or not HEX.fullmatch(sha)
                or key!=f"private_material/{kind}/{sha}"):
            raise ValueError("private catalogue invalid")
        found.add(sha)
    return found

def build(original, side, project, scope, loader, abort=lambda:False):
    tmp=side.with_name(side.name+f".{os.getpid()}.tmp")
    old=None
    encoder=None
    new=reused=0
    try:
        if side.exists():
            try:
                old=open_read(side)
                if old.execute("SELECT project,signature,dimension FROM meta WHERE slot=1").fetchone()!=(project,PROFILE,384):
                    old.close()
                    old=None
            except sqlite3.Error:
                if old is not None:old.close()
                old=None
        # Release the main-project read handles before embedding. SQLite's rollback
        # journal can otherwise make a long-lived reader block API receipt writers.
        with contextlib.closing(open_read(original)) as main:
            active={c:n for c,n in scope.items() if c.sha256 not in current_private(main,project)}
            snapshot=list(enumerate_chunks(main,active))
        with contextlib.closing(sqlite3.connect(tmp)) as out:
            index=Index(out,project,PROFILE,384)
            def flush(batch):
                nonlocal encoder,new
                if batch:
                    if abort():raise InterruptedError()
                    if encoder is None:encoder=loader()
                    vectors=encoder.embed([s for _,s in batch])
                    new+=index.put(zip((c for c,_ in batch),vectors,strict=True),active)
                    batch.clear()
            pending=[]
            with out:
                for n,(c,text) in enumerate(snapshot):
                    if n%64==0 and abort():raise InterruptedError()
                    prev=old.execute("SELECT vector FROM chunks WHERE key=?",(c.key,)).fetchone() if old else None
                    if prev and len(prev[0])==1536:
                        out.execute("INSERT OR IGNORE INTO chunks VALUES(?,?,?,?,?,?)",
                            (c.key,c.source.registration,c.source.sha256,c.locator,c.text_sha256,prev[0]))
                        reused+=1
                    else:
                        # Include source title in embedding only; never store text in sidecar.
                        pending.append((c,text))
                        if len(pending)==8:flush(pending)
                flush(pending)
        if old:
            old.close()
            old=None
        if abort():raise InterruptedError()
        for tries in range(10):
            try:
                os.replace(tmp,side)
                break
            except PermissionError:
                if tries==9 or abort():raise
                time.sleep(.25)
        return {"status":"ready","new":new,"reused":reused}
    finally:
        if old:old.close()
        with contextlib.suppress(OSError):tmp.unlink(missing_ok=True)

def search(original,side,project,scope,encoder,term):
    if not side.exists():return [],encoder
    with contextlib.closing(open_read(side)) as db,contextlib.closing(open_read(original)) as main:
        if db.execute("SELECT project,signature,dimension FROM meta WHERE slot=1").fetchone()!=(project,PROFILE,384):
            return [],encoder
        scope={c:n for c,n in scope.items() if c.sha256 not in current_private(main,project)}
        if not scope:return [],encoder
        if not db.execute("SELECT 1 FROM chunks LIMIT 1").fetchone():return [],encoder
        if encoder is None:raise ValueError("query encoder required")
        import numpy as np
        v=encoder.embed([term],queries=True)[0]
        scored=[]
        for s in scope:
            for key,loc,sha,blob in db.execute("SELECT key,locator,text_sha,vector FROM chunks WHERE registration=? AND sha=?",
                                              (s.registration,s.sha256)):
                if len(blob)!=1536:continue
                score=float(np.frombuffer(blob,dtype="<f4")@v)
                if np.isfinite(score):scored.append((-score,key,Chunk(s,loc,sha)))
        output=[]
        distinct=set()
        for _,_,c in sorted(scored)[:24]:
            hit=recover(main,c)
            if not hit:continue
            k=(c.source.registration,hit.get("physical_page",c.locator))
            if k in distinct:continue
            distinct.add(k)
            output.append({**hit,"i":c.source.registration,"s":c.source.sha256})
            if len(output)==8:break
        return output,encoder

def signal_parent(parent):
    if not parent:return
    def watch():
        if os.name=="nt":
            import ctypes
            d=ctypes.WinDLL("kernel32",use_last_error=True)
            d.OpenProcess.restype=ctypes.c_void_p
            d.WaitForSingleObject.argtypes=(ctypes.c_void_p,ctypes.c_ulong)
            h=d.OpenProcess(0x00100000,False,parent)
            if not h:os._exit(2)
            d.WaitForSingleObject(h,0xFFFFFFFF)
            os._exit(2)
        while True:
            time.sleep(2)
            try:os.kill(parent,0)
            except ProcessLookupError:os._exit(2)
    threading.Thread(target=watch,daemon=True).start()

def emit(reply):
    sys.stdout.write(json.dumps(reply,separators=(",",":"),ensure_ascii=True)+"\n")
    sys.stdout.flush()

def cli():
    cfg=argparse.ArgumentParser()
    cfg.add_argument("mode",choices=("build","query"))
    cfg.add_argument("--root",type=Path,required=True)
    cfg.add_argument("--project",required=True)
    cfg.add_argument("--model",type=Path,required=True)
    cfg.add_argument("--parent",type=int,required=True)
    cfg.add_argument("--threads",type=int,choices=range(1,5),required=True)
    cfg.add_argument("--request",type=Path)
    args=cfg.parse_args()
    os.environ["TOKENIZERS_PARALLELISM"]="false"
    os.environ["HF_HUB_OFFLINE"]="1"
    os.environ["HF_HUB_DISABLE_TELEMETRY"]="1"
    os.environ["OMP_NUM_THREADS"]=str(args.threads)
    os.environ["OPENBLAS_NUM_THREADS"]=str(args.threads)
    signal_parent(args.parent)
    root=args.root
    original=safe(root/"프로젝트.sqlite3",root)
    side=safe(root/"artcraft-semantic-1.1.sqlite3",root,missing=True)
    if args.mode=="build":
        if args.request is None:raise ValueError("missing input")
        request=safe(args.request,root)
        spec=json.loads(request.read_text(encoding="utf-8"))
        request.unlink()
        emit(build(original,side,args.project,contents(args.project,spec),lambda:load_encoder(args.model,args.threads)))
        return
    enc=None
    for line in sys.stdin:
        try:
            if len(line)>500000:raise ValueError("large request")
            spec=json.loads(line)
            term=spec["term"]
            if not isinstance(term,str) or not 4<=len(term)<=120:raise ValueError("invalid term")
            if enc is None:enc=load_encoder(args.model,args.threads)
            result,enc=search(original,side,args.project,contents(args.project,spec),enc,term)
            emit({"status":"ok","hits":result})
        except (ValueError,RuntimeError,OSError,sqlite3.Error,ImportError,TypeError):
            emit({"status":"unavailable","hits":[]})

if __name__=="__main__":
    try:cli()
    except (ValueError,RuntimeError,OSError,sqlite3.Error,ImportError,TypeError):
        emit({"status":"unavailable"})
        raise SystemExit(2)
