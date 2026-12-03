# Bazm — holat

## Ishlaydi (backend testlardan o'tgan)
- [x] Ro'yxatdan o'tish / kirish (scrypt parol xeshi, JWT 7 kun, urinishlar cheklovi)
- [x] Post, Reels, like, izoh (video/rasm yuklash)
- [x] Video yuklash, 2 soatlik chegara serverda tekshiriladi, Range bilan oqim
- [x] Real vaqt chat (WebSocket) + xabarlar tarixi
- [x] Shaxsiy chat, guruh, kanal; a'zolik serverda tekshiriladi
- [x] Admin tayinlash (kanal egasi)
- [x] Maxsus parolli kanal: faqat ilova egasi yaratadi, 4 soatlik foydalanuvchiga bog'langan token
- [x] Kino va anime kanali (hamma ko'radi, faqat egasi/adminlar joylaydi)

## Yozilgan, lekin hali sinalmagan
- [ ] Flutter ilova (bu yerda yig'ib bo'lmadi — birinchi APK yig'ishda xato chiqishi mumkin)
- [ ] Termux + Cloudflare tunnel orqali internetga chiqish (telefonda sinab ko'rilmagan)

## Qilinmagan
- [ ] HLS / transkodlash (hozir oddiy mp4)
- [ ] PostgreSQL, Redis (hozir SQLite)
- [ ] Refresh token, push-bildirishnoma, moderatsiya, zaxira nusxa
- [ ] Doimiy (24/7) server: bepul variantlarda ma'lumot saqlanmaydi yoki telefon yoqilgan turishi kerak
