#!/data/data/com.termux/files/usr/bin/bash
# Bazm serverini Termux'da ishga tushiradi va internetga ochadi (Cloudflare tunnel, bepul).
set -e
cd "$(dirname "$0")"
pkg update -y
pkg install -y python ffmpeg cloudflared
pip install -r requirements.txt
ENVF="$HOME/.bazm_env"
if [ ! -f "$ENVF" ]; then
  read -r -p "Siz (ilova egasi) tanlagan username (a-z, 0-9, _): " OWNER
  SECRET=$(python -c "import secrets;print(secrets.token_urlsafe(48))")
  ( umask 077; printf 'export BAZM_SECRET=%s\nexport BAZM_OWNER_USERNAME=%s\nexport BAZM_DATA=%s\n' \
      "$SECRET" "$OWNER" "$HOME/bazm-data" > "$ENVF" )
  echo "Maxfiy kalit yaratildi va $ENVF ga saqlandi (hech kimga bermang)."
fi
. "$ENVF"
termux-wake-lock 2>/dev/null || true
python -m uvicorn app.main:app --host 127.0.0.1 --port 8000 &
sleep 3
echo "Pastda https://....trycloudflare.com manzili chiqadi: shuni ilovaga 'Server manzili' qilib kiriting."
cloudflared tunnel --url http://127.0.0.1:8000
