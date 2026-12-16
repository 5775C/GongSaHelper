"""Install/validate the optional ArtCraft semantic runtime using bundled Windows Python."""
from __future__ import annotations

import argparse
import hashlib
import http.client
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
from urllib.parse import urlsplit
import uuid

BASE = "https://huggingface.co/intfloat/multilingual-e5-small/resolve/614241f622f53c4eeff9890bdc4f31cfecc418b3/onnx/"
MODELS = {
    "tokenizer.json": ("0b44a9d7b51c3c62626640cda0e2c2f70fdacdc25bbbd68038369d14ebdf4c39", 25_000_000),
    "model.onnx": ("ca456c06b3a9505ddfd9131408916dd79290368331e7d76bb621f1cba6bc8665", 520_000_000),
}
PIP = "https://files.pythonhosted.org/packages/de/f0/c81e05b613866b76d2d1066490adf1a3dbc4ee9d9c839961c3fc8a6997af/pip-26.0.1-py3-none-any.whl"
PIP_SHA = "bdb1b08f4274833d62c1aa29e20907365a2ceb950410df15fc9521bad440122b"
MODEL_CARD = BASE.removesuffix("onnx/").replace("/resolve/", "/raw/") + "README.md"
# Locked CPython 3.14 Windows x64 wheel URLs, SHA-256 and byte counts.
# Taken from the publishers' exact PyPI release records. No runtime index resolution.
WHEELS = (
    ("anyio==4.16.0", "anyio-4.16.0-py3-none-any.whl", "https://files.pythonhosted.org/packages/a9/16/7757fb84c819accc7d7e9af5291b261e4abb8627ee040f99e7d35ef2457a/anyio-4.16.0-py3-none-any.whl", "c66ae634e0b8228396b801741beb3294326d4b6102f7bba4041c0dfb58c29026", 134521),
    ("click==8.5.1", "click-8.5.1-py3-none-any.whl", "https://files.pythonhosted.org/packages/31/7d/164b7ffc8624fe9efb4221bf9af485d5c1e41b9ae118045d2b6dc5457d8b/click-8.5.1-py3-none-any.whl", "8bb5376d2006950386f8c6427613334a2acadc5f559cb80e638d00b4df957e37", 126163),
    ("colorama==0.4.6", "colorama-0.4.6-py2.py3-none-any.whl", "https://files.pythonhosted.org/packages/d1/d6/3965ed04c63042e047cb6a3e6ed1a63a35087b6a609aa3a15ed8ac56c221/colorama-0.4.6-py2.py3-none-any.whl", "4f1d9991f5acc0ca119f9d443620b77f9d6b33703e51011c16baf57afb285fc6", 25335),
    ("filelock==4.5.3", "filelock-4.5.3-py3-none-any.whl", "https://files.pythonhosted.org/packages/f5/f4/a6fdaf33401c9dd6de542823fa4855d0d8ec4379c4da841974cbe5264061/filelock-4.5.3-py3-none-any.whl", "06886998a31a109eba424856c325ba935bc3a3d4c78e902b64a0179780f33ea9", 249744),
    ("flatbuffers==26.12.11", "flatbuffers-26.12.11-py3-none-any.whl", "https://files.pythonhosted.org/packages/e6/7f/bcc7654037a71c703a330be75a85a76b0b548c8d0edbfe092a662d268724/flatbuffers-26.12.11-py3-none-any.whl", "d66fbef33012bcb895eed8254f91ced8c3d5ef4ed6019ae3fe96195edd53e6b3", 30962),
    ("fsspec==2026.9.0", "fsspec-2026.9.0-py3-none-any.whl", "https://files.pythonhosted.org/packages/6c/c0/a98505f18594f1bce828bb159cec0fcf9860562f1a2c85913409fc8f3d9e/fsspec-2026.9.0-py3-none-any.whl", "8dd6e646e99ea382bd85f97a45e6b526a442d79423a7dc673f1e2756d05fcb5f", 221738),
    ("h11==0.16.0", "h11-0.16.0-py3-none-any.whl", "https://files.pythonhosted.org/packages/04/4b/29cac41a4d98d144bf5f6d33995617b185d14b22401f75ca86f384e87ff1/h11-0.16.0-py3-none-any.whl", "63cf8bbe7522de3bf65932fda1d9c2772064ffb3dae62d55932da54b31cb6c86", 37515),
    ("hf-xet==1.8.2", "hf_xet-1.8.2-cp38-abi3-win_amd64.whl", "https://files.pythonhosted.org/packages/1c/6a/4339ce338aac94277456b0e9fd6dde4c5673fce39980c23c62847777b704/hf_xet-1.8.2-cp38-abi3-win_amd64.whl", "314b8ad7f03acfa754cbe42f4e3776da9b5f5e53ee833a5de529ed098cceaaa2", 4147924),
    ("httpcore2==2.18.1", "httpcore2-2.18.1-py3-none-any.whl", "https://files.pythonhosted.org/packages/3a/99/f09b0debe5548a1c72bda118309d664b281d463670d7afc54094e21784ab/httpcore2-2.18.1-py3-none-any.whl", "7efa2a2bb6ee1c499859276252e65083b7ac434f9781a96c9a6d7178b9eec252", 87299),
    ("httpx2==2.18.1", "httpx2-2.18.1-py3-none-any.whl", "https://files.pythonhosted.org/packages/ec/bc/be583006efe6a5bd50d64d3bbbea90d2bd42a5541868eda4d13359e17d18/httpx2-2.18.1-py3-none-any.whl", "72412b3d2491b60287ed0d261b197e3b1b884212a2054925cc486a8f3d878372", 99428),
    ("huggingface-hub==2.7.0", "huggingface_hub-2.7.0-py3-none-any.whl", "https://files.pythonhosted.org/packages/e7/1d/f38f1969e053cca5392d8dd6582f945df1d8a11ea32e9364a337c0c859aa/huggingface_hub-2.7.0-py3-none-any.whl", "25ba03433b07d6283d9e2e44dec70dc81995018c2800d72653dcb2ec2a2f8ad6", 869962),
    ("idna==3.22", "idna-3.22-py3-none-any.whl", "https://files.pythonhosted.org/packages/30/a7/caf58945e4b58d65a2e1600a58874c054186ed409c4ea39de423a0862dcb/idna-3.22-py3-none-any.whl", "31a31af1332d71003834bba75d6ace36b5c68932a27e803d745d3fb0e78988e4", 70668),
    ("numpy==2.5.5", "numpy-2.5.5-cp314-cp314-win_amd64.whl", "https://files.pythonhosted.org/packages/74/e2/494516771374b43060c1b778b371cba53d576abd3aee1275eecd73896e3b/numpy-2.5.5-cp314-cp314-win_amd64.whl", "20145b11776d2f7570cd61351b156a51d3a341822282095baa819d87272bc710", 12710543),
    ("onnxruntime==1.32.0", "onnxruntime-1.32.0-cp314-cp314-win_amd64.whl", "https://files.pythonhosted.org/packages/da/50/bcc038601b4c044f07925ac11dc04e8ad4bbea87db9b4b3a2ac0823c6ddb/onnxruntime-1.32.0-cp314-cp314-win_amd64.whl", "2b08ee990d00ab2ee129c5e039f7339963335a4d76f5bd22bfb4f896ae1cec0a", 17123630),
    ("packaging==26.4", "packaging-26.4-py3-none-any.whl", "https://files.pythonhosted.org/packages/ba/7b/5504f91c9c2733f693d7759e50ede5d27119d4da7e5836c46d3b5ff81d56/packaging-26.4-py3-none-any.whl", "81383611a09c1bc0b08b76e0fd5829d7c6824c65b27a6aee339da133f4233ea2", 140049),
    ("protobuf==7.37.0", "protobuf-7.37.0-cp310-abi3-win_amd64.whl", "https://files.pythonhosted.org/packages/2d/4f/8f5e5c666de369b3eb8d4db6419425c7bbc7dd1ff8cddad21b0030960772/protobuf-7.37.0-cp310-abi3-win_amd64.whl", "ede61b5c93df06bbb412067ea5b07cd150e1eddafe368a4434186947a4ae4522", 473735),
    ("pyyaml==6.0.4", "pyyaml-6.0.4-cp314-cp314-win_amd64.whl", "https://files.pythonhosted.org/packages/b4/b5/e5cf6ca786f8a5b9bd91e01fe8f2113300bc5628fcfdd3ca02d271970824/pyyaml-6.0.4-cp314-cp314-win_amd64.whl", "1d2f08c122727c86f8303bb1dd45159ca1de1f2d68798e671ec46974e321008e", 157525),
    ("tokenizers==0.23.3", "tokenizers-0.23.3-cp310-abi3-win_amd64.whl", "https://files.pythonhosted.org/packages/d1/6c/24f074c9a0efb98e61b20aafe6b2641922d5db24e447d5d6daffd9e17555/tokenizers-0.23.3-cp310-abi3-win_amd64.whl", "1f0823bb00c5fdc98e487354d54dd55a03848d61a1a0bf29a68c77f24f3b26c3", 2872101),
    ("tqdm==4.70.1", "tqdm-4.70.1-py3-none-any.whl", "https://files.pythonhosted.org/packages/a7/03/921a3d3c75785aca9ebfbfcabfbc3a1be12e2ab5265deb026d55a5a3f83e/tqdm-4.70.1-py3-none-any.whl", "c293e525e6fef9c20e8728fd4612df02a0aa31bb5fe91ecd93e123b1b7bffa73", 80199),
    ("truststore==0.10.5", "truststore-0.10.5-py3-none-any.whl", "https://files.pythonhosted.org/packages/51/e9/3a7820be2bb0fe53b6bc9c3be26d3d1158004e4c3ab953aa6840b955b1e9/truststore-0.10.5-py3-none-any.whl", "9aaaedaefaf06d8b206278cf8b5012bc897f485a874503501e12d776df78951c", 19017),
    ("typing-extensions==4.16.0", "typing_extensions-4.16.0-py3-none-any.whl", "https://files.pythonhosted.org/packages/49/d3/b8441a820a491ddfc024b0b0cf0393375b75ea13866d9c66727e54c2fc80/typing_extensions-4.16.0-py3-none-any.whl", "481caa481374e813c1b176ada14e97f1f67a4539ce9cfeb3f350d78d6370c2e8", 45571),
)
SCRIPT = Path(__file__).resolve()
RUNTIME = SCRIPT.parent.parent / "runtime"
TARGET = RUNTIME / "semantic-pack"
BUNDLED = RUNTIME / "python-win-x64"


class SetupError(Exception):
    def __init__(self, code, endpoint="", detail=""):
        self.code, self.endpoint, self.detail = code, endpoint, detail


def plain(p):
    st = p.lstat()
    if p.is_symlink() or getattr(st, "st_file_attributes", 0) & 0x400:
        raise SetupError("path")
    return p


def run_python(exe, args, timeout, env=None, capture=False):
    flags = getattr(subprocess, "CREATE_NO_WINDOW", 0)
    return subprocess.run(
        [str(exe), "-B", *map(str, args)], env=env,
        stdin=subprocess.DEVNULL, stdout=subprocess.PIPE if capture else subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        timeout=timeout, check=not capture, creationflags=flags
    )


def file_hash(p):
    with p.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def verify_models(pack):
    plain(pack)
    plain(pack / "model")
    for name, (digest, _) in MODELS.items():
        if file_hash(plain(pack / "model" / name)) != digest:
            raise SetupError("integrity")


def validate(pack):
    verify_models(pack)
    for d in ("python", "site"):
        plain(pack / d)
    exe = plain(pack / "python/python.exe")
    try:
        result = run_python(exe, (SCRIPT, "smoke", pack), 120, capture=True)
        if result.returncode == 0 and result.stdout.strip() == b'{"status":"ok"}':
            return
        try:
            phase=json.loads(result.stdout).get("detail")
        except (ValueError, TypeError, AttributeError):
            phase=""
        if phase not in ("numpy_import","onnx_import","tokenizers_import","package_path","e5_session"):
            phase="child_exit"
        raise SetupError("runtime", detail=phase)
    except subprocess.TimeoutExpired as exc:
        raise SetupError("runtime", detail="smoke_timeout") from exc
    except OSError as exc:
        raise SetupError("runtime", detail="pack_python_launch") from exc


class OfficialRedirect(urllib.request.HTTPRedirectHandler):
    def __init__(self, origin_host):
        self.origin_host = origin_host

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        u = urlsplit(newurl)
        host = (u.hostname or "").lower()
        allowed = host == self.origin_host or (self.origin_host == "huggingface.co" and
                   (host.endswith(".hf.co") or host.endswith(".huggingface.co")))
        if u.scheme != "https" or u.username or u.password or u.port not in (443, None) or not allowed:
            raise urllib.error.URLError("unexpected download redirect")
        return super().redirect_request(req, fp, code, msg, headers, newurl)


def open_https(url, *, probe=False, timeout=12):
    # Normal Windows proxy/TLS policy remains active; never bypass certificates.
    u = urlsplit(url)
    host = u.hostname
    if u.scheme != "https" or u.username or u.password or u.port not in (443, None) or host not in {
        "pypi.org", "files.pythonhosted.org", "huggingface.co"
    }:
        raise urllib.error.URLError("invalid download origin")
    req = urllib.request.Request(url, headers={"User-Agent": "GongsaReview-Semantic-Setup",
        "Accept-Encoding": "identity", **({"Range": "bytes=0-0"} if probe else {})})
    return urllib.request.build_opener(OfficialRedirect(host)).open(req, timeout=timeout)


def preflight(reuse_models=False):
    endpoints = ((PIP, "pythonhosted"),)
    if not reuse_models:
        endpoints += ((BASE + "tokenizer.json", "huggingface"), (BASE + "model.onnx", "huggingface"))
    for url, label in endpoints:
        try:
            with open_https(url, probe=label != "pypi") as f:
                if f.status not in (200, 206) or not f.read(1):
                    raise OSError("empty response")
                if label != "pypi" and f.headers.get_content_type() == "text/html":
                    raise OSError("unexpected response")
        except (OSError, http.client.HTTPException, ValueError) as exc:
            raise SetupError("network", label) from exc


def download(url, dst, expected, cap, endpoint):
    try:
        sha = hashlib.sha256()
        received = 0
        limit = time.monotonic() + 1800
        with open_https(url, timeout=45) as src, dst.open("xb") as out:
            if src.status != 200 or src.headers.get_content_type() == "text/html":
                raise OSError("bad download")
            length = src.headers.get("Content-Length", "")
            total = int(length) if length.isascii() and length.isdigit() and len(length) <= 10 else 0
            if total > cap:
                raise OSError("transfer limit")
            last_report = 0
            print(f"ARTCRAFT_SEMANTIC_PROGRESS {endpoint} 0 {total}", file=sys.stderr, flush=True)
            while block := src.read(1024 * 1024):
                received += len(block)
                if received > cap or time.monotonic() > limit:
                    raise OSError("transfer limit")
                sha.update(block)
                out.write(block)
                if received - last_report >= 4 * 1024 * 1024:
                    print(f"ARTCRAFT_SEMANTIC_PROGRESS {endpoint} {received} {total}", file=sys.stderr, flush=True)
                    last_report = received
            print(f"ARTCRAFT_SEMANTIC_PROGRESS {endpoint} {received} {total}", file=sys.stderr, flush=True)
        if not received or sha.hexdigest() != expected:
            raise SetupError("integrity", endpoint)
    except (OSError, http.client.HTTPException, ValueError) as exc:
        raise SetupError("download", endpoint) from exc


def install_wheels(stage, pkg, exe):
    # Every wheel is obtained from its official PyPI release; no custom index,
    # source distribution, arbitrary transitive dependency, or user pip config.
    bootstrap = stage / "pip-26.0.1-py3-none-any.whl"
    download(PIP, bootstrap, PIP_SHA, 4_000_000, "pythonhosted")
    driver = stage / "pip_driver.py"
    driver.write_text(
        "import sys, runpy\n"
        "sys.path.insert(0, sys.argv.pop(1))\n"
        "runpy.run_module('pip', run_name='__main__')\n", encoding="ascii")
    env = {k: v for k, v in os.environ.items() if not k.upper().startswith("PIP_")}
    env["PIP_CONFIG_FILE"] = os.devnull
    wheelhouse = stage / "wheels"
    wheelhouse.mkdir()
    lock = stage / "requirements.txt"
    sources = []
    try:
        for pin, name, url, digest, size in WHEELS:
            download(url, wheelhouse / name, digest, size, "pythonhosted")
            sources.append({"pin":pin, "filename":name, "url":url, "sha256":digest})
        lock.write_text("".join(f"{e['pin']} --hash=sha256:{e['sha256']}\n" for e in sources), encoding="ascii")
        run_python(exe, (driver, bootstrap, "--isolated", "--disable-pip-version-check", "--no-input",
                   "install", "--no-index", "--no-cache-dir", "--only-binary=:all:", "--no-deps",
                   "--require-hashes", "--find-links", wheelhouse, "--target", pkg / "site", "-r", lock), 240, env)
        (pkg / "site-sources.json").write_text(json.dumps(sources, indent=2)+"\n", encoding="utf-8")
    except (OSError, subprocess.SubprocessError, ValueError, TypeError) as exc:
        raise SetupError("packages", "pypi") from exc


def setup():
    plain(RUNTIME)
    plain(BUNDLED)
    if shutil.disk_usage(RUNTIME).free < 1_250_000_000:
        raise SetupError("disk")
    # A runtime-only repair must not download already verified model files again.
    reuse_models = False
    if TARGET.exists():
        try:
            verify_models(TARGET)
            reuse_models = True
        except (OSError, SetupError):
            pass
    preflight(reuse_models)
    print("ARTCRAFT_SEMANTIC_DOWNLOAD_STARTED", file=sys.stderr, flush=True)
    with tempfile.TemporaryDirectory(prefix=".semantic-pack-stage-", dir=RUNTIME) as d:
        stage = Path(d)
        pkg = stage / "pack"
        pkg.mkdir()
        py = pkg / "python"
        if not plain(BUNDLED / "python.exe").stat().st_size or not (BUNDLED / "python314._pth").is_file():
            raise SetupError("missing")
        for root, dirs, files in os.walk(BUNDLED, followlinks=False):
            for name in dirs + files:
                plain(Path(root) / name)
        shutil.copytree(BUNDLED, py, ignore=shutil.ignore_patterns("__pycache__", "*.pyc"))
        pth = py / "python314._pth"
        pth.write_text("python314.zip\n.\n../site\n", encoding="ascii")
        install_wheels(stage, pkg, py / "python.exe")
        model = pkg / "model"
        model.mkdir()
        for name, (digest, cap) in MODELS.items():
            if reuse_models:
                shutil.copyfile(plain(TARGET / "model" / name), model / name)
            else:
                download(BASE + name, model / name, digest, cap, "huggingface")
        # This app retrieves from the publisher and does not mirror the model.
        (model / "SOURCE.txt").write_text(
            f"multilingual-e5-small (MIT, see official model card)\n{MODEL_CARD}\n"
            + "".join(f"{name}: SHA-256 {digest}\n" for name, (digest, _) in MODELS.items()),
            encoding="utf-8")
        validate(pkg)
        backup = None
        if TARGET.exists():
            plain(TARGET)
            backup = RUNTIME / (".semantic-pack-previous-" + uuid.uuid4().hex)
            os.replace(TARGET, backup)
        try:
            os.replace(pkg, TARGET)
        except OSError:
            if backup is not None:
                os.replace(backup, TARGET)
            raise
        if backup is not None:
            # Do not alter the previous pack unless a checked replacement is published.
            shutil.rmtree(backup, ignore_errors=True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("mode", choices=("check", "install", "smoke"))
    parser.add_argument("pack", type=Path, nargs="?")
    args = parser.parse_args()
    if args.mode == "smoke":
        sys.path.insert(0, str(SCRIPT.parent))
        import importlib
        modules=[]
        for name, phase in (("numpy","numpy_import"),("onnxruntime","onnx_import"),("tokenizers","tokenizers_import")):
            try:
                modules.append(importlib.import_module(name))
            except Exception as exc:
                raise SetupError("runtime", detail=phase) from exc
        pack = args.pack.resolve()
        expected = (pack / "site").resolve()
        if not all(Path(m.__file__).resolve().is_relative_to(expected) for m in modules):
            raise SetupError("runtime", detail="package_path")
        try:
            from e5_local import LocalE5
            if LocalE5(pack / "model", 1).embed(["배관 막힘 확인"], queries=True).shape != (1, 384):
                raise ValueError("unexpected shape")
        except Exception as exc:
            raise SetupError("runtime", detail="e5_session") from exc
        print('{"status":"ok"}')
        return
    if os.name != "nt" or sys.version_info[:2] != (3, 14) or sys.maxsize <= 2**32:
        raise SetupError("runtime", detail="platform")
    if args.mode == "check":
        if not TARGET.exists():
            raise SetupError("missing")
        validate(TARGET)
    else:
        import msvcrt
        plain(RUNTIME)
        lock = RUNTIME / ".semantic-pack-install.lock"
        if lock.exists() or lock.is_symlink():
            plain(lock)
        with lock.open("a+b") as held:
            held.seek(0)
            try:
                msvcrt.locking(held.fileno(), msvcrt.LK_NBLCK, 1)
            except OSError as exc:
                raise SetupError("busy") from exc
            try:
                if TARGET.exists():
                    try:
                        validate(TARGET)
                    except (OSError, SetupError):
                        setup()
                else:
                    setup()
            finally:
                held.seek(0)
                msvcrt.locking(held.fileno(), msvcrt.LK_UNLCK, 1)
    print(json.dumps({"status": "ready"}))


if __name__ == "__main__":
    try:
        main()
    except SetupError as exc:
        print(json.dumps({"status": exc.code, "endpoint": exc.endpoint, "detail": exc.detail}))
        raise SystemExit(2)
    except FileNotFoundError:
        print('{"status":"missing"}')
        raise SystemExit(2)
    except (OSError, subprocess.SubprocessError):
        print('{"status":"path"}')
        raise SystemExit(2)

