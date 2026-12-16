"""Stream Excel OOXML stored rows and cells into a revision-keyed SQLite index."""
from functools import lru_cache
from pathlib import Path
import json
import os
import posixpath
import re
import sqlite3
import stat
import xml.etree.ElementTree as ET
import zipfile

SCHEMA = (
    "CREATE TABLE IF NOT EXISTS ac_xlsx_workbook (doc_id TEXT NOT NULL, sha TEXT NOT NULL, version INTEGER NOT NULL, sheets INTEGER NOT NULL, rows INTEGER NOT NULL, cells INTEGER NOT NULL, PRIMARY KEY(doc_id,sha)) WITHOUT ROWID",
    "CREATE TABLE IF NOT EXISTS ac_xlsx_sheet (doc_id TEXT NOT NULL, sha TEXT NOT NULL, ordinal INTEGER NOT NULL, name TEXT NOT NULL, visibility TEXT NOT NULL, readable INTEGER NOT NULL, rows INTEGER NOT NULL, last_row INTEGER NOT NULL, PRIMARY KEY(doc_id,sha,ordinal), UNIQUE(doc_id,sha,name)) WITHOUT ROWID",
    "CREATE TABLE IF NOT EXISTS ac_xlsx_row (doc_id TEXT NOT NULL, sha TEXT NOT NULL, sheet INTEGER NOT NULL, row_no INTEGER NOT NULL, hidden INTEGER NOT NULL, PRIMARY KEY(doc_id,sha,sheet,row_no)) WITHOUT ROWID",
    "CREATE TABLE IF NOT EXISTS ac_xlsx_cell (doc_id TEXT NOT NULL, sha TEXT NOT NULL, sheet INTEGER NOT NULL, row_no INTEGER NOT NULL, col_no INTEGER NOT NULL, address TEXT NOT NULL, value TEXT, formula TEXT, formula_info TEXT, kind TEXT NOT NULL, style TEXT, PRIMARY KEY(doc_id,sha,sheet,row_no,col_no)) WITHOUT ROWID",
    "CREATE TABLE IF NOT EXISTS ac_xlsx_merge (doc_id TEXT NOT NULL, sha TEXT NOT NULL, sheet INTEGER NOT NULL, first_row INTEGER NOT NULL, last_row INTEGER NOT NULL, address TEXT NOT NULL, PRIMARY KEY(doc_id,sha,sheet,first_row,address)) WITHOUT ROWID",
)

class WorkbookError(ValueError):
    pass

def attr(node, name, fallback=""):
    if name in node.attrib:
        return node.attrib[name]
    return next((v for k,v in node.attrib.items() if local(k)==name),fallback)

def local(tag):
    return tag.rsplit("}",1)[-1]

def valid_pos(val, maxval, label):
    if not re.fullmatch(r"[1-9][0-9]{0,6}", val) or int(val)>maxval:
        raise WorkbookError("invalid worksheet "+label)
    return int(val)

def address(s):
    match = re.fullmatch(r"([A-Z]{1,3})([1-9][0-9]{0,6})",s)
    if not match:
        raise WorkbookError("invalid worksheet cell address")
    col = 0
    for ch in match[1]:
        col = col*26 + ord(ch)-64
    if col>16384 or int(match[2])>1048576:
        raise WorkbookError("cell is outside XLSX format bounds")
    return int(match[2]), col

def letters(i):
    out = ""
    while i:
        i, rem = divmod(i-1,26)
        out = chr(65+rem)+out
    return out

class XmlGuard:
    def __init__(self, stream):
        self.stream, self.tail = stream, b""
    def read(self, n):
        chunk = self.stream.read(n)
        data = (self.tail + chunk).replace(b"\0",b"")
        if b"<!DOCTYPE" in data:
            raise WorkbookError("DTD not allowed in XLSX")
        self.tail = data[-12:]
        return chunk

def items(z, name, wanted):
    with z.open(name) as stream:
        stack = []
        owner = None
        for event, node in ET.iterparse(XmlGuard(stream), events=("start","end")):
            if event=="start":
                name_local=local(node.tag)
                parent=local(stack[-1].tag) if stack else ""
                if owner is None and (parent,name_local) in wanted:
                    owner=node
                stack.append(node)
                continue
            stack.pop()
            full=(owner is node)
            if full:
                yield node
                owner=None
            if owner is None and stack:
                stack[-1].remove(node)
                node.clear()

def string_content(el):
    texts=[]
    for child in el:
        if local(child.tag)=="t":
            texts.append(child.text or "")
        elif local(child.tag)=="r":
            texts.extend(t.text or "" for t in child if local(t.tag)=="t")
    return "".join(texts)

def workbook_plan(z):
    rels={}
    for rel in items(z,"xl/_rels/workbook.xml.rels",{("Relationships","Relationship")}):
        family=attr(rel,"Type").rsplit("/",1)[-1]
        if family not in ("worksheet","chartsheet","dialogsheet","macrosheet"):
            continue
        target=attr(rel,"Target")
        if attr(rel,"TargetMode").lower()=="external" or "\\" in target or "?" in target or "#" in target or ":" in target:
            raise WorkbookError("invalid worksheet relationship")
        path=posixpath.normpath(target.lstrip("/") if target.startswith("/") else "xl/"+target)
        if not path.startswith("xl/") or not path.endswith(".xml"):
            raise WorkbookError("worksheet points outside workbook")
        ident=attr(rel,"Id")
        if not ident or ident in rels:
            raise WorkbookError("duplicated worksheet relationship")
        rels[ident]=(family,path)
    plan=[]
    names=set()
    for node in items(z,"xl/workbook.xml",{("sheets","sheet")}):
        ident=attr(node,"id")
        name=attr(node,"name")
        vis=attr(node,"state","visible")
        if not name or len(name)>31 or name.casefold() in names or vis not in ("visible","hidden","veryHidden"):
            raise WorkbookError("invalid worksheet metadata")
        if ident not in rels:
            raise WorkbookError("worksheet relationship unavailable")
        names.add(name.casefold())
        family,entry=rels[ident]
        if entry not in z.NameToInfo:
            raise WorkbookError("worksheet XML unavailable")
        if family in ("dialogsheet","macrosheet"):
            raise WorkbookError("worksheet type is not supported")
        plan.append((name,vis,family,entry))
    if not plan:
        raise WorkbookError("no worksheet metadata")
    return plan

def regular_chain(path):
    for p in [path,*path.parents]:
        if p.exists():
            info=p.lstat()
            if stat.S_ISLNK(info.st_mode) or (getattr(info,"st_file_attributes",0)&0x400):
                raise WorkbookError("workbook database path is not a plain local path")

def validate_project_target(path, db, manifest):
    db=db.absolute()
    path=path.absolute()
    if str(db).startswith(("\\\\","//")) or db.name!="프로젝트.sqlite3" or path.parent!=db.parent/"originals" or not re.fullmatch(r"[a-f0-9]{24}",path.stem):
        raise WorkbookError("workbook is not a registered project original")
    if manifest.absolute().parent.parent != db.parent/"검토 준비":
        raise WorkbookError("manifest does not belong to workbook project")
    regular_chain(path)
    regular_chain(db)
    meta=db.parent/"프로젝트.json"
    regular_chain(meta)
    with meta.open("rb") as f:
        raw=f.read(262145)
    if len(raw)>262144:
        raise WorkbookError("invalid workbook project metadata")
    data=json.loads(raw.decode("utf-8-sig"))
    if data.get("Schema")!="artcraft-project-1" or not re.fullmatch(r"[a-f0-9]{32}",str(data.get("Id",""))):
        raise WorkbookError("invalid workbook project metadata")
    return db,path.stem

def index_workbook(path,out,args,source,verify):
    if args.project_db is not None:
        db,doc_id=validate_project_target(path,args.project_db,args.manifest)
    else:
        db,doc_id=out/"workbook.sqlite3",source["sha256"][:24]
    sha=source["sha256"]
    conn=sqlite3.connect(db,timeout=8)
    try:
        conn.execute("PRAGMA trusted_schema=OFF")
        conn.execute("PRAGMA temp_store=FILE")
        conn.execute("PRAGMA foreign_keys=ON")
        conn.execute("BEGIN IMMEDIATE")
        for stmt in SCHEMA: conn.execute(stmt)
        recorded=conn.execute("SELECT sheets,rows,cells FROM ac_xlsx_workbook WHERE doc_id=? AND sha=? AND version=1",(doc_id,sha)).fetchone()
        if recorded is not None:
            verify()
            conn.commit()
            return dict(xlsx_sheets=recorded[0],xlsx_rows=recorded[1],xlsx_cells=recorded[2],
                        xlsx_cached=True, xlsx_scope="project_sqlite" if args.project_db else "artifact_sqlite",issues=[])
        for table in ("ac_xlsx_merge","ac_xlsx_cell","ac_xlsx_row","ac_xlsx_sheet","ac_xlsx_workbook"):
            conn.execute("DELETE FROM "+table+" WHERE doc_id=? AND sha=?",(doc_id,sha))
        conn.execute("CREATE TEMP TABLE shared_string (idx INTEGER PRIMARY KEY, value TEXT NOT NULL)")
        with zipfile.ZipFile(path) as z:
            if len(z.infolist())!=len(z.NameToInfo):
                raise WorkbookError("duplicated workbook archive entry")
            plan=workbook_plan(z)
            if "xl/sharedStrings.xml" in z.NameToInfo:
                strings=[]
                for index, node in enumerate(items(z,"xl/sharedStrings.xml",{("sst","si")})):
                    strings.append((index,string_content(node)))
                    if len(strings)>=512:
                        conn.executemany("INSERT INTO shared_string VALUES (?,?)",strings)
                        strings.clear()
                        args.progress("xlsx_strings",index+1)
                if strings: conn.executemany("INSERT INTO shared_string VALUES (?,?)",strings)
            @lru_cache(maxsize=256)
            def shared(i):
                result=conn.execute("SELECT value FROM shared_string WHERE idx=?",(i,)).fetchone()
                if result is None:
                    raise WorkbookError("unavailable shared string")
                return result[0]
            total_rows=total_cells=0
            for sn,(name,vis,family,entry) in enumerate(plan,1):
                rows=cells=last=0
                rbatch=[]; cbatch=[]; mbatch=[]
                args.progress("xlsx_rows",sn,0,len(plan))
                if family=="worksheet":
                    for node in items(z,entry,{("sheetData","row"),("mergeCells","mergeCell")}):
                        if local(node.tag)=="mergeCell":
                            ref=attr(node,"ref")
                            a,sep,b=ref.partition(":")
                            if not sep: raise WorkbookError("invalid merged-cell range")
                            ra,ca=address(a); rb,cb=address(b)
                            if rb<ra or cb<ca: raise WorkbookError("invalid merged-cell bounds")
                            mbatch.append((doc_id,sha,sn,ra,rb,ref))
                            if len(mbatch)>=512:
                                conn.executemany("INSERT INTO ac_xlsx_merge VALUES (?,?,?,?,?,?)",mbatch)
                                mbatch.clear()
                            continue
                        rn=valid_pos(attr(node,"r",str(last+1)),1048576,"row number")
                        if rn<=last: raise WorkbookError("worksheet rows are not in ascending order")
                        rows+=1; last=rn
                        rbatch.append((doc_id,sha,sn,rn,int(attr(node,"hidden") in ("1","true"))))
                        col_previous=0
                        for cell in node:
                            if local(cell.tag)!="c": continue
                            ref=attr(cell,"r") or letters(col_previous+1)+str(rn)
                            r,c=address(ref)
                            if r!=rn or c<=col_previous: raise WorkbookError("duplicate or conflicting cell addresses")
                            col_previous=c
                            kind=attr(cell,"t","n")
                            val=formula=fi=None
                            for ch in cell:
                                field=local(ch.tag)
                                if field=="v": val=ch.text if ch.text is not None else ""
                                elif field=="f":
                                    formula=ch.text if ch.text is not None else ""
                                    if ch.attrib: fi=json.dumps(ch.attrib,ensure_ascii=False,separators=(",",":"))
                                elif field=="is": val=string_content(ch)
                            if kind=="s":
                                if val is None or not re.fullmatch(r"[0-9]{1,10}",val):
                                    raise WorkbookError("invalid shared string index")
                                val=shared(int(val))
                            cbatch.append((doc_id,sha,sn,rn,c,ref,val,formula,fi,kind,attr(cell,"s") or None))
                            cells+=1
                            if len(cbatch)>=512:
                                conn.executemany("INSERT INTO ac_xlsx_cell VALUES (?,?,?,?,?,?,?,?,?,?,?)",cbatch)
                                cbatch.clear()
                        if len(rbatch)>=512:
                            conn.executemany("INSERT INTO ac_xlsx_row VALUES (?,?,?,?,?)",rbatch)
                            rbatch.clear()
                            args.progress("xlsx_rows",sn,rows,len(plan))
                if rbatch: conn.executemany("INSERT INTO ac_xlsx_row VALUES (?,?,?,?,?)",rbatch)
                if cbatch: conn.executemany("INSERT INTO ac_xlsx_cell VALUES (?,?,?,?,?,?,?,?,?,?,?)",cbatch)
                if mbatch: conn.executemany("INSERT INTO ac_xlsx_merge VALUES (?,?,?,?,?,?)",mbatch)
                conn.execute("INSERT INTO ac_xlsx_sheet VALUES (?,?,?,?,?,?,?,?)",(doc_id,sha,sn,name,vis,int(family=="worksheet"),rows,last))
                total_rows+=rows; total_cells+=cells
                args.progress("xlsx_rows",sn,rows,len(plan))
        verify()
        conn.execute("INSERT INTO ac_xlsx_workbook VALUES (?,?,?,?,?,?)",(doc_id,sha,1,len(plan),total_rows,total_cells))
        conn.commit()
        return dict(xlsx_sheets=len(plan),xlsx_rows=total_rows,xlsx_cells=total_cells,xlsx_cached=False,
                    xlsx_scope="project_sqlite" if args.project_db else "artifact_sqlite",issues=[])
    except (sqlite3.Error, zipfile.BadZipFile, ET.ParseError, KeyError) as e:
        raise WorkbookError("cannot build full XLSX SQLite index: "+type(e).__name__) from e
    finally:
        conn.close()
