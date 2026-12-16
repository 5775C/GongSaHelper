#!/usr/bin/env python3
"""Offline PDFium only. Reads pinned bundled native library through ctypes.

Native input is addressed through a file callback, not an ANSI path. Geometry
is from the same PDFium page-to-device transform used for rendering.
"""
from __future__ import annotations
import base64
import argparse
import ctypes as C
from contextlib import contextmanager
import hashlib
import json
import math
import os
from pathlib import Path
import re
import stat
import struct
import sys
import unicodedata
import zlib

DLL_VERSION = "159.0.8149.0"
PINNED_WHEEL = "74d1bace34fb01c660d0b64344d5a4b7d276942b7c6623c88ab59ea21c5acfbd"
PINNED_WIN_DLL = "42d87f68957d745ce9377dfb1d8d63691e19082a7ec29ff421d22779d3142b29"
DRAWING = "도면 PDF"
MAX_RASTER_PIXELS = 16_000_000
MAX_PNG = 48 * 1024**2

class PdfError(RuntimeError):
    pass

def sha256_file(p):
    h = hashlib.sha256()
    with p.open("rb") as f:
        for block in iter(lambda: f.read(1024**2), b""):
            h.update(block)
    return h.hexdigest()

def plain(p):
    s = p.lstat()
    return stat.S_ISREG(s.st_mode) and not p.is_symlink() and not (getattr(s,"st_file_attributes",0) & 1024)

def library_location():
    root = Path(__file__).resolve().parent / "runtime" / "PDFium"
    name = "pdfium.dll" if os.name == "nt" else "libpdfium.so"
    native, manifest = root / name, root / "runtime.json"
    try:
        if root.is_symlink() or (getattr(root.lstat(),"st_file_attributes",0) & 1024):
            raise PdfError("PDFIUM_RUNTIME_LINK")
        if not plain(native) or not plain(manifest) or manifest.stat().st_size > 32768:
            raise PdfError("PDFIUM_RUNTIME_UNSAFE")
        meta = json.loads(manifest.read_text(encoding="utf-8-sig"))
        if (meta.get("filename") != name or meta.get("version") != DLL_VERSION or
            (os.name == "nt" and (meta.get("wheel_sha256") != PINNED_WHEEL or meta.get("sha256") != PINNED_WIN_DLL)) or
            not re.fullmatch(r"[a-f0-9]{64}", str(meta.get("sha256"))) or
            sha256_file(native) != meta["sha256"]):
            raise PdfError("PDFIUM_RUNTIME_INTEGRITY")
    except FileNotFoundError as exc:
        raise PdfError("PDFIUM_RUNTIME_MISSING") from exc
    return native.resolve(strict=True)

Block = C.CFUNCTYPE(C.c_int,C.c_void_p,C.c_ulong,C.POINTER(C.c_ubyte),C.c_ulong)
class FileAccess(C.Structure):
    _fields_ = [("length",C.c_ulong),("read",Block),("owner",C.c_void_p)]

class Pdfium:
    def __enter__(self):
        lib_path = library_location()
        try:
            # On Windows DLL dependencies are searched at the library directory
            # and system locations, not the process current directory.
            self.dll = C.CDLL(str(lib_path))
        except OSError as exc:
            raise PdfError("PDFIUM_RUNTIME_UNLOADABLE") from exc
        i,d,f,p,u = C.c_int,C.c_double,C.c_float,C.c_void_p,C.c_uint
        ip,dp,fp = C.POINTER(i),C.POINTER(d),C.POINTER(f)
        bindings = {
            "InitLibrary": (None, []), "DestroyLibrary": (None, []),
            "LoadCustomDocument": (p, [C.POINTER(FileAccess),C.c_char_p]),
            "GetLastError": (C.c_ulong, []), "CloseDocument": (None,[p]),
            "GetPageCount": (i,[p]), "LoadPage": (p,[p,i]), "ClosePage": (None,[p]),
            "GetPageWidth": (d,[p]), "GetPageHeight": (d,[p]),
            "Page_GetRotation": (i,[p]),
            "PageToDevice": (i,[p,i,i,i,i,i,d,d,ip,ip]),
            "Text_LoadPage": (p,[p]), "Text_ClosePage": (None,[p]),
            "Text_CountChars": (i,[p]), "Text_GetUnicode": (u,[p,i]),
            "Text_GetCharBox": (i,[p,i,dp,dp,dp,dp]),
            "Text_GetTextObject": (p,[p,i]), "TextObj_GetTextRenderMode": (i,[p]),
            "Text_HasUnicodeMapError": (i,[p,i]),
            "Page_CountObjects": (i,[p]), "Page_GetObject": (p,[p,i]),
            "PageObj_GetType": (i,[p]), "FormObj_CountObjects": (i,[p]),
            "FormObj_GetObject": (p,[p,C.c_ulong]), "PageObj_GetBounds": (i,[p,fp,fp,fp,fp]),
            "Bitmap_Create": (p,[i,i,i]), "Bitmap_FillRect": (i,[p,i,i,i,i,C.c_ulong]),
            "Bitmap_GetBuffer": (p,[p]), "Bitmap_GetStride": (i,[p]), "Bitmap_Destroy": (None,[p]),
            "RenderPageBitmap": (None,[p,p,i,i,i,i,i,i]),
        }
        try:
            for name,(ret,args) in bindings.items():
                key = "FPDF" + ("" if name.startswith(("Text_","TextObj_","Bitmap_","Page_","PageObj_","FormObj_")) else "_") + name
                call = getattr(self.dll,key)
                call.restype,call.argtypes = ret,args
                setattr(self,name,call)
        except AttributeError as exc:
            raise PdfError("PDFIUM_RUNTIME_INCOMPATIBLE") from exc
        self.InitLibrary()
        return self
    def __exit__(self,*_):
        self.DestroyLibrary()
    @contextmanager
    def doc(self, path, expected=None):
        if not plain(path):
            raise PdfError("PDF_INPUT_UNSAFE")
        with path.open("rb") as f:
            st = os.fstat(f.fileno())
            if st.st_size < 1 or st.st_size > C.c_ulong(-1).value:
                raise PdfError("PDF_INPUT_LENGTH")
            def verify_sha():
                f.seek(0)
                digest=hashlib.sha256()
                for chunk in iter(lambda: f.read(1<<20), b""):
                    digest.update(chunk)
                if digest.hexdigest()!=expected:
                    raise PdfError("PDF_SOURCE_CHANGED")
            if expected: verify_sha()
            @Block
            def reader(_,offset,address,n):
                try:
                    if offset+n > st.st_size:
                        return 0
                    f.seek(offset)
                    b = f.read(n)
                    if len(b) != n:
                        return 0
                    C.memmove(address,b,n)
                    return 1
                except (OSError, OverflowError, ValueError):
                    return 0
            access = FileAccess(st.st_size,reader,None)
            h = self.LoadCustomDocument(C.byref(access),None)
            if not h:
                raise PdfError("PDFIUM_OPEN_FAILED_"+str(self.GetLastError()))
            try:
                count = self.GetPageCount(h)
                if count < 1:
                    raise PdfError("PDFIUM_PAGE_COUNT")
                yield h,count
                newer = os.fstat(f.fileno())
                if newer.st_size != st.st_size or newer.st_mtime_ns != st.st_mtime_ns:
                    raise PdfError("PDF_SOURCE_CHANGED")
                if expected: verify_sha()
            finally:
                self.CloseDocument(h)
    @contextmanager
    def page(self, doc, index, count):
        if not 1 <= index <= count:
            raise PdfError("PDF_PAGE_OUT_OF_RANGE")
        p = self.LoadPage(doc,index-1)
        if not p:
            raise PdfError("PDFIUM_PAGE_LOAD")
        try:
            w,h = self.GetPageWidth(p),self.GetPageHeight(p)
            if not (math.isfinite(w) and math.isfinite(h) and w > 0 and h > 0):
                raise PdfError("PDFIUM_PAGE_SIZE")
            yield p,w,h
        finally:
            self.ClosePage(p)
    def box(self,p,lp,bp,rp,tp):
        x,y = C.c_int(),C.c_int()
        pts = []
        for px,py in ((lp,bp),(rp,bp),(lp,tp),(rp,tp)):
            if not all(map(math.isfinite,(px,py))):
                return None
            if not self.PageToDevice(p,0,0,100000,100000,0,px,py,C.byref(x),C.byref(y)):
                return None
            pts.append((x.value/100000,y.value/100000))
        l,t,r,b = min(x for x,y in pts),min(y for x,y in pts),max(x for x,y in pts),max(y for x,y in pts)
        return l,t,r,b
    def inspect_objects(self,p):
        path_n,img_n,img_area,nested,limited = 0,0,0.0,False,False
        stack = [(p,False,0)]
        while stack:
            obj,is_form,depth = stack.pop()
            n = self.FormObj_CountObjects(obj) if is_form else self.Page_CountObjects(obj)
            if n < 0:
                limited = True
                continue
            getter = self.FormObj_GetObject if is_form else self.Page_GetObject
            for pos in range(n):
                h = getter(obj,pos)
                if not h:
                    limited = True
                    continue
                typ = self.PageObj_GetType(h)
                if typ == 2:
                    path_n += 1
                elif typ == 3:
                    img_n += 1
                    if depth:
                        nested = True
                        continue
                    l,b,r,t = C.c_float(),C.c_float(),C.c_float(),C.c_float()
                    if self.PageObj_GetBounds(h,C.byref(l),C.byref(b),C.byref(r),C.byref(t)):
                        rect = self.box(p,l.value,b.value,r.value,t.value)
                        if rect:
                            a,c,d,e = rect
                            img_area += max(0,min(1,d)-max(0,a))*max(0,min(1,e)-max(0,c))
                elif typ == 5:
                    if depth < 10:
                        stack.append((h,True,depth+1))
                    else:
                        limited = True
        return path_n,img_n,min(100.0,img_area*100),nested,limited
    def extract_words(self,p,width,height):
        t = self.Text_LoadPage(p)
        if not t:
            raise PdfError("PDFIUM_TEXT_LOAD")
        try:
            n = self.Text_CountChars(t)
            if n < 0:
                raise PdfError("PDFIUM_TEXT_LENGTH")
            vals,word,boxes = [],[],[]
            prior_box,prior_obj = None,None
            line,pos = 1,1
            invalid,hidden,outside,valid = 0,0,0,0
            def flush():
                nonlocal pos
                if word and boxes:
                    l,top,r,b = (min(x[0] for x in boxes),min(x[1] for x in boxes),
                                 max(x[2] for x in boxes),max(x[3] for x in boxes))
                    vals.append({"text":"".join(word),"reading_path":[1,1,line,pos],"xyxy":[round(l*width,3),round(top*height,3),round(r*width,3),round(b*height,3)]})
                    pos += 1
                word.clear();boxes.clear()
            for j in range(n):
                u = self.Text_GetUnicode(t,j)
                if not u or u > 0x10ffff or 0xd800 <= u <= 0xdfff or u == 65533 or self.Text_HasUnicodeMapError(t,j) == 1:
                    invalid += 1
                    flush();prior_box=prior_obj=None
                    continue
                ch = chr(u)
                if ch.isspace() or not ch.isprintable():
                    flush();prior_box=prior_obj=None
                    if ch == "\n":
                        line += 1;pos=1
                    continue
                obj = self.Text_GetTextObject(t,j)
                if obj and self.TextObj_GetTextRenderMode(obj) in (3,7):
                    hidden += 1
                    flush();prior_box=prior_obj=None
                    continue
                l,r,b,top = C.c_double(),C.c_double(),C.c_double(),C.c_double()
                box = self.box(p,l.value,b.value,r.value,top.value) if self.Text_GetCharBox(t,j,C.byref(l),C.byref(r),C.byref(b),C.byref(top)) else None
                if not box:
                    invalid += 1
                    flush();prior_box=prior_obj=None
                    continue
                x,y,x1,y1 = box
                if not (0 <= (x+x1)/2 <= 1 and 0 <= (y+y1)/2 <= 1):
                    outside += 1
                    flush();prior_box=prior_obj=None
                    continue
                box=(max(0,x),max(0,y),min(1,x1),min(1,y1))
                valid += 1
                if prior_box and obj != prior_obj:
                    # Separate disjoint CAD text objects, especially independent
                    # adjacent dimension labels. Printed reading order is not geometry.
                    a,c,d,e = prior_box
                    gap=max(0,x-d,a-x1,y-e,c-y1)
                    natural=max(0.00035,min(max(d-a,e-c),max(x1-x,y1-y))*0.33)
                    if gap>natural:
                        flush()
                word.append(ch); boxes.append(box); prior_box,prior_obj = box,obj
            flush()
            return vals,valid,invalid,hidden,outside
        finally:
            self.Text_ClosePage(t)
    def render_png(self,p,w,h,long_edge,out,region=None,highlight=None):
        if not 128 <= int(long_edge) <= 5200:
            raise PdfError("PDF_RENDER_SIZE")
        scale = min(int(long_edge)/max(w,h),math.sqrt(MAX_RASTER_PIXELS/(w*h)))
        rw,rh = max(1,int(w*scale)),max(1,int(h*scale))
        ox=oy=0
        fw,fh=rw,rh
        if region is not None:
            left,top,right,bottom=region
            ox,oy=math.floor(fw*left),math.floor(fh*top)
            rw=max(1,math.ceil(fw*right)-ox)
            rh=max(1,math.ceil(fh*bottom)-oy)
        bmp = self.Bitmap_Create(rw,rh,0)
        if not bmp:
            raise PdfError("PDFIUM_BITMAP_ALLOCATION")
        try:
            self.Bitmap_FillRect(bmp,0,0,rw,rh,0xffffffff)
            self.RenderPageBitmap(bmp,p,-ox,-oy,fw,fh,0,1)
            if highlight:
                hl,ht,hr,hb=highlight
                x0,y0=max(0,math.floor(hl*fw)-ox),max(0,math.floor(ht*fh)-oy)
                x1,y1=min(rw,math.ceil(hr*fw)-ox),min(rh,math.ceil(hb*fh)-oy)
            buf=self.Bitmap_GetBuffer(bmp); stride=self.Bitmap_GetStride(bmp)
            if not buf or stride != rw*4:
                raise PdfError("PDFIUM_BITMAP_LAYOUT")
            compressed=zlib.compressobj(3)
            idat=[]
            seen=ink=0
            rowbuf=bytearray(1+rw*3)
            for yy in range(rh):
                row=C.string_at(buf+yy*stride,stride)
                rowbuf[1::3]=row[2::4]
                rowbuf[2::3]=row[1::4]
                rowbuf[3::3]=row[0::4]
                if highlight and y0 <= yy < y1:
                    for xx in range(x0,x1):
                        k=1+xx*3
                        rowbuf[k+2]=rowbuf[k+2]*7//10
                idat.append(compressed.compress(rowbuf))
                if yy%5==0:
                    for i in range(0,len(row),20):
                        ink += min(row[i:i+3]) < 218
                        seen += 1
            idat.append(compressed.flush())
            prefix=lambda kind,data: struct.pack(">I",len(data))+kind+data+struct.pack(">I",zlib.crc32(kind+data)&0xffffffff)
            png=(b"\x89PNG\r\n\x1a\n"+prefix(b"IHDR",struct.pack(">IIBBBBB",rw,rh,8,2,0,0,0))+
                 prefix(b"IDAT",b"".join(idat))+prefix(b"IEND",b""))
            if len(png) > MAX_PNG:
                raise PdfError("PDFIUM_PNG_OVERSIZE")
            if out is None:
                return rw,rh,png
            with out.open("xb") as f:
                f.write(png)
            return rw,rh,(100*ink/seen if seen else 0)
        finally:
            self.Bitmap_Destroy(bmp)
    def measure(self, p, w, h):
        words,valid,invalid,hidden,outside=self.extract_words(p,w,h)
        paths,images,area,nested,limited=self.inspect_objects(p)
        return words,dict(valid=valid,invalid=invalid,hidden=hidden,outside=outside,paths=paths,images=images,
                           image_area=round(area,3),nested=nested,limited=limited,rotation=self.Page_GetRotation(p)*90)

def risk(role,m):
    """Routing hint only. Never use a missed or empty layer to infer absence."""
    threshold=20 if role == DRAWING else 55
    signals=[]
    def add(ok,reason,n):
        if ok:signals.append((reason,n))
    add(m["valid"]==0 and (m["ink"]>0.025 or m["paths"] or m["images"]),"no_visible_native_text",65)
    add(m["image_area"]>=60,"image_dominant",65)
    add(3<=m["image_area"]<60 or (m["nested"] and m["images"]>0),"mixed_or_nested_graphics",28)
    # An ordinary document's visible mapping can be partly wrong despite numerous readable words.
    add(m["invalid"]>0 and m["invalid"]>=max(2,m["valid"]*.01),"unicode_or_box_error",35)
    add(m["hidden"]>0,"hidden_text_layer",35)
    add(m["outside"]>=max(5,m["valid"]*.025),"characters_outside_visible_crop",25)
    add(m["rotation"]!=0 and (m["outside"] or m["invalid"]),"rotation_with_text_ambiguity",22)
    add(m["paths"]>=1200,"dense_vector_geometry",22)
    add(m["paths"]>=9000,"fine_lines_or_symbols",16)
    add(m["valid"]<60 and (m["paths"]>=80 or m["images"]),"sparse_native_text",25)
    add(m["limited"],"object_inventory_incomplete",22)
    score=min(100,sum(n for _,n in signals))
    return dict(ai_visual_candidate=score>=threshold,ai_visual_state="measured",ai_visual_score=score,
                ai_visual_threshold=threshold,ai_visual_reasons=[k for k,n in signals],ai_visual_features=m)

def extract(path,out,args,*,run,error,emit,digest,png_size,tool,describe,role=""):
    pages=[]
    try:
        with Pdfium() as api, api.doc(path) as (doc,n):
            for page in range(1,n+1):
                args.progress("pdf_page",page,n)
                item={"page":page,"source_dpi":args.dpi,"issues":[],"ai_visual_state":"unmeasured","ai_visual_candidate":False}
                pages.append(item)
                stem=f"page-{page:04d}"
                try:
                    with api.page(doc,page,n) as (p,w,h):
                        item["size"]=[w,h]
                        words,features=None,None
                        try:
                            words,features=api.measure(p,w,h)
                            leaf=stem+".words.json"
                            emit(out/leaf,{"page":page,"unit":"PDF pt, top-left","size":[w,h],"words":words})
                            item.update(words=leaf,words_sha256=digest(out/leaf),native_word_count=len(words),
                                        native_line_count=len({tuple(x["reading_path"][:3]) for x in words}),
                                        embedded_image_rows=features["images"],display_rotation=features["rotation"])
                        except (OSError, PdfError, OverflowError, ValueError) as exc:
                            item["issues"].append("native_text_unavailable")
                            item["native_error"]=describe(exc)
                        try:
                            leaf=stem+".png"
                            edge=int(max(1200,min(3200,math.ceil(max(w,h)*args.dpi/72))))
                            width,height,ink=api.render_png(p,w,h,edge,out/leaf)
                            item.update(png=leaf,png_sha256=digest(out/leaf),render_pixels=[width,height])
                            if features is None:
                                item.update(ai_visual_state="extraction_failed_render_available",ai_visual_candidate=True,
                                            ai_visual_score=100,ai_visual_reasons=["native_text_unavailable"])
                            else:
                                features["ink"]=round(ink,3)
                                item.update(risk(role,features))
                        except (OSError, PdfError, OverflowError, ValueError, MemoryError) as exc:
                            item["issues"].append("render_unavailable")
                            item["render_error"]=describe(exc)
                            # Never queue a page whose complete raster does not exist.
                            item.update(ai_visual_state="render_unavailable",ai_visual_candidate=False)
                except (OSError, PdfError, OverflowError, ValueError) as exc:
                    item["issues"].append("page_unavailable");item["page_error"]=describe(exc)
    except (OSError, PdfError, OverflowError, ValueError) as exc:
        raise error(str(exc)) from exc
    issues=["one_or_more_pages_partial"] if any(p["issues"] for p in pages) else []
    emit(out/"pages.json",{"expected":len(pages),"processed":len(pages),"pages":pages,"issues":issues,"pdf_engine":"pdfium","pdfium_version":DLL_VERSION})
    return {"pages_expected":len(pages),"pages_processed":len(pages),"issues":issues,"page_index":"pages.json",
            "pdf_engine":"pdfium","pdfium_version":DLL_VERSION,"ocr_language_available":False,
            "visual_candidates":sum(p["ai_visual_candidate"] for p in pages),
            "completeness":"physical_pdf_pages_only; OCR and interpretation are not verified"}

def lines(words):
    by={}
    for word in words:
        by.setdefault(tuple(word["reading_path"][:3]),[]).append(word)
    return list(by.values())

def find_boxes(word_rows,key,w,h,strict=False):
    norm=lambda v:" ".join(unicodedata.normalize("NFKC",v).casefold().split())
    key=norm(key)
    if not key or len(key)>120:
        raise PdfError("PDF_SEARCH_TERM")
    result=[]
    for row in lines(word_rows):
        flat, spans = "", []
        for word in row:
            if flat:flat+=" "
            start=len(flat);flat+=norm(word["text"]);spans.append((start,len(flat),word["xyxy"]))
        start=0
        while (k:=flat.find(key,start)) >= 0:
            if strict and ((k and key[0].isalnum() and flat[k-1].isalnum())
                           or (k+len(key)<len(flat) and key[-1].isalnum() and flat[k+len(key)].isalnum())):
                start=k+max(1,len(key))
                continue
            selected=[box for a,b,box in spans if a<k+len(key) and b>k]
            if selected:
                box=[min(p[0] for p in selected)/w,min(p[1] for p in selected)/h,max(p[2] for p in selected)/w,max(p[3] for p in selected)/h]
                result.append([round(x,7) for x in box])
            if len(result)>=80:
                return result
            start=k+max(1,len(key))
    return result

def excerpt(api,pg,w,h,number,term):
    if len(term.strip())<4:
        return {"page":number,"state":"anchor_unavailable"}
    rows,*_=api.extract_words(pg,w,h)
    boxes=find_boxes(rows,term,w,h,strict=True)
    if len(boxes)!=1:
        return {"page":number,"state":"anchor_unavailable"}
    l,t,r,b=boxes[0]
    if not (0<=l<r<=1 and 0<=t<b<=1):
        return {"page":number,"state":"anchor_unavailable"}
    # Retain surrounding drawing symbols or adjacent text. Coordinates are in rotated, cropped display space.
    dx=max(32/w,((r-l)*0.25), (min(180,w)/w-(r-l))/2)
    dy=max(35/h,((b-t)*0.7), (min(120,h)/h-(b-t))/2)
    region=[max(0,l-dx),max(0,t-dy),min(1,r+dx),min(1,b+dy)]
    width,height,png=api.render_png(pg,w,h,3000,None,region,boxes[0])
    if len(png)>700000:
        width,height,png=api.render_png(pg,w,h,1700,None,region,boxes[0])
    if len(png)>700000:
        return {"page":number,"state":"excerpt_too_large"}
    return {"page":number,"state":"verified","width":width,"height":height,"region":region,
            "box":boxes[0],"png":base64.b64encode(png).decode("ascii")}

def cli(argv=None):
    p=argparse.ArgumentParser()
    modes=p.add_mutually_exclusive_group(required=True)
    modes.add_argument("--probe",action="store_true")
    modes.add_argument("--page-count",metavar="PDF")
    modes.add_argument("--preview",metavar="PDF")
    modes.add_argument("--render-page",nargs=3,metavar=("PDF","N","OUT"))
    modes.add_argument("--find-page",nargs=3,metavar=("PDF","N","KEYWORD"))
    modes.add_argument("--excerpt-page",nargs=4,metavar=("PDF","N","SHA256","EXACT_TEXT"))
    p.add_argument("--preview-pages",type=int,default=40)
    p.add_argument("--long-edge",type=int,default=2200)
    a=p.parse_args(argv)
    try:
        if not 1<=a.preview_pages<=40:
            raise PdfError("PDF_PREVIEW_LIMIT")
        with Pdfium() as api:
            if a.probe:
                response={"ready":True,"version":DLL_VERSION}
            else:
                targeted=a.render_page or a.find_page or a.excerpt_page
                src=Path(a.page_count or a.preview or targeted[0])
                expected=a.excerpt_page[2] if a.excerpt_page else None
                if a.excerpt_page and not re.fullmatch(r"[0-9a-f]{64}",expected):
                    raise PdfError("PDF_SOURCE_HASH")
                with api.doc(src,expected) as (doc,n):
                    if a.page_count:
                        response={"pages":n}
                    elif a.preview:
                        items=[]
                        for number in range(1,min(n,a.preview_pages)+1):
                            try:
                                with api.page(doc,number,n) as (pg,w,h):
                                    rows,*_=api.extract_words(pg,w,h)
                                items.append({"page":number,"lines":[" ".join(t["text"] for t in r) for r in lines(rows)],"issues":[]})
                            except (OSError, PdfError, OverflowError, ValueError):
                                items.append({"page":number,"lines":[],"issues":["page_or_text_unavailable"]})
                        response={"pages_total":n,"pages":items}
                    else:
                        number=int(targeted[1])
                        with api.page(doc,number,n) as (pg,w,h):
                            if a.render_page:
                                dst=Path(a.render_page[2])
                                if dst.suffix.lower()!=".png" or dst.resolve()==src.resolve():
                                    raise PdfError("PDF_RENDER_OUTPUT")
                                width,height,_=api.render_png(pg,w,h,a.long_edge,dst)
                                response={"page":number,"width":width,"height":height}
                            elif a.excerpt_page:
                                response=excerpt(api,pg,w,h,number,a.excerpt_page[3])
                            else:
                                rows,*_=api.extract_words(pg,w,h)
                                response={"page":number,"width":w,"height":h,"ratio":w/h,"boxes":find_boxes(rows,a.find_page[2],w,h)}
        print(json.dumps(response,ensure_ascii=True,separators=(",",":")))
        return 0
    except (PdfError,OSError,ValueError,OverflowError,MemoryError) as exc:
        err=str(exc)
        code=err if re.fullmatch(r"PDF[A-Z0-9_]+",err) else "PDFIUM_OPERATION_FAILED"
        print(json.dumps({"ready":False,"error":code}),file=sys.stderr)
        return 2

if __name__=="__main__":
    sys.exit(cli())
