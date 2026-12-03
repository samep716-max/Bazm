import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../api.dart';

/// bazm rang gradienti (binafsha -> pushti -> to'q sariq)
const kBazmGradient = LinearGradient(
  colors: [Color(0xFF7C3AED), Color(0xFFDB2777), Color(0xFFF59E0B)],
  begin: Alignment.topRight,
  end: Alignment.bottomLeft,
);

String? _avatarPath(Map<String, dynamic>? u) {
  if (u == null) return null;
  final a = u['avatar'] ?? u['avatar_url'];
  if (a is String && a.isNotEmpty) return a;
  if (a is Map && a['url'] is String) return a['url'] as String;
  return null;
}

/// Foydalanuvchi rasmi. Rasm yo'q bo'lsa ismning bosh harfi rangli doirada chiqadi.
class Avatar extends StatelessWidget {
  final Map<String, dynamic>? user;
  final double size;
  const Avatar({super.key, this.user, this.size = 36});

  Widget _fallback() {
    final name =
        '${user?['display_name'] ?? user?['username'] ?? '?'}'.trim();
    final letter = name.isEmpty
        ? '?'
        : String.fromCharCode(name.runes.first).toUpperCase();
    final seed = '${user?['username'] ?? name}'.hashCode.abs();
    final color =
        HSLColor.fromAHSL(1, (seed % 360).toDouble(), 0.55, 0.45).toColor();
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(shape: BoxShape.circle, color: color),
      child: Text(letter,
          style: TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.bold,
              fontSize: size * 0.42)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final path = _avatarPath(user);
    if (path == null) return _fallback();
    return ClipOval(
      child: Image.network(
        Api.i.mediaUrl(path),
        headers: Api.i.headers(json: false),
        width: size,
        height: size,
        fit: BoxFit.cover,
        cacheWidth: (size * 3).round(),
        errorBuilder: (_, __, ___) => _fallback(),
      ),
    );
  }
}

/// Rasm tanlash tugmasi (ro'yxatdan o'tish va profil uchun).
///
/// Ro'yxatdan o'tishda:
///   AvatarPicker(size: 96, onPicked: (f) async => _avatarPath = f.path)
///   ... keyin Api.i.register(u, p, name, avatarPath: _avatarPath)
///
/// Profilda (darhol serverga yuklaydi):
///   AvatarPicker(user: Api.i.user, size: 96,
///       onPicked: (f) async { await Api.i.uploadAvatar(f.path); setState(() {}); })
class AvatarPicker extends StatefulWidget {
  final Map<String, dynamic>? user;
  final double size;
  final Future<void> Function(XFile file) onPicked;
  const AvatarPicker(
      {super.key, this.user, this.size = 96, required this.onPicked});
  @override
  State<AvatarPicker> createState() => _AvatarPickerState();
}

class _AvatarPickerState extends State<AvatarPicker> {
  XFile? _local;
  bool _busy = false;

  Future<void> _pick() async {
    if (_busy) return;
    final f = await ImagePicker().pickImage(
        source: ImageSource.gallery, maxWidth: 800, imageQuality: 85);
    if (f == null) return;
    final old = _local;
    setState(() {
      _local = f;
      _busy = true;
    });
    try {
      await widget.onPicked(f);
    } on ApiError catch (e) {
      if (mounted) {
        setState(() => _local = old);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    final bg = Theme.of(context).scaffoldBackgroundColor;
    final Widget face = _local != null
        ? ClipOval(
            child: Image.file(File(_local!.path),
                width: s, height: s, fit: BoxFit.cover))
        : Avatar(user: widget.user ?? Api.i.user, size: s);
    return GestureDetector(
      onTap: _pick,
      child: SizedBox(
        width: s + 10,
        height: s + 10,
        child: Stack(alignment: Alignment.center, children: [
          Container(
            padding: const EdgeInsets.all(3),
            decoration: const BoxDecoration(
                shape: BoxShape.circle, gradient: kBazmGradient),
            child: Container(
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(shape: BoxShape.circle, color: bg),
              child: face,
            ),
          ),
          if (_busy)
            const SizedBox(
                width: 28,
                height: 28,
                child: CircularProgressIndicator(strokeWidth: 3)),
          Positioned(
            right: 0,
            bottom: 0,
            child: Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: kBazmGradient,
                  border: Border.all(color: bg, width: 2)),
              child: const Icon(Icons.camera_alt_rounded,
                  size: 15, color: Colors.white),
            ),
          ),
        ]),
      ),
    );
  }
}
