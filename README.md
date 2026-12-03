# Bazm

O'zbek tilidagi ijtimoiy tarmoq: post, Reels, shaxsiy/guruh chat, kanallar, parolli maxsus kanal, kino kanali.

- `backend/` — server (Starlette + SQLite, Python). Testlar: `cd backend && python -m pytest tests`
- `flutter_app/` — Android ilova (Flutter), TOMO 3.0 ko‘rinishi: qora-oltin, 5 bo‘lim
- `.github/workflows/apk.yml` — GitHub APK'ni o'zi yig'adi

## Kompyutersiz ishga tushirish (faqat telefon)

### 1. Kodni GitHub'ga yuklash (Termux)
```
termux-setup-storage
pkg install -y git unzip
cd ~ && unzip /sdcard/Download/bazm.zip -d bazm && cd bazm
git init -b main && git add . && git commit -m "Bazm"
git remote add origin https://github.com/<login>/bazm.git
git push -u origin main
```
Avval github.com'da bo'sh `bazm` repozitoriyasi oching. Parol o'rniga Personal Access Token
(Settings > Developer settings > Tokens, `repo` va `workflow` ruxsatlari) kiriting.

### 2. APK olish
GitHub > Actions > "Bazm APK" (~10 daqiqa). Tugagach Releases bo'limidan `app-release.apk` ni yuklab, o'rnating.

### 3. Serverni ishga tushirish (Termux)
```
cd ~/bazm/backend && bash termux_start.sh
```
Birinchi marta o'z username'ingizni so'raydi: **shu username bilan birinchi bo'lib ro'yxatdan o'ting**,
shunda siz ilova egasi bo'lasiz (maxsus kanal yarata olasiz). Chiqqan `https://....trycloudflare.com`
manzilni ilovada "Server manzili"ga kiriting.

Eslatma: bepul tunnel manzili har ishga tushirganda o'zgaradi; telefon yoqilgan va Termux ochiq turishi kerak.

## Video
Ilova videoni 8 MB lik bo'laklarga bo'lib yuboradi (bepul Cloudflare tunnel bitta so'rovni 100 MB bilan cheklaydi),
server esa uni 480p ga siqadi (past sifat, lekin kichik hajm). Siqish telefonda sekin bo'lishi mumkin:
o'chirish uchun `export BAZM_TRANSCODE=0`. Video siqilguncha "tayyorlanmoqda" deb ko'rinadi.

## Hozircha yo'q
HLS (video oddiy mp4 sifatida Range bilan oqadi), push-bildirishnoma, Postgres/Redis (SQLite ishlatilgan).
