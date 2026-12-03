import 'dart:io';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import '../api.dart';

/// Video uzunligi chegarasi (kino/Reels/post/chat uchun).
const kMaxVideo = Duration(minutes: 25);

/// Telefondagi videoning uzunligi. O'qib bo'lmasa null (server baribir tekshiradi).
Future<Duration?> localVideoDuration(String path) async {
  final c = VideoPlayerController.file(File(path));
  try {
    await c.initialize();
    return c.value.duration;
  } catch (_) {
    return null;
  } finally {
    await c.dispose();
  }
}

/// Rasm yoki videoni ko'rsatadi. media = serverdan kelgan {id, kind, url, duration}.
class MediaView extends StatelessWidget {
  final Map<String, dynamic> media;
  final int? chatId;
  final bool autoplay;
  final bool fill;
  const MediaView(
      {super.key,
      required this.media,
      this.chatId,
      this.autoplay = false,
      this.fill = false});

  @override
  Widget build(BuildContext context) {
    if (media['ready'] == false) {
      return const SizedBox(
          height: 120,
          child: Center(
              child: Text('Video tayyorlanmoqda... birozdan keyin qayta oching')));
    }
    final url = Api.i.mediaUrl(media['url'] as String);
    final h = Api.i.headers(chatId: chatId, json: false);
    if (media['kind'] == 'video') {
      return VideoBox(url: url, headers: h, autoplay: autoplay, fill: fill);
    }
    return Image.network(url,
        headers: h,
        fit: fill ? BoxFit.contain : BoxFit.cover,
        loadingBuilder: (_, child, p) => p == null
            ? child
            : const SizedBox(
                height: 160, child: Center(child: CircularProgressIndicator())),
        errorBuilder: (_, __, ___) => const Padding(
            padding: EdgeInsets.all(24), child: Icon(Icons.broken_image)));
  }
}

/// Video pleyer. Sahifadan chiqilganda (tab almashganda, boshqa ekran ochilganda,
/// ilova fonga o'tganda) video avtomatik to'xtaydi, shuning uchun ovoz qolib ketmaydi.
class VideoBox extends StatefulWidget {
  final String url;
  final Map<String, String> headers;
  final bool autoplay;
  final bool fill;
  const VideoBox(
      {super.key,
      required this.url,
      required this.headers,
      this.autoplay = false,
      this.fill = false});
  @override
  State<VideoBox> createState() => _VideoBoxState();
}

class _VideoBoxState extends State<VideoBox> with WidgetsBindingObserver {
  VideoPlayerController? _c;
  bool _failed = false;
  bool _visible = true; // sahifa hozir ko'rinib turibdimi
  bool _foreground = true; // ilova ochiqmi

  bool get _canPlay => _visible && _foreground;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.autoplay) _start();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // IndexedStack'dagi yashirin tab va ustiga boshqa ekran ochilgan sahifada TickerMode o'chiq bo'ladi
    final on = TickerMode.of(context);
    if (on != _visible) {
      _visible = on;
      _sync();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _sync();
  }

  void _sync() {
    final c = _c;
    if (c == null || !c.value.isInitialized) return;
    if (!_canPlay) {
      c.pause();
    } else if (widget.autoplay) {
      c.play();
    }
  }

  Future<void> _start() async {
    final c = VideoPlayerController.networkUrl(Uri.parse(widget.url),
        httpHeaders: widget.headers);
    _c = c;
    try {
      await c.initialize();
      await c.setLooping(widget.fill);
      if (!mounted) return; // dispose() allaqachon controllerni yopgan
      setState(() {});
      if (_canPlay) await c.play();
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _c?.pause();
    _c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    if (_failed) {
      return const SizedBox(
          height: 120, child: Center(child: Text('Videoni ochib bo\'lmadi')));
    }
    if (c == null) {
      return GestureDetector(
        onTap: _start,
        child: Container(
            height: 200,
            color: Colors.black,
            child: const Center(
                child: Icon(Icons.play_circle_fill,
                    color: Colors.white, size: 64))),
      );
    }
    if (!c.value.isInitialized) {
      return const SizedBox(
          height: 200, child: Center(child: CircularProgressIndicator()));
    }
    final video = Stack(alignment: Alignment.bottomCenter, children: [
      AspectRatio(aspectRatio: c.value.aspectRatio, child: VideoPlayer(c)),
      Positioned.fill(
        child: ValueListenableBuilder<VideoPlayerValue>(
          valueListenable: c,
          builder: (_, v, __) => AnimatedOpacity(
            opacity: v.isPlaying ? 0 : 1,
            duration: const Duration(milliseconds: 150),
            child: const Center(
                child: Icon(Icons.play_arrow_rounded,
                    color: Colors.white70, size: 72)),
          ),
        ),
      ),
      VideoProgressIndicator(c,
          allowScrubbing: true,
          colors: const VideoProgressColors(
              playedColor: Color(0xFFDB2777), bufferedColor: Colors.white24)),
    ]);
    return GestureDetector(
      onTap: () => c.value.isPlaying ? c.pause() : c.play(),
      child: widget.fill ? Container(color: Colors.black, child: Center(child: video)) : video,
    );
  }
}
