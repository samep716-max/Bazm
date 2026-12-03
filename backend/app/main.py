"""Bazm backend (Starlette + SQLite).

Ishga tushirish:  uvicorn app.main:app --host 0.0.0.0 --port 8000
Majburiy env:     BAZM_SECRET (>=32 belgi, zaif emas), BAZM_OWNER_USERNAME
"""
import asyncio
import hashlib
import hmac
import json
import os
import re
import secrets
import sqlite3
import subprocess
import threading
import time
import uuid
from pathlib import Path

import jwt
from starlette.applications import Starlette
from starlette.concurrency import run_in_threadpool
from starlette.datastructures import UploadFile
from starlette.requests import Request
from starlette.responses import FileResponse, JSONResponse
from starlette.routing import Route, WebSocketRoute
from starlette.websockets import WebSocket, WebSocketDisconnect

MAX_VIDEO_SECONDS = 2 * 60 * 60  # 2 soat
ACCESS_TTL = 7 * 24 * 3600
CHANNEL_TOKEN_TTL = 4 * 3600  # maxsus kanal tokeni: 4 soat
WEAK_WORDS = ("change", "secret", "default", "password", "example", "1234", "qwerty", "bazm")
VIDEO_EXT = {".mp4", ".mov", ".m4v", ".mkv", ".webm"}
IMAGE_EXT = {".jpg", ".jpeg", ".png", ".webp"}
USERNAME_RE = re.compile(r"^[a-z0-9_]{3,24}$")


class Err(Exception):
    def __init__(self, status, msg):
        self.status, self.msg = status, msg


class Settings:
    def __init__(self):
        e = os.environ
        self.secret = e.get("BAZM_SECRET", "")
        self.owner = e.get("BAZM_OWNER_USERNAME", "").strip().lower()
        self.data = Path(e.get("BAZM_DATA", "./data")).resolve()
        self.max_upload = int(e.get("BAZM_MAX_UPLOAD_MB", "2048")) * 1024 * 1024
        self.transcode = e.get("BAZM_TRANSCODE", "1") == "1"  # videoni 480p ga siqish (past sifat mayli)
        low = self.secret.lower()
        if len(self.secret) < 32 or any(w in low for w in WEAK_WORDS):
            raise RuntimeError(
                "BAZM_SECRET zaif yoki yo'q. Yarating: "
                "python3 -c \"import secrets;print(secrets.token_urlsafe(48))\""
            )
        if not USERNAME_RE.match(self.owner):
            raise RuntimeError("BAZM_OWNER_USERNAME to'g'ri emas (a-z, 0-9, _; 3-24 belgi)")


# ---------------------------------------------------------------- DB
SCHEMA = """
CREATE TABLE IF NOT EXISTS users(
 id INTEGER PRIMARY KEY, username TEXT UNIQUE NOT NULL, display_name TEXT NOT NULL,
 pw_hash TEXT NOT NULL, is_owner INTEGER NOT NULL DEFAULT 0, created_at REAL NOT NULL);
CREATE TABLE IF NOT EXISTS chats(
 id INTEGER PRIMARY KEY, type TEXT NOT NULL, title TEXT NOT NULL, owner_id INTEGER,
 special INTEGER NOT NULL DEFAULT 0, pw_hash TEXT, movie INTEGER NOT NULL DEFAULT 0,
 created_at REAL NOT NULL);
CREATE TABLE IF NOT EXISTS members(
 chat_id INTEGER NOT NULL, user_id INTEGER NOT NULL, role TEXT NOT NULL DEFAULT 'member',
 PRIMARY KEY(chat_id, user_id));
CREATE TABLE IF NOT EXISTS media(
 id TEXT PRIMARY KEY, path TEXT NOT NULL, mime TEXT NOT NULL, kind TEXT NOT NULL,
 duration REAL, size INTEGER, owner_id INTEGER, chat_id INTEGER, created_at REAL NOT NULL,
 ready INTEGER NOT NULL DEFAULT 1, attached INTEGER NOT NULL DEFAULT 0);
CREATE TABLE IF NOT EXISTS uploads(
 id TEXT PRIMARY KEY, user_id INTEGER NOT NULL, filename TEXT NOT NULL, size INTEGER NOT NULL, created_at REAL NOT NULL);
CREATE TABLE IF NOT EXISTS posts(
 id INTEGER PRIMARY KEY, user_id INTEGER NOT NULL, kind TEXT NOT NULL, caption TEXT NOT NULL DEFAULT '',
 media_id TEXT, created_at REAL NOT NULL);
CREATE TABLE IF NOT EXISTS likes(post_id INTEGER NOT NULL, user_id INTEGER NOT NULL, PRIMARY KEY(post_id,user_id));
CREATE TABLE IF NOT EXISTS comments(
 id INTEGER PRIMARY KEY, post_id INTEGER NOT NULL, user_id INTEGER NOT NULL, text TEXT NOT NULL, created_at REAL NOT NULL);
CREATE TABLE IF NOT EXISTS messages(
 id INTEGER PRIMARY KEY, chat_id INTEGER NOT NULL, user_id INTEGER NOT NULL, text TEXT NOT NULL DEFAULT '',
 media_id TEXT, created_at REAL NOT NULL);
CREATE INDEX IF NOT EXISTS ix_msg_chat ON messages(chat_id, id);
CREATE INDEX IF NOT EXISTS ix_posts_kind ON posts(kind, id);
CREATE INDEX IF NOT EXISTS ix_comments_post ON comments(post_id, id);
"""


class DB:
    def __init__(self, path):
        self.path = str(path)
        with self._conn() as c:
            c.execute("PRAGMA journal_mode=WAL")
            c.executescript(SCHEMA)

    def _conn(self):
        c = sqlite3.connect(self.path, timeout=30)
        c.row_factory = sqlite3.Row
        return c

    def q(self, sql, args=()):
        c = self._conn()
        try:
            return c.execute(sql, args).fetchall()
        finally:
            c.close()

    def one(self, sql, args=()):
        r = self.q(sql, args)
        return r[0] if r else None

    def x(self, sql, args=()):
        c = self._conn()
        try:
            cur = c.execute(sql, args)
            c.commit()
            return cur.lastrowid
        finally:
            c.close()


# ---------------------------------------------------------------- yordamchilar
def hash_pw(pw):
    salt = os.urandom(16)
    h = hashlib.scrypt(pw.encode(), salt=salt, n=2 ** 14, r=8, p=1, dklen=32)
    return f"scrypt${salt.hex()}${h.hex()}"


def check_pw(pw, stored):
    try:
        _, salt, h = stored.split("$")
        new = hashlib.scrypt(pw.encode(), salt=bytes.fromhex(salt), n=2 ** 14, r=8, p=1, dklen=32)
        return hmac.compare_digest(new.hex(), h)
    except Exception:
        return False


class RateLimit:
    def __init__(self, limit, window):
        self.limit, self.window, self.hits = limit, window, {}

    def _recent(self, key):
        now = time.time()
        lst = [t for t in self.hits.get(key, []) if now - t < self.window]
        self.hits[key] = lst
        return lst

    def blocked(self, key):
        return len(self._recent(key)) >= self.limit

    def fail(self, key):
        self._recent(key).append(time.time())

    def reset(self, key):
        self.hits.pop(key, None)


def make_token(app, typ, uid, ttl, **extra):
    now = int(time.time())
    return jwt.encode({"typ": typ, "sub": str(uid), "iat": now, "exp": now + ttl, **extra},
                      app.state.s.secret, algorithm="HS256")


def read_token(app, token, typ):
    try:
        p = jwt.decode(token or "", app.state.s.secret, algorithms=["HS256"])
    except Exception:
        raise Err(401, "Token yaroqsiz yoki muddati tugagan")
    if p.get("typ") != typ:
        raise Err(401, "Token turi noto'g'ri")
    return p


def user_from_token(app, token):
    p = read_token(app, token, "acc")
    u = app.state.db.one("SELECT * FROM users WHERE id=?", (int(p["sub"]),))
    if not u:
        raise Err(401, "Foydalanuvchi topilmadi")
    return u


def auth(request):
    h = request.headers.get("authorization", "")
    tok = h[7:] if h.lower().startswith("bearer ") else request.query_params.get("t")
    return user_from_token(request.app, tok)


def udict(u):
    return {"id": u["id"], "username": u["username"], "display_name": u["display_name"],
            "is_owner": bool(u["is_owner"])}


def user_by_id(app, uid):
    u = app.state.db.one("SELECT * FROM users WHERE id=?", (uid,))
    return udict(u) if u else {"id": uid, "username": "deleted", "display_name": "O'chirilgan", "is_owner": False}


def jerr(e):
    return JSONResponse({"error": e.msg}, status_code=e.status)


def int_param(request, name, default, lo=1, hi=100):
    try:
        return max(lo, min(hi, int(request.query_params.get(name, default))))
    except ValueError:
        return default


# ---------------------------------------------------------------- ruxsatlar
def get_chat(app, cid):
    c = app.state.db.one("SELECT * FROM chats WHERE id=?", (cid,))
    if not c:
        raise Err(404, "Chat topilmadi")
    return c


def role_of(app, user, chat):
    if user["is_owner"] and (chat["special"] or chat["movie"]):
        return "owner"
    m = app.state.db.one("SELECT role FROM members WHERE chat_id=? AND user_id=?", (chat["id"], user["id"]))
    return m["role"] if m else None


def check_access(app, user, chat, channel_token, write=False):
    role = role_of(app, user, chat)
    staff = role in ("owner", "admin")
    if chat["special"] and not staff:
        p = read_token(app, channel_token, "chan")
        if int(p["sub"]) != user["id"] or int(p.get("cid", -1)) != chat["id"]:
            raise Err(403, "Kanal qulflangan: parolni kiriting")
    if write:
        if chat["type"] in ("direct", "group"):
            if role is None:
                raise Err(403, "Siz bu chat a'zosi emassiz")
        elif not staff:
            raise Err(403, "Bu kanalga faqat egasi va adminlar yozadi")
    else:
        if chat["type"] in ("direct", "group") and role is None:
            raise Err(403, "Siz bu chat a'zosi emassiz")
    return role


def channel_token_of(request):
    return request.headers.get("x-channel-token") or request.query_params.get("ct")


# ---------------------------------------------------------------- media
def probe_duration(path):
    try:
        out = subprocess.run(
            ["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of",
             "default=noprint_wrappers=1:nokey=1", str(path)],
            capture_output=True, text=True, timeout=60)
        return float(out.stdout.strip())
    except Exception:
        return None


async def save_upload(app, user, up, chat_id=None):
    s = app.state.s
    ext = Path(up.filename or "").suffix.lower()
    if ext in VIDEO_EXT:
        kind = "video"
    elif ext in IMAGE_EXT:
        kind = "image"
    else:
        raise Err(400, "Fayl turi ruxsat etilmagan (mp4, mov, mkv, webm, jpg, png, webp)")
    mid = uuid.uuid4().hex
    path = s.data / "uploads" / f"{mid}{ext}"
    limit = s.max_upload if kind == "video" else 20 * 1024 * 1024
    size = 0
    try:
        with open(path, "wb") as f:
            while True:
                chunk = await up.read(1024 * 1024)
                if not chunk:
                    break
                size += len(chunk)
                if size > limit:
                    raise Err(413, f"Fayl juda katta (maks {limit // 1048576} MB)")
                f.write(chunk)
        duration = None
        if kind == "video":
            duration = await run_in_threadpool(probe_duration, path)
            if duration is None:
                raise Err(400, "Videoni o'qib bo'lmadi (ffprobe/ffmpeg kerak yoki fayl buzuq)")
            if duration > MAX_VIDEO_SECONDS:
                raise Err(413, "Video 2 soatdan uzun bo'lmasligi kerak")
    except BaseException:
        path.unlink(missing_ok=True)
        raise
    mime = {"mp4": "video/mp4", "m4v": "video/mp4", "mov": "video/quicktime", "mkv": "video/x-matroska",
            "webm": "video/webm", "jpg": "image/jpeg", "jpeg": "image/jpeg", "png": "image/png",
            "webp": "image/webp"}[ext[1:]]
    app.state.db.x("INSERT INTO media(id,path,mime,kind,duration,size,owner_id,chat_id,created_at,ready,attached) VALUES(?,?,?,?,?,?,?,?,?,1,1)",
                   (mid, str(path), mime, kind, duration, size, user["id"], chat_id, time.time()))
    return mid


def media_dict(app, mid):
    if not mid:
        return None
    m = app.state.db.one("SELECT * FROM media WHERE id=?", (mid,))
    if not m:
        return None
    return {"id": m["id"], "kind": m["kind"], "url": f"/media/{m['id']}", "duration": m["duration"],
            "ready": bool(m["ready"])}


async def read_body(request, user, chat_id=None):
    """JSON yoki multipart (file maydoni) o'qiydi. -> (data, media_id)"""
    ct = request.headers.get("content-type", "")
    if ct.startswith("multipart/"):
        async with request.form() as form:
            data = {k: v for k, v in form.items() if isinstance(v, str)}
            up = form.get("file")
            mid = None
            if isinstance(up, UploadFile) and up.filename:
                mid = await save_upload(request.app, user, up, chat_id)
            return data, mid
    try:
        data = await request.json()
    except Exception:
        data = {}
    return (data if isinstance(data, dict) else {}), None


async def media_get(request):
    try:
        user = auth(request)
        m = request.app.state.db.one("SELECT * FROM media WHERE id=?", (request.path_params["mid"],))
        if not m or not Path(m["path"]).exists():
            raise Err(404, "Topilmadi")
        if not m["ready"]:
            raise Err(409, "Video tayyorlanmoqda, biroz kuting")
        if m["chat_id"]:
            check_access(request.app, user, get_chat(request.app, m["chat_id"]), channel_token_of(request))
        return FileResponse(m["path"], media_type=m["mime"])  # Range qo'llab-quvvatlanadi
    except Err as e:
        return jerr(e)


# ---------------------------------------------------------------- bo'lakli video yuklash
CHUNK_SIZE = 8 * 1024 * 1024      # klient shu o'lchamda bo'laklaydi (tunnel 100 MB chegarasidan ancha kichik)
CHUNK_MAX = 64 * 1024 * 1024


def peek_media(app, user, mid):
    m = app.state.db.one("SELECT * FROM media WHERE id=?", (mid,))
    if not m or m["owner_id"] != user["id"] or m["attached"]:
        raise Err(400, "Media topilmadi yoki allaqachon ishlatilgan")
    return m


def claim_media(app, mid, chat_id=None):
    if chat_id is None:
        app.state.db.x("UPDATE media SET attached=1 WHERE id=?", (mid,))
    else:
        app.state.db.x("UPDATE media SET attached=1, chat_id=? WHERE id=?", (chat_id, mid))


def _transcode(app, mid):
    db = app.state.db
    m = db.one("SELECT * FROM media WHERE id=?", (mid,))
    if not m:
        return
    src = Path(m["path"])
    out = src.with_name(mid + "_lq.mp4")
    try:
        r = subprocess.run(
            ["ffmpeg", "-y", "-loglevel", "error", "-i", str(src), "-vf", "scale=-2:min(480\\,ih)",
             "-c:v", "libx264", "-preset", "veryfast", "-crf", "30", "-c:a", "aac", "-b:a", "64k",
             "-movflags", "+faststart", str(out)], capture_output=True, timeout=6 * 3600)
        if r.returncode == 0 and out.exists() and out.stat().st_size > 0:
            dur = probe_duration(out) or m["duration"]
            db.x("UPDATE media SET path=?, mime='video/mp4', size=?, duration=?, ready=1 WHERE id=?",
                 (str(out), out.stat().st_size, dur, mid))
            src.unlink(missing_ok=True)
            return
    except Exception:
        pass
    out.unlink(missing_ok=True)
    db.x("UPDATE media SET ready=1 WHERE id=?", (mid,))  # siqib bo'lmadi: asl fayl ishlatiladi


def _assemble(files, dest):
    size = 0
    with open(dest, "wb") as out:
        for f in files:
            with open(f, "rb") as src:
                while True:
                    b = src.read(1024 * 1024)
                    if not b:
                        break
                    size += len(b)
                    out.write(b)
    return size


def _upload_row(app, user, uid):
    row = app.state.db.one("SELECT * FROM uploads WHERE id=?", (uid,))
    if not row or row["user_id"] != user["id"]:
        raise Err(404, "Yuklash topilmadi")
    return row


def _drop_upload(app, uid):
    import shutil
    shutil.rmtree(app.state.s.data / "chunks" / uid, ignore_errors=True)
    app.state.db.x("DELETE FROM uploads WHERE id=?", (uid,))


async def upload_init(request):
    app = request.app
    try:
        u = auth(request)
        try:
            d = await request.json()
            size = int(d.get("size", 0))
        except Exception:
            raise Err(400, "So'rov noto'g'ri")
        fn = str(d.get("filename", ""))
        if Path(fn).suffix.lower() not in VIDEO_EXT:
            raise Err(400, "Faqat video (mp4, mov, mkv, webm)")
        if size <= 0 or size > app.state.s.max_upload:
            raise Err(413, f"Fayl juda katta (maks {app.state.s.max_upload // 1048576} MB)")
        uid = uuid.uuid4().hex
        (app.state.s.data / "chunks" / uid).mkdir(parents=True)
        app.state.db.x("INSERT INTO uploads(id,user_id,filename,size,created_at) VALUES(?,?,?,?,?)",
                       (uid, u["id"], fn, size, time.time()))
        return JSONResponse({"upload_id": uid, "chunk_size": CHUNK_SIZE}, status_code=201)
    except Err as e:
        return jerr(e)


async def upload_chunk(request):
    app = request.app
    try:
        u = auth(request)
        uid = request.path_params["uid"]
        row = _upload_row(app, u, uid)
        idx = request.path_params["idx"]
        d = app.state.s.data / "chunks" / uid
        tmp = d / f"{idx:06d}.part"
        n = 0
        try:
            with open(tmp, "wb") as f:
                async for part in request.stream():
                    n += len(part)
                    if n > CHUNK_MAX:
                        raise Err(413, "Bo'lak juda katta")
                    f.write(part)
        except BaseException:
            tmp.unlink(missing_ok=True)
            raise
        done = sum(x.stat().st_size for x in d.iterdir() if x.is_file() and x.suffix != ".part")
        if done + n > row["size"] + CHUNK_MAX:
            tmp.unlink(missing_ok=True)
            raise Err(413, "Yuklangan hajm e'lon qilingandan oshib ketdi")
        os.replace(tmp, d / f"{idx:06d}")
        return JSONResponse({"ok": True, "size": n})
    except Err as e:
        return jerr(e)


async def upload_finish(request):
    app = request.app
    s = app.state.s
    try:
        u = auth(request)
        uid = request.path_params["uid"]
        row = _upload_row(app, u, uid)
        try:
            total = int((await request.json()).get("total_chunks", 0))
        except Exception:
            raise Err(400, "So'rov noto'g'ri")
        d = s.data / "chunks" / uid
        names = sorted(x.name for x in d.iterdir() if x.is_file() and not x.name.endswith(".part"))
        if total <= 0 or names != [f"{i:06d}" for i in range(total)]:
            raise Err(400, "Bo'laklar to'liq emas yoki tartibi noto'g'ri")
        mid = uuid.uuid4().hex
        ext = Path(row["filename"]).suffix.lower()
        dest = s.data / "uploads" / f"{mid}{ext}"
        try:
            size = await run_in_threadpool(_assemble, [d / n for n in names], dest)
            if size > s.max_upload:
                raise Err(413, "Fayl juda katta")
            duration = await run_in_threadpool(probe_duration, dest)
            if duration is None:
                raise Err(400, "Videoni o'qib bo'lmadi (fayl buzuq yoki ffmpeg yo'q)")
            if duration > MAX_VIDEO_SECONDS:
                raise Err(413, "Video 2 soatdan uzun bo'lmasligi kerak")
        except BaseException:
            dest.unlink(missing_ok=True)
            _drop_upload(app, uid)
            raise
        mime = {".mp4": "video/mp4", ".m4v": "video/mp4", ".mov": "video/quicktime",
                ".mkv": "video/x-matroska", ".webm": "video/webm"}[ext]
        app.state.db.x(
            "INSERT INTO media(id,path,mime,kind,duration,size,owner_id,chat_id,created_at,ready,attached) "
            "VALUES(?,?,?,'video',?,?,?,NULL,?,?,0)",
            (mid, str(dest), mime, duration, size, u["id"], time.time(), 0 if s.transcode else 1))
        _drop_upload(app, uid)
        if s.transcode:
            threading.Thread(target=_transcode, args=(app, mid), daemon=True).start()
        return JSONResponse({"media_id": mid, "media": media_dict(app, mid)}, status_code=201)
    except Err as e:
        return jerr(e)


# ---------------------------------------------------------------- auth
async def register(request):
    app = request.app
    try:
        d = await request.json()
        username = str(d.get("username", "")).strip().lower()
        pw = str(d.get("password", ""))
        name = str(d.get("display_name") or username).strip()[:40]
        if not USERNAME_RE.match(username):
            raise Err(400, "Username: 3-24 belgi, faqat a-z, 0-9 va _")
        if len(pw) < 8 or len(pw) > 128:
            raise Err(400, "Parol kamida 8 belgi bo'lsin")
        if app.state.db.one("SELECT 1 FROM users WHERE username=?", (username,)):
            raise Err(409, "Bu username band")
        uid = app.state.db.x(
            "INSERT INTO users(username,display_name,pw_hash,is_owner,created_at) VALUES(?,?,?,?,?)",
            (username, name or username, await run_in_threadpool(hash_pw, pw),
             1 if username == app.state.s.owner else 0, time.time()))
        u = app.state.db.one("SELECT * FROM users WHERE id=?", (uid,))
        return JSONResponse({"token": make_token(app, "acc", uid, ACCESS_TTL), "user": udict(u)}, status_code=201)
    except Err as e:
        return jerr(e)
    except (ValueError, sqlite3.IntegrityError):
        return JSONResponse({"error": "So'rov noto'g'ri"}, status_code=400)


async def login(request):
    app = request.app
    try:
        d = await request.json()
        username = str(d.get("username", "")).strip().lower()
        key = (request.client.host if request.client else "?", username)
        rl = app.state.login_rl
        if rl.blocked(key):
            raise Err(429, "Juda ko'p urinish. 5 daqiqadan keyin qayta urinib ko'ring")
        u = app.state.db.one("SELECT * FROM users WHERE username=?", (username,))
        ok = await run_in_threadpool(check_pw, str(d.get("password", "")),
                                     u["pw_hash"] if u else "scrypt$00$00")
        if not u or not ok:
            rl.fail(key)
            raise Err(401, "Username yoki parol xato")
        rl.reset(key)
        return JSONResponse({"token": make_token(app, "acc", u["id"], ACCESS_TTL), "user": udict(u)})
    except Err as e:
        return jerr(e)
    except ValueError:
        return JSONResponse({"error": "So'rov noto'g'ri"}, status_code=400)


async def me(request):
    try:
        return JSONResponse(udict(auth(request)))
    except Err as e:
        return jerr(e)


async def users_search(request):
    try:
        auth(request)
        q = re.sub(r"[^a-z0-9_]", "", request.query_params.get("q", "").lower())
        if not q:
            return JSONResponse([])
        rows = request.app.state.db.q("SELECT * FROM users WHERE username LIKE ? LIMIT 20", (q + "%",))
        return JSONResponse([udict(r) for r in rows])
    except Err as e:
        return jerr(e)


# ---------------------------------------------------------------- post / reels
def post_dict(app, p, me_id):
    db = app.state.db
    return {
        "id": p["id"], "kind": p["kind"], "caption": p["caption"], "created_at": p["created_at"],
        "user": user_by_id(app, p["user_id"]), "media": media_dict(app, p["media_id"]),
        "likes": db.one("SELECT COUNT(*) n FROM likes WHERE post_id=?", (p["id"],))["n"],
        "liked": bool(db.one("SELECT 1 FROM likes WHERE post_id=? AND user_id=?", (p["id"], me_id))),
        "comments": db.one("SELECT COUNT(*) n FROM comments WHERE post_id=?", (p["id"],))["n"],
    }


async def feed(request):
    try:
        u = auth(request)
        kind = request.query_params.get("kind", "post")
        if kind not in ("post", "reel"):
            raise Err(400, "kind: post yoki reel")
        before = int_param(request, "before", 2 ** 60, 0, 2 ** 62)
        rows = request.app.state.db.q(
            "SELECT * FROM posts WHERE kind=? AND id<? ORDER BY id DESC LIMIT ?",
            (kind, before, int_param(request, "limit", 20)))
        return JSONResponse([post_dict(request.app, r, u["id"]) for r in rows])
    except Err as e:
        return jerr(e)


async def post_create(request):
    app = request.app
    try:
        u = auth(request)
        data, mid = await read_body(request, u)
        claim = None
        if not mid and data.get("media_id"):
            claim = mid = peek_media(app, u, str(data["media_id"]))["id"]
        kind = data.get("kind", "post")
        caption = str(data.get("caption", "")).strip()[:2000]
        if kind not in ("post", "reel"):
            raise Err(400, "kind: post yoki reel")
        m = app.state.db.one("SELECT kind FROM media WHERE id=?", (mid,)) if mid else None
        if kind == "reel" and (not m or m["kind"] != "video"):
            if not claim:
                _drop_media(app, mid)
            raise Err(400, "Reels uchun video kerak")
        if not mid and not caption:
            raise Err(400, "Post bo'sh bo'lmasin")
        if claim:
            claim_media(app, claim)
        pid = app.state.db.x("INSERT INTO posts(user_id,kind,caption,media_id,created_at) VALUES(?,?,?,?,?)",
                             (u["id"], kind, caption, mid, time.time()))
        return JSONResponse(post_dict(app, app.state.db.one("SELECT * FROM posts WHERE id=?", (pid,)), u["id"]),
                            status_code=201)
    except Err as e:
        return jerr(e)


def _drop_media(app, mid):
    if not mid:
        return
    m = app.state.db.one("SELECT path FROM media WHERE id=?", (mid,))
    if m:
        Path(m["path"]).unlink(missing_ok=True)
        app.state.db.x("DELETE FROM media WHERE id=?", (mid,))


async def post_delete(request):
    app = request.app
    try:
        u = auth(request)
        p = app.state.db.one("SELECT * FROM posts WHERE id=?", (int(request.path_params["pid"]),))
        if not p:
            raise Err(404, "Post topilmadi")
        if p["user_id"] != u["id"] and not u["is_owner"]:
            raise Err(403, "Faqat o'z postingizni o'chira olasiz")
        for t in ("likes", "comments"):
            app.state.db.x(f"DELETE FROM {t} WHERE post_id=?", (p["id"],))
        app.state.db.x("DELETE FROM posts WHERE id=?", (p["id"],))
        _drop_media(app, p["media_id"])
        return JSONResponse({"ok": True})
    except Err as e:
        return jerr(e)


async def post_like(request):
    app = request.app
    try:
        u = auth(request)
        pid = int(request.path_params["pid"])
        if not app.state.db.one("SELECT 1 FROM posts WHERE id=?", (pid,)):
            raise Err(404, "Post topilmadi")
        if app.state.db.one("SELECT 1 FROM likes WHERE post_id=? AND user_id=?", (pid, u["id"])):
            app.state.db.x("DELETE FROM likes WHERE post_id=? AND user_id=?", (pid, u["id"]))
        else:
            app.state.db.x("INSERT INTO likes(post_id,user_id) VALUES(?,?)", (pid, u["id"]))
        p = app.state.db.one("SELECT * FROM posts WHERE id=?", (pid,))
        d = post_dict(app, p, u["id"])
        return JSONResponse({"liked": d["liked"], "likes": d["likes"]})
    except Err as e:
        return jerr(e)


async def comments(request):
    app = request.app
    try:
        u = auth(request)
        pid = int(request.path_params["pid"])
        if not app.state.db.one("SELECT 1 FROM posts WHERE id=?", (pid,)):
            raise Err(404, "Post topilmadi")
        if request.method == "POST":
            try:
                d = await request.json()
            except Exception:
                d = {}
            text = str(d.get("text", "")).strip()[:1000]
            if not text:
                raise Err(400, "Izoh bo'sh")
            cid = app.state.db.x("INSERT INTO comments(post_id,user_id,text,created_at) VALUES(?,?,?,?)",
                                 (pid, u["id"], text, time.time()))
            c = app.state.db.one("SELECT * FROM comments WHERE id=?", (cid,))
            return JSONResponse({"id": c["id"], "text": c["text"], "created_at": c["created_at"],
                                 "user": udict(u)}, status_code=201)
        rows = app.state.db.q("SELECT * FROM comments WHERE post_id=? ORDER BY id DESC LIMIT ?",
                              (pid, int_param(request, "limit", 50)))
        return JSONResponse([{"id": c["id"], "text": c["text"], "created_at": c["created_at"],
                              "user": user_by_id(app, c["user_id"])} for c in rows])
    except Err as e:
        return jerr(e)


# ---------------------------------------------------------------- chat
def chat_dict(app, c, user):
    role = role_of(app, user, c)
    title = c["title"]
    if c["type"] == "direct":
        o = app.state.db.one("SELECT user_id FROM members WHERE chat_id=? AND user_id!=?", (c["id"], user["id"]))
        if o:
            title = user_by_id(app, o["user_id"])["display_name"]
    return {"id": c["id"], "type": c["type"], "title": title, "special": bool(c["special"]),
            "movie": bool(c["movie"]), "joined": role is not None, "role": role,
            "members": app.state.db.one("SELECT COUNT(*) n FROM members WHERE chat_id=?", (c["id"],))["n"]}


async def chats_list(request):
    app = request.app
    try:
        u = auth(request)
        rows = app.state.db.q(
            "SELECT * FROM chats WHERE type!='direct' OR id IN (SELECT chat_id FROM members WHERE user_id=?) "
            "ORDER BY movie DESC, special DESC, id DESC", (u["id"],))
        return JSONResponse([chat_dict(app, c, u) for c in rows])
    except Err as e:
        return jerr(e)


async def chat_create(request):
    app = request.app
    try:
        u = auth(request)
        d = await request.json()
        typ = d.get("type")
        title = str(d.get("title", "")).strip()[:60]
        if typ not in ("group", "channel") or not title:
            raise Err(400, "type: group yoki channel, title kerak")
        special = bool(d.get("special"))
        pw_hash = None
        if special:
            if not u["is_owner"]:
                raise Err(403, "Maxsus kanalni faqat ilova egasi yarata oladi")
            typ = "channel"
            pw = str(d.get("password", ""))
            if len(pw) < 8:
                raise Err(400, "Maxsus kanal paroli kamida 8 belgi")
            pw_hash = await run_in_threadpool(hash_pw, pw)
        cid = app.state.db.x("INSERT INTO chats(type,title,owner_id,special,pw_hash,created_at) VALUES(?,?,?,?,?,?)",
                             (typ, title, u["id"], int(special), pw_hash, time.time()))
        app.state.db.x("INSERT INTO members(chat_id,user_id,role) VALUES(?,?,'owner')", (cid, u["id"]))
        return JSONResponse(chat_dict(app, get_chat(app, cid), u), status_code=201)
    except Err as e:
        return jerr(e)
    except ValueError:
        return JSONResponse({"error": "So'rov noto'g'ri"}, status_code=400)


async def chat_direct(request):
    app = request.app
    try:
        u = auth(request)
        d = await request.json()
        other = app.state.db.one("SELECT * FROM users WHERE username=?", (str(d.get("username", "")).lower(),))
        if not other or other["id"] == u["id"]:
            raise Err(404, "Foydalanuvchi topilmadi")
        ex = app.state.db.one(
            "SELECT c.id FROM chats c JOIN members a ON a.chat_id=c.id AND a.user_id=? "
            "JOIN members b ON b.chat_id=c.id AND b.user_id=? WHERE c.type='direct'", (u["id"], other["id"]))
        cid = ex["id"] if ex else app.state.db.x(
            "INSERT INTO chats(type,title,owner_id,created_at) VALUES('direct','',?,?)", (u["id"], time.time()))
        if not ex:
            for uid in (u["id"], other["id"]):
                app.state.db.x("INSERT INTO members(chat_id,user_id,role) VALUES(?,?,'member')", (cid, uid))
        return JSONResponse(chat_dict(app, get_chat(app, cid), u))
    except Err as e:
        return jerr(e)
    except ValueError:
        return JSONResponse({"error": "So'rov noto'g'ri"}, status_code=400)


async def chat_join(request):
    app = request.app
    try:
        u = auth(request)
        c = get_chat(app, int(request.path_params["cid"]))
        if c["type"] == "direct" or c["special"]:
            raise Err(400, "Bu chatga qo'shilib bo'lmaydi")
        app.state.db.x("INSERT OR IGNORE INTO members(chat_id,user_id,role) VALUES(?,?,'member')", (c["id"], u["id"]))
        return JSONResponse(chat_dict(app, c, u))
    except Err as e:
        return jerr(e)


async def chat_unlock(request):
    app = request.app
    try:
        u = auth(request)
        c = get_chat(app, int(request.path_params["cid"]))
        if not c["special"]:
            raise Err(400, "Bu kanal oddiy")
        key = (u["id"], c["id"])
        rl = app.state.unlock_rl
        if rl.blocked(key):
            raise Err(429, "Juda ko'p urinish. Keyinroq urinib ko'ring")
        try:
            d = await request.json()
        except Exception:
            d = {}
        if not await run_in_threadpool(check_pw, str(d.get("password", "")), c["pw_hash"] or ""):
            rl.fail(key)
            raise Err(403, "Parol noto'g'ri")
        rl.reset(key)
        return JSONResponse({"channel_token": make_token(app, "chan", u["id"], CHANNEL_TOKEN_TTL, cid=c["id"]),
                             "expires_in": CHANNEL_TOKEN_TTL})
    except Err as e:
        return jerr(e)


def msg_dict(app, m):
    return {"id": m["id"], "chat_id": m["chat_id"], "text": m["text"], "created_at": m["created_at"],
            "user": user_by_id(app, m["user_id"]), "media": media_dict(app, m["media_id"])}


async def messages(request):
    app = request.app
    try:
        u = auth(request)
        c = get_chat(app, int(request.path_params["cid"]))
        if request.method == "GET":
            check_access(app, u, c, channel_token_of(request))
            before = int_param(request, "before", 2 ** 60, 0, 2 ** 62)
            rows = app.state.db.q("SELECT * FROM messages WHERE chat_id=? AND id<? ORDER BY id DESC LIMIT ?",
                                  (c["id"], before, int_param(request, "limit", 50)))
            return JSONResponse([msg_dict(app, m) for m in reversed(rows)])
        check_access(app, u, c, channel_token_of(request), write=True)
        data, mid = await read_body(request, u, c["id"])
        claim = None
        if not mid and data.get("media_id"):
            claim = mid = peek_media(app, u, str(data["media_id"]))["id"]
        text = str(data.get("text", "")).strip()[:4000]
        if not text and not mid:
            raise Err(400, "Xabar bo'sh")
        if claim:
            claim_media(app, claim, c["id"])
        m = _insert_message(app, c["id"], u["id"], text, mid)
        out = msg_dict(app, m)
        await app.state.hub.send(c["id"], {"type": "message", "message": out})
        return JSONResponse(out, status_code=201)
    except Err as e:
        return jerr(e)


def _insert_message(app, cid, uid, text, mid):
    i = app.state.db.x("INSERT INTO messages(chat_id,user_id,text,media_id,created_at) VALUES(?,?,?,?,?)",
                       (cid, uid, text, mid, time.time()))
    return app.state.db.one("SELECT * FROM messages WHERE id=?", (i,))


async def chat_admins(request):
    app = request.app
    try:
        u = auth(request)
        c = get_chat(app, int(request.path_params["cid"]))
        if c["type"] == "direct":
            raise Err(400, "Direct chatda admin bo'lmaydi")
        if role_of(app, u, c) != "owner":
            raise Err(403, "Admin tayinlash faqat egasi uchun")
        d = await request.json()
        t = app.state.db.one("SELECT * FROM users WHERE username=?", (str(d.get("username", "")).lower(),))
        if not t:
            raise Err(404, "Foydalanuvchi topilmadi")
        if t["id"] == c["owner_id"]:
            raise Err(400, "Egasining huquqini o'zgartirib bo'lmaydi")
        role = "admin" if d.get("admin", True) else "member"
        app.state.db.x("INSERT OR IGNORE INTO members(chat_id,user_id,role) VALUES(?,?,?)", (c["id"], t["id"], role))
        app.state.db.x("UPDATE members SET role=? WHERE chat_id=? AND user_id=?", (role, c["id"], t["id"]))
        return JSONResponse({"ok": True, "username": t["username"], "role": role})
    except Err as e:
        return jerr(e)
    except ValueError:
        return JSONResponse({"error": "So'rov noto'g'ri"}, status_code=400)


class Hub:
    def __init__(self):
        self.rooms = {}

    def add(self, cid, ws):
        self.rooms.setdefault(cid, set()).add(ws)

    def remove(self, cid, ws):
        self.rooms.get(cid, set()).discard(ws)

    async def send(self, cid, payload):
        for ws in list(self.rooms.get(cid, ())):
            try:
                await ws.send_json(payload)
            except Exception:
                self.remove(cid, ws)


async def ws_chat(ws: WebSocket):
    app = ws.app
    try:
        cid = int(ws.path_params["cid"])
        u = user_from_token(app, ws.query_params.get("t"))
        c = get_chat(app, cid)
        check_access(app, u, c, ws.query_params.get("ct"))
    except (Err, ValueError):
        await ws.close(code=4403)
        return
    await ws.accept()
    app.state.hub.add(cid, ws)
    try:
        while True:
            raw = await ws.receive_text()
            try:
                text = str(json.loads(raw).get("text", "")).strip()[:4000]
            except Exception:
                continue
            if not text:
                continue
            try:
                check_access(app, u, get_chat(app, cid), ws.query_params.get("ct"), write=True)
            except Err as e:
                await ws.send_json({"type": "error", "error": e.msg})
                continue
            m = _insert_message(app, cid, u["id"], text, None)
            await app.state.hub.send(cid, {"type": "message", "message": msg_dict(app, m)})
    except WebSocketDisconnect:
        pass
    finally:
        app.state.hub.remove(cid, ws)


async def health(request):
    return JSONResponse({"app": "Bazm", "status": "ok"})


# ---------------------------------------------------------------- app
def create_app():
    s = Settings()
    (s.data / "uploads").mkdir(parents=True, exist_ok=True)
    db = DB(s.data / "bazm.db")
    if not db.one("SELECT 1 FROM chats WHERE movie=1"):
        db.x("INSERT INTO chats(type,title,movie,created_at) VALUES('channel','Kino va anime',1,?)", (time.time(),))
    routes = [
        Route("/", health),
        Route("/health", health),
        Route("/auth/register", register, methods=["POST"]),
        Route("/auth/login", login, methods=["POST"]),
        Route("/me", me),
        Route("/users/search", users_search),
        Route("/feed", feed),
        Route("/posts", post_create, methods=["POST"]),
        Route("/posts/{pid:int}", post_delete, methods=["DELETE"]),
        Route("/posts/{pid:int}/like", post_like, methods=["POST"]),
        Route("/posts/{pid:int}/comments", comments, methods=["GET", "POST"]),
        Route("/chats", chats_list, methods=["GET"]),
        Route("/chats", chat_create, methods=["POST"]),
        Route("/chats/direct", chat_direct, methods=["POST"]),
        Route("/chats/{cid:int}/join", chat_join, methods=["POST"]),
        Route("/chats/{cid:int}/unlock", chat_unlock, methods=["POST"]),
        Route("/chats/{cid:int}/admins", chat_admins, methods=["POST"]),
        Route("/chats/{cid:int}/messages", messages, methods=["GET", "POST"]),
        Route("/uploads", upload_init, methods=["POST"]),
        Route("/uploads/{uid}/{idx:int}", upload_chunk, methods=["PUT"]),
        Route("/uploads/{uid}/finish", upload_finish, methods=["POST"]),
        Route("/media/{mid}", media_get),
        WebSocketRoute("/ws/chats/{cid:int}", ws_chat),
    ]
    app = Starlette(routes=routes)
    app.state.s, app.state.db, app.state.hub = s, db, Hub()
    app.state.login_rl = RateLimit(5, 300)
    app.state.unlock_rl = RateLimit(5, 600)
    return app


app = create_app()  # BAZM_SECRET bo'lmasa aniq xato beradi
