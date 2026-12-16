"""Process-isolated explorer for a fixed, already verified, project DB path."""
import json
from pathlib import Path
import re
import sqlite3
import stat
import sys
import time

TABLE_HINTS = {
    "ac_material_review_state": "자료 분석 실행 기록입니다. 실행 시각, 로컬 처리·AI 상태, 처리한 파일 수와 분석 당시 자료 목록이 들어 있습니다.",
    "ac_tree_snapshot": "도면 색인의 버전과 부분 추출 여부, 색인 대상 도면 목록입니다.",
    "ac_tree_entry": "도면 검색용 항목입니다. 배치, 글자, 객체 핸들과 위치가 JSON으로 저장될 수 있습니다. CAD 원본 전체는 아닙니다.",
    "ac_tree_pdf": "PDF 물리 쪽별 색인입니다. 로컬에서 뽑은 줄과 추출 출처를 저장합니다.",
    "ac_pdf_page_risk": "PDFium 쪽별 진단입니다. 점수·기준·원인·AI 전송 후보 여부를 보여줍니다. 점수는 판독 정확도가 아닙니다.",
    "ac_pdf_page_visual_read": "이전 버전에서 사용한 PDF 시각 판독 기록입니다. 최신 공사에서는 없을 수 있습니다.",
    "ac_pdf_visual_candidate": "PDF 쪽별 AI 판독 기록입니다. 모델, 처리 상태, 추출한 후보를 보관합니다. 원본과 대조하세요.",
    "ac_xlsx_workbook": "Excel 통합문서별 색인 버전과 집계입니다.",
    "ac_xlsx_sheet": "Excel 시트별 이름, 숨김·읽기 상태와 추출 행 수입니다.",
    "ac_xlsx_row": "Excel 시트의 물리 행과 저장한 행 내용을 보여줍니다.",
    "ac_xlsx_cell": "Excel 셀 주소·저장 값·수식입니다. 수식을 재계산한 값은 아닙니다.",
    "ac_xlsx_merge": "Excel 병합 셀의 시작·끝 좌표입니다.",
    "ac_search_source": "이전 로컬 유사어 검색의 파일별 개정·색인 상태입니다.",
    "ac_search_row": "이전 로컬 유사어 검색의 발췌와 원본 위치입니다.",
    "ac_search_feature": "이전 검색 인덱스의 기능·마이그레이션 표식입니다.",
    "ac_ai_cad_class": "AI가 붙인 도면 항목 분류와 사용 모델·개정 기록입니다. 사용자 확정 분류와 다를 수 있습니다.",
    "ac_spec_document_law": "시방서별 법령 후보 조회 결과와 처리 범위입니다. 적합성 판정이 아닙니다.",
    "ac_spec_document_law_candidate": "시방서에서 찾은 법령 후보명·시행일·출처 URL입니다. 실제 적용 여부는 별도 확인하세요.",
    "ac_spec_document_law_citation": "시방서에서 연결한 조문 번호와 문서 내 위치입니다. 공식 원문과 적용 시점을 확인하세요.",
    "ac_cad_viewer_choice": "현재 공사에 저장한 DWG 연결 프로그램 선택입니다.",
}
TABLES = frozenset(TABLE_HINTS)
INTERNAL_HINTS = {
    "ac_records": "공사 원본 목록·이력과 민감자료 등록 정보가 섞인 내부 저장소입니다. 원시 행은 조회하지 않습니다.",
    "ac_state": "앱의 공사 내부 상태와 보호 설정을 보관합니다. 원시 행은 조회하지 않습니다.",
    "sqlite_sequence": "SQLite가 자동 증가 번호를 관리하는 내부 테이블입니다.",
    "ac_postit_note": "공사 메모 원문입니다. 이 메뉴 대신 메모에서 확인하세요.",
    "ac_postit_image": "공사 메모에 붙인 이미지 원본입니다. 이 메뉴 대신 메모에서 확인하세요.",
    "ac_outline_chat_result": "대화에서 만든 분석 결과의 내부 보관본입니다. 채팅에서 확인하세요.",
}
SCHEMA_NAMES = {"sqlite_master", "sqlite_schema"}
FUNCTIONS = frozenset("""
    abs avg char coalesce concat concat_ws count date datetime format glob hex ifnull iif instr
    json json_array_length json_error_position json_extract json_quote json_type json_valid
    julianday length like lower ltrim max min nullif printf quote replace round rtrim
    sign strftime substr substring sum time total trim typeof unicode unixepoch upper
    row_number rank dense_rank
""".split())
MAX_ROWS = 200
MAX_CATALOG = 300
MAX_COLS = 32
MAX_CELL = 360
MAX_SQL = 12000
SEMANTIC_SQL = 'SELECT (SELECT dimension FROM meta WHERE slot=1) AS "벡터 차원", count(*) AS "색인 조각", count(DISTINCT registration) AS "자료 수", count(CASE WHEN registration GLOB \'G*\' THEN 1 END) AS "DWG 조각", count(CASE WHEN registration NOT GLOB \'G*\' THEN 1 END) AS "PDF 조각" FROM chunks;'


def clipped(value):
    if value is None:
        return None, False
    if isinstance(value, bytes):
        label = f"[BLOB {len(value)}바이트]"
        return label, True
    text = str(value)
    return (text[:MAX_CELL] + "…", True) if len(text) > MAX_CELL else (text, False)


def result(status, **info):
    return {"status": status, **info}


def open_project(path):
    return sqlite3.connect(path.resolve().as_uri() + "?mode=ro", uri=True, timeout=0.75)


def ordinary_table(ddl):
    return bool(ddl and re.match(r"^CREATE\s+TABLE\b", ddl, re.I))


def catalogue(path):
    if path.name != "프로젝트.sqlite3" or not path.is_file():
        return result("no_db")
    db = None
    try:
        db = open_project(path)
        db.execute("PRAGMA query_only=ON")
        db.execute("PRAGMA trusted_schema=OFF")
        listing = db.execute("SELECT name, sql FROM main.sqlite_schema WHERE type='table' ORDER BY name LIMIT ?",
                             (MAX_CATALOG + 1,)).fetchall()
        tables = []
        for name, ddl in listing[:MAX_CATALOG]:
            readable = name in TABLES and ordinary_table(ddl)
            order = []
            if readable:
                keys = db.execute("SELECT name FROM pragma_table_info(?) WHERE pk > 0 ORDER BY pk", (name,))
                order = [key for key, in keys if re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", key)]
                if not order and not re.search(r"\bWITHOUT\s+ROWID\b", ddl, re.I):
                    order = ["rowid"]
            hint = TABLE_HINTS.get(name) or INTERNAL_HINTS.get(name)
            if not hint:
                hint = ("SQLite 검색 인덱스 또는 보조 테이블입니다. 원시 행은 조회하지 않습니다."
                        if "_fts" in name else "앱 또는 SQLite 내부 테이블입니다. 원시 행은 조회하지 않습니다.")
            tables.append({"name": name, "readable": readable, "hint": hint, "order": order})
        return result("ok", tables=tables, more=len(listing) > MAX_CATALOG)
    except sqlite3.Error as e:
        if getattr(e, "sqlite_errorcode", 0) in (sqlite3.SQLITE_BUSY, sqlite3.SQLITE_LOCKED):
            return result("busy")
        return result("sql_error")
    finally:
        if db is not None:
            db.close()


def query(path, sql):
    if (not isinstance(sql, str) or not sql.strip() or "\x00" in sql
            or len(sql) > MAX_SQL or not re.match(r"\A\s*SELECT\b", sql, re.ASCII | re.I)):
        return result("select_only")
    if path.name != "프로젝트.sqlite3" or not path.is_file():
        return result("no_db")
    db = None
    denied = False
    timed_out = False
    try:
        db = open_project(path)
        db.execute("PRAGMA query_only=ON")
        db.execute("PRAGMA trusted_schema=OFF")
        if hasattr(db, "setconfig"):
            for option, value in (("SQLITE_DBCONFIG_DEFENSIVE", True), ("SQLITE_DBCONFIG_ENABLE_LOAD_EXTENSION", False),
                                  ("SQLITE_DBCONFIG_DQS_DML", False)):
                if hasattr(sqlite3, option):
                    db.setconfig(getattr(sqlite3, option), value)
        available = {name.lower() for name, ddl in db.execute(
            "SELECT name,sql FROM main.sqlite_schema WHERE type='table'"
        ) if name in TABLES and ordinary_table(ddl)}
        if hasattr(db, "setlimit"):
            for prop, maximum in (("SQLITE_LIMIT_SQL_LENGTH", MAX_SQL * 4), ("SQLITE_LIMIT_LENGTH", 4_000_000),
                                  ("SQLITE_LIMIT_COLUMN", 64), ("SQLITE_LIMIT_EXPR_DEPTH", 100),
                                  ("SQLITE_LIMIT_COMPOUND_SELECT", 20), ("SQLITE_LIMIT_ATTACHED", 0),
                                  ("SQLITE_LIMIT_LIKE_PATTERN_LENGTH", 2000)):
                db.setlimit(getattr(sqlite3, prop), maximum)

        def authorize(op, one, two, schema, origin):
            nonlocal denied
            if op == sqlite3.SQLITE_SELECT and not origin:
                return sqlite3.SQLITE_OK
            if (op == sqlite3.SQLITE_READ and (schema == "main" or (schema is None and two == "")) and not origin
                    and (one or "").lower() in available | SCHEMA_NAMES):
                return sqlite3.SQLITE_OK
            if op == sqlite3.SQLITE_FUNCTION and not origin and (two or "").lower() in FUNCTIONS:
                return sqlite3.SQLITE_OK
            denied = True
            return sqlite3.SQLITE_DENY

        deadline = time.monotonic() + 2.5

        def progress():
            nonlocal timed_out
            timed_out = time.monotonic() > deadline
            return int(timed_out)

        db.set_authorizer(authorize)
        db.set_progress_handler(progress, 750)
        cursor = db.execute(sql)  # sqlite3.execute rejects a second SQL statement
        if not cursor.description:
            return result("select_only")
        if len(cursor.description) > MAX_COLS:
            return result("too_many_columns")
        headings = [clipped(col[0])[0] for col in cursor.description]
        truncated = False
        rows = []
        more = False
        for raw in cursor:
            if len(rows) == MAX_ROWS:
                more = True
                break
            row = []
            for x in raw:
                value, shortened = clipped(x)
                truncated |= shortened
                row.append(value)
            rows.append(row)
        return result("ok", columns=headings, rows=rows, more=more, shortened=truncated)
    except sqlite3.ProgrammingError:
        return result("select_only" if not denied else "not_allowed")
    except sqlite3.Error as e:
        if denied:
            return result("not_allowed")
        if timed_out or getattr(e, "sqlite_errorcode", 0) == sqlite3.SQLITE_INTERRUPT:
            return result("timeout")
        if getattr(e, "sqlite_errorcode", 0) in (sqlite3.SQLITE_BUSY, sqlite3.SQLITE_LOCKED):
            return result("busy")
        msg = str(e)
        if "no such table:" in msg.lower():
            return result("missing_table")
        return result("sql_error")
    finally:
        if db is not None:
            db.close()


def semantic_query(project_db, project_id, sql):
    # Only one fixed aggregate may run against the sibling derived index.
    if sql != SEMANTIC_SQL or not isinstance(project_id, str) or not project_id:
        return result("not_allowed")
    if project_db.name != "프로젝트.sqlite3" or not project_db.is_file():
        return result("no_db")
    path = project_db.resolve().parent / "artcraft-semantic-1.1.sqlite3"
    try:
        st = path.lstat()
    except FileNotFoundError:
        return result("semantic_missing")
    except OSError:
        return result("semantic_unavailable")
    if (not stat.S_ISREG(st.st_mode)
            or getattr(st, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT):
        return result("semantic_unavailable")
    db = None
    try:
        # The writer publishes a closed SQLite database by atomic replacement.
        db = sqlite3.connect(path.as_uri() + "?mode=ro&immutable=1", uri=True, timeout=0.75)
        db.execute("PRAGMA query_only=ON")
        db.execute("PRAGMA trusted_schema=OFF")
        ddl = dict(db.execute("SELECT name,sql FROM main.sqlite_schema WHERE type='table' AND name IN ('meta','chunks')"))
        if not all(ordinary_table(ddl.get(n)) for n in ("meta", "chunks")):
            return result("semantic_unavailable")
        allowed = {"meta": {"slot", "project", "dimension"}, "chunks": {"", "registration"}}
        def authorize(op, one, two, schema, origin):
            if not origin and (op == sqlite3.SQLITE_SELECT
                               or (op == sqlite3.SQLITE_READ and schema in (None, "main")
                                   and (two or "") in allowed.get(one, ()))
                               or (op == sqlite3.SQLITE_FUNCTION and two in ("count", "glob"))):
                return sqlite3.SQLITE_OK
            return sqlite3.SQLITE_DENY
        db.set_authorizer(authorize)
        deadline = time.monotonic() + 2.5
        db.set_progress_handler(lambda: int(time.monotonic() > deadline), 750)
        if db.execute("SELECT project FROM meta WHERE slot=1").fetchone() != (project_id,):
            return result("semantic_unavailable")
        cur = db.execute(SEMANTIC_SQL)
        return result("ok", columns=[c[0] for c in cur.description], rows=[list(cur.fetchone())])
    except (sqlite3.Error, OSError):
        return result("semantic_unavailable")
    finally:
        if db is not None:
            db.close()


def main():
    if len(sys.argv) != 2:
        result_value = result("invalid_request")
    else:
        try:
            payload = sys.stdin.buffer.read(64 * 1024 + 1)
            if len(payload) > 64 * 1024:
                raise ValueError("query size")
            obj = json.loads(payload)
            path = Path(sys.argv[1])
            if obj.get("catalog") is True:
                result_value = catalogue(path)
            elif obj.get("semantic") is True:
                result_value = semantic_query(path, obj.get("project_id"), obj.get("sql"))
            else:
                result_value = query(path, obj["sql"])
        except (OSError, ValueError, KeyError, TypeError, sqlite3.Error):
            result_value = result("invalid_request")
    sys.stdout.buffer.write(json.dumps(result_value, ensure_ascii=False, separators=(",", ":")).encode("utf-8", errors="replace"))


if __name__ == "__main__":
    main()
