import os, subprocess, sys, tempfile, time
import pytest

os.environ["BAZM_SECRET"] = "k3J9xQ2mV7pL0aZ8wR5tY1uN6bC4dF3gH9sE2oI7yT0"
os.environ["BAZM_OWNER_USERNAME"] = "egasi"
os.environ["BAZM_DATA"] = tempfile.mkdtemp()
sys.path.insert(0, os.path.dirname(os.path.dirname(__file__)))

from starlette.testclient import TestClient
from app.main import create_app, Settings


@pytest.fixture(scope="module")
def c():
    with TestClient(create_app()) as cl:
        yield cl


def reg(c, name, pw="parol12345"):
    r = c.post("/auth/register", json={"username": name, "password": pw})
    assert r.status_code == 201, r.text
    return {"Authorization": "Bearer " + r.json()["token"]}, r.json()["user"]


def mkvideo(path, seconds):
    subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-f", "lavfi", "-i", f"color=c=black:s=64x64:d={seconds}",
                    "-r", "5", str(path)], check=True)


def test_weak_secret_rejected(monkeypatch):
    monkeypatch.setenv("BAZM_SECRET", "change-me-please-change-me-please-123")
    with pytest.raises(RuntimeError):
        Settings()
    monkeypatch.setenv("BAZM_SECRET", "short")
    with pytest.raises(RuntimeError):
        Settings()


def test_auth_and_ratelimit(c):
    h, u = reg(c, "ali")
    assert c.get("/me", headers=h).json()["username"] == "ali"
    assert c.post("/auth/register", json={"username": "ali", "password": "parol12345"}).status_code == 409
    assert c.post("/auth/register", json={"username": "x", "password": "parol12345"}).status_code == 400
    assert c.post("/auth/register", json={"username": "valid1", "password": "123"}).status_code == 400
    assert c.get("/me").status_code == 401
    assert c.get("/me", headers={"Authorization": "Bearer abc"}).status_code == 401
    for _ in range(5):
        assert c.post("/auth/login", json={"username": "ali", "password": "xato"}).status_code == 401
    assert c.post("/auth/login", json={"username": "ali", "password": "parol12345"}).status_code == 429


def test_posts_likes_comments(c, tmp_path):
    h, _ = reg(c, "vali")
    r = c.post("/posts", json={"caption": "salom"}, headers=h)
    assert r.status_code == 201
    pid = r.json()["id"]
    assert c.post(f"/posts/{pid}/like", headers=h).json() == {"liked": True, "likes": 1}
    assert c.post(f"/posts/{pid}/like", headers=h).json() == {"liked": False, "likes": 0}
    assert c.post(f"/posts/{pid}/comments", json={"text": "zo'r"}, headers=h).status_code == 201
    assert len(c.get(f"/posts/{pid}/comments", headers=h).json()) == 1
    assert c.get("/feed?kind=post", headers=h).json()[0]["comments"] == 1
    # reel video bo'lmasa rad
    assert c.post("/posts", data={"kind": "reel", "caption": "x"}, headers=h).status_code == 400
    # reel video bilan
    v = tmp_path / "a.mp4"
    mkvideo(v, 2)
    with open(v, "rb") as f:
        r = c.post("/posts", data={"kind": "reel", "caption": "r"}, files={"file": ("a.mp4", f, "video/mp4")}, headers=h)
    assert r.status_code == 201, r.text
    m = r.json()["media"]
    assert 1.5 < m["duration"] < 2.5
    assert c.get(m["url"]).status_code == 401
    assert c.get(m["url"], headers=h).status_code == 200
    rg = c.get(m["url"], headers={**h, "Range": "bytes=0-99"})
    assert rg.status_code == 206 and len(rg.content) == 100
    # boshqa birov o'chira olmaydi
    h2, _ = reg(c, "soli")
    assert c.delete(f"/posts/{r.json()['id']}", headers=h2).status_code == 403
    assert c.delete(f"/posts/{r.json()['id']}", headers=h).status_code == 200


def test_video_limit_2h_and_bad_files(c, tmp_path, monkeypatch):
    h, _ = reg(c, "long1")
    import app.main as mm
    # 2 soatdan uzun videoni ffprobe natijasini almashtirib sinaymiz (haqiqiy 2 soatlik fayl yaratish og'ir)
    v = tmp_path / "b.mp4"
    mkvideo(v, 1)
    monkeypatch.setattr(mm, "probe_duration", lambda p: 7201.0)
    with open(v, "rb") as f:
        r = c.post("/posts", data={"kind": "reel"}, files={"file": ("b.mp4", f, "video/mp4")}, headers=h)
    assert r.status_code == 413
    monkeypatch.setattr(mm, "probe_duration", lambda p: 7200.0)
    with open(v, "rb") as f:
        r = c.post("/posts", data={"kind": "reel"}, files={"file": ("b.mp4", f, "video/mp4")}, headers=h)
    assert r.status_code == 201
    # ruxsat etilmagan kengaytma
    r = c.post("/posts", data={"kind": "post"}, files={"file": ("x.exe", b"MZ", "application/octet-stream")}, headers=h)
    assert r.status_code == 400
    # buzuq video
    monkeypatch.undo()
    r = c.post("/posts", data={"kind": "reel"}, files={"file": ("x.mp4", b"not a video", "video/mp4")}, headers=h)
    assert r.status_code == 400
    left = list((mm.Path(os.environ["BAZM_DATA"]) / "uploads").iterdir())
    # rad etilgan fayllar diskda qolmasligi kerak
    assert all(not p.name.startswith("x") for p in left)


def test_groups_channels_roles(c):
    ha, a = reg(c, "ega1")
    hb, b = reg(c, "oddiy1")
    g = c.post("/chats", json={"type": "group", "title": "Guruh"}, headers=ha).json()
    # a'zo bo'lmagan o'qiy/yoza olmaydi
    assert c.get(f"/chats/{g['id']}/messages", headers=hb).status_code == 403
    assert c.post(f"/chats/{g['id']}/messages", json={"text": "hi"}, headers=hb).status_code == 403
    assert c.post(f"/chats/{g['id']}/join", headers=hb).status_code == 200
    assert c.post(f"/chats/{g['id']}/messages", json={"text": "hi"}, headers=hb).status_code == 201
    # kanalga faqat ega/admin yozadi
    ch = c.post("/chats", json={"type": "channel", "title": "Kanal"}, headers=ha).json()
    c.post(f"/chats/{ch['id']}/join", headers=hb)
    assert c.post(f"/chats/{ch['id']}/messages", json={"text": "x"}, headers=hb).status_code == 403
    # admin tayinlash: oddiy a'zo qila olmaydi
    assert c.post(f"/chats/{ch['id']}/admins", json={"username": "oddiy1"}, headers=hb).status_code == 403
    assert c.post(f"/chats/{ch['id']}/admins", json={"username": "oddiy1"}, headers=ha).status_code == 200
    assert c.post(f"/chats/{ch['id']}/messages", json={"text": "x"}, headers=hb).status_code == 201
    # egasini tushirib bo'lmaydi
    assert c.post(f"/chats/{ch['id']}/admins", json={"username": "ega1", "admin": False}, headers=ha).status_code == 400


def test_direct_chat(c):
    ha, _ = reg(c, "dir1")
    hb, _ = reg(c, "dir2")
    hc, _ = reg(c, "dir3")
    d = c.post("/chats/direct", json={"username": "dir2"}, headers=ha).json()
    assert c.post("/chats/direct", json={"username": "dir1"}, headers=hb).json()["id"] == d["id"]
    assert c.post(f"/chats/{d['id']}/messages", json={"text": "salom"}, headers=ha).status_code == 201
    assert c.get(f"/chats/{d['id']}/messages", headers=hb).json()[0]["text"] == "salom"
    assert c.get(f"/chats/{d['id']}/messages", headers=hc).status_code == 403
    assert all(x["id"] != d["id"] for x in c.get("/chats", headers=hc).json())
    assert c.post(f"/chats/{d['id']}/join", headers=hc).status_code == 400


def test_special_channel(c, tmp_path):
    ho, o = reg(c, "egasi")
    assert o["is_owner"]
    hu, _ = reg(c, "mehmon1")
    body = {"type": "channel", "title": "Maxfiy", "special": True, "password": "maxfiyparol1"}
    assert c.post("/chats", json=body, headers=hu).status_code == 403  # faqat ilova egasi
    assert c.post("/chats", json={**body, "password": "123"}, headers=ho).status_code == 400
    ch = c.post("/chats", json=body, headers=ho).json()
    assert ch["special"]
    # token yo'q -> qulflangan
    assert c.get(f"/chats/{ch['id']}/messages", headers=hu).status_code == 401
    assert c.post(f"/chats/{ch['id']}/unlock", json={"password": "xato"}, headers=hu).status_code == 403
    t = c.post(f"/chats/{ch['id']}/unlock", json={"password": "maxfiyparol1"}, headers=hu).json()
    assert t["expires_in"] == 4 * 3600
    ct = {"X-Channel-Token": t["channel_token"]}
    assert c.get(f"/chats/{ch['id']}/messages", headers={**hu, **ct}).status_code == 200
    # oddiy foydalanuvchi yoza olmaydi
    assert c.post(f"/chats/{ch['id']}/messages", json={"text": "x"}, headers={**hu, **ct}).status_code == 403
    # token boshqa foydalanuvchiga ishlamaydi
    hz, _ = reg(c, "mehmon2")
    assert c.get(f"/chats/{ch['id']}/messages", headers={**hz, **ct}).status_code == 403
    # token boshqa kanalga ishlamaydi
    ch2 = c.post("/chats", json={**body, "title": "Boshqa"}, headers=ho).json()
    assert c.get(f"/chats/{ch2['id']}/messages", headers={**hu, **ct}).status_code == 403
    # egasi video joylaydi, media faqat token bilan ochiladi
    v = tmp_path / "c.mp4"
    mkvideo(v, 1)
    with open(v, "rb") as f:
        r = c.post(f"/chats/{ch['id']}/messages", data={"text": "kino"}, files={"file": ("c.mp4", f, "video/mp4")}, headers=ho)
    assert r.status_code == 201, r.text
    url = r.json()["media"]["url"]
    assert c.get(url, headers=hu).status_code == 401
    assert c.get(url, headers={**hu, **ct}).status_code == 200
    assert c.get(url + "?ct=" + t["channel_token"], headers=hu).status_code == 200
    # parol bruteforce cheklovi
    for _ in range(5):
        c.post(f"/chats/{ch2['id']}/unlock", json={"password": "xato"}, headers=hz)
    assert c.post(f"/chats/{ch2['id']}/unlock", json={"password": "maxfiyparol1"}, headers=hz).status_code == 429


def test_movie_channel_public_read_owner_write(c):
    hu, _ = reg(c, "tomosha1")
    movie = [x for x in c.get("/chats", headers=hu).json() if x["movie"]][0]
    assert c.get(f"/chats/{movie['id']}/messages", headers=hu).status_code == 200
    assert c.post(f"/chats/{movie['id']}/messages", json={"text": "x"}, headers=hu).status_code == 403


def test_websocket(c):
    ha, a = reg(c, "ws1")
    hb, b = reg(c, "ws2")
    g = c.post("/chats", json={"type": "group", "title": "WS"}, headers=ha).json()
    c.post(f"/chats/{g['id']}/join", headers=hb)
    ta, tb = ha["Authorization"][7:], hb["Authorization"][7:]
    with c.websocket_connect(f"/ws/chats/{g['id']}?t={ta}") as w1, \
         c.websocket_connect(f"/ws/chats/{g['id']}?t={tb}") as w2:
        w1.send_text('{"text":"real vaqt"}')
        assert w1.receive_json()["message"]["text"] == "real vaqt"
        assert w2.receive_json()["message"]["user"]["username"] == "ws1"
        c.post(f"/chats/{g['id']}/messages", json={"text": "rest"}, headers=hb)  # REST ham tarqatadi
        assert w1.receive_json()["message"]["text"] == "rest"
    # a'zo emas / tokensiz ulanib bo'lmaydi
    hz, _ = reg(c, "ws3")
    from starlette.websockets import WebSocketDisconnect
    with pytest.raises(WebSocketDisconnect):
        with c.websocket_connect(f"/ws/chats/{g['id']}?t={hz['Authorization'][7:]}"):
            pass
    with pytest.raises(WebSocketDisconnect):
        with c.websocket_connect(f"/ws/chats/{g['id']}"):
            pass


# ---------------------------------------------------------------- bo'lakli yuklash va siqish
def chunked(c, h, path, parts=4, filename=None):
    data = open(path, "rb").read()
    chunk = max(1, -(-len(data) // parts))
    r = c.post("/uploads", json={"filename": filename or path.name, "size": len(data)}, headers=h)
    assert r.status_code == 201, r.text
    uid = r.json()["upload_id"]
    parts = [data[i:i + chunk] for i in range(0, len(data), chunk)]
    for i, p in enumerate(parts):
        assert c.put(f"/uploads/{uid}/{i}", content=p, headers=h).status_code == 200
    return uid, len(parts), data


def wait_ready(c, h, url, tries=100):
    for _ in range(tries):
        r = c.get(url, headers=h)
        if r.status_code != 409:
            return r
        time.sleep(0.2)
    raise AssertionError("video tayyor bo'lmadi")


def test_chunked_upload_transcode_and_reel(c, tmp_path):
    h, _ = reg(c, "chunk1")
    v = tmp_path / "big.mp4"
    subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-f", "lavfi", "-i", "testsrc=s=1280x720:d=2:r=10",
                    "-pix_fmt", "yuv420p", str(v)], check=True)
    uid, n, data = chunked(c, h, v)
    assert n > 1  # haqiqatan bir necha bo'lak
    r = c.post(f"/uploads/{uid}/finish", json={"total_chunks": n}, headers=h)
    assert r.status_code == 201, r.text
    mid = r.json()["media_id"]
    # boshqa foydalanuvchi bu mediani post qila olmaydi
    h2, _ = reg(c, "chunk2")
    assert c.post("/posts", json={"kind": "reel", "media_id": mid}, headers=h2).status_code == 400
    post = c.post("/posts", json={"kind": "reel", "caption": "bo'lakli", "media_id": mid}, headers=h)
    assert post.status_code == 201, post.text
    url = post.json()["media"]["url"]
    res = wait_ready(c, h, url)
    assert res.status_code == 200
    # siqilgan: 480p, asl 720p edi, hajm kichik
    out = tmp_path / "out.mp4"
    out.write_bytes(res.content)
    h_px = subprocess.run(["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries", "stream=height",
                           "-of", "csv=p=0", str(out)], capture_output=True, text=True).stdout.strip()
    assert h_px == "480", h_px
    assert len(res.content) < len(data)
    # bitta media ikki marta ishlatilmaydi
    assert c.post("/posts", json={"kind": "reel", "media_id": mid}, headers=h).status_code == 400
    feed = c.get("/feed?kind=reel", headers=h).json()
    assert feed[0]["media"]["ready"] is True


def test_chunked_errors(c, tmp_path, monkeypatch):
    import app.main as mm
    h, _ = reg(c, "chunk3")
    v = tmp_path / "s.mp4"
    mkvideo(v, 1)
    # kengaytma
    assert c.post("/uploads", json={"filename": "x.exe", "size": 10}, headers=h).status_code == 400
    assert c.post("/uploads", json={"filename": "x.mp4", "size": 0}, headers=h).status_code == 413
    # yetishmayotgan bo'lak
    uid, n, _ = chunked(c, h, v, parts=5)
    assert n >= 3
    assert c.post(f"/uploads/{uid}/finish", json={"total_chunks": n + 1}, headers=h).status_code == 400
    # boshqa birovning yuklashiga tegib bo'lmaydi
    h2, _ = reg(c, "chunk4")
    assert c.put(f"/uploads/{uid}/0", content=b"x", headers=h2).status_code == 404
    assert c.post(f"/uploads/{uid}/finish", json={"total_chunks": n}, headers=h2).status_code == 404
    # 2 soatdan uzun
    monkeypatch.setattr(mm, "probe_duration", lambda p: 7201.0)
    assert c.post(f"/uploads/{uid}/finish", json={"total_chunks": n}, headers=h).status_code == 413
    # rad etilgach bo'laklar va fayl diskda qolmaydi
    assert not (mm.Path(os.environ["BAZM_DATA"]) / "chunks" / uid).exists()
    # buzuq video
    monkeypatch.undo()
    bad = tmp_path / "bad.mp4"
    bad.write_bytes(b"x" * 5000)
    uid, n, _ = chunked(c, h, bad, parts=3)
    assert c.post(f"/uploads/{uid}/finish", json={"total_chunks": n}, headers=h).status_code == 400


def test_chunked_into_special_channel(c, tmp_path):
    ho, _ = reg(c, "egasi2") if False else (None, None)
    # egasi allaqachon ro'yxatdan o'tgan: kirish
    r = c.post("/auth/login", json={"username": "egasi", "password": "parol12345"})
    ho = {"Authorization": "Bearer " + r.json()["token"]}
    hu, _ = reg(c, "chunk5")
    ch = c.post("/chats", json={"type": "channel", "title": "Kino2", "special": True, "password": "maxfiyparol2"},
                headers=ho).json()
    v = tmp_path / "k.mp4"
    mkvideo(v, 1)
    uid, n, _ = chunked(c, ho, v, parts=3)
    mid = c.post(f"/uploads/{uid}/finish", json={"total_chunks": n}, headers=ho).json()["media_id"]
    # oddiy foydalanuvchi maxsus kanalga yoza olmaydi (media bo'lsa ham)
    assert c.post(f"/chats/{ch['id']}/messages", json={"media_id": mid}, headers=hu).status_code in (400, 401, 403)
    m = c.post(f"/chats/{ch['id']}/messages", json={"text": "film", "media_id": mid}, headers=ho)
    assert m.status_code == 201, m.text
    url = m.json()["media"]["url"]
    tk = c.post(f"/chats/{ch['id']}/unlock", json={"password": "maxfiyparol2"}, headers=hu).json()["channel_token"]
    assert wait_ready(c, {**hu, "X-Channel-Token": tk}, url).status_code == 200
    assert c.get(url, headers=hu).status_code in (401, 409)  # tokensiz ochilmaydi
