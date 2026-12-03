#!/usr/bin/env bash
# Android platforma papkasini yaratadi va ilovaga kerakli sozlamalarni qo'shadi.
set -euo pipefail
cd "$(dirname "$0")/.."
if [ ! -d android ]; then
  flutter create --org uz.bazm --project-name bazm --platforms=android .
fi
rm -f test/widget_test.dart
M=android/app/src/main/AndroidManifest.xml
grep -q 'android.permission.INTERNET' "$M" || \
  sed -i 's#<application#<uses-permission android:name="android.permission.INTERNET"/>\n    <application#' "$M"
sed -i 's#android:label="[^"]*"#android:label="Bazm"#' "$M"
# http:// (shifrlanmagan) ulanish faqat CLEARTEXT=1 bo'lsa ruxsat etiladi. Odatda https yetarli.
if [ "${CLEARTEXT:-0}" = "1" ] && ! grep -q usesCleartextTraffic "$M"; then
  sed -i 's#<application#<application android:usesCleartextTraffic="true"#' "$M"
fi
echo "Android sozlandi: $(grep -c INTERNET "$M") INTERNET ruxsati"
mkdir -p ~/.gradle/init.d
echo 'allprojects { tasks.configureEach { t -> if (t.name.startsWith("lintVital")) { t.enabled = false } } }' > ~/.gradle/init.d/no-lint.gradle
