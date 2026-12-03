import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import '../api.dart';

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
          child: Center(child: Text('Video tayyorlanmoqda... birozdan keyin qayta oching')));
    }
    final url = Api.i.mediaUrl(media['url'] as String);
    final h = Api.i.headers(chatId: chatId, json: false);
    if (media['kind'] == 'video') {
      return VideoBox(url: url, headers: h, autoplay: autoplay, fill: fill);
    }
    return Image.network(url,
        headers: h,
        fit: fill ? BoxFit.contain : BoxFit.cover,
        errorBuilder: (_, __, ___) =>
            const Padding(padding: EdgeInsets.all(24), child: Icon(Icons.broken_image)));
  }
}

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

class _VideoBoxState extends State<VideoBox> {
  VideoPlayerController? _c;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    if (widget.autoplay) _start();
  }

  Future<void> _start() async {
    final c = VideoPlayerController.networkUrl(Uri.parse(widget.url),
        httpHeaders: widget.headers);
    _c = c;
    try {
      await c.initialize();
      await c.setLooping(widget.fill);
      if (!mounted) return;
      setState(() {});
      await c.play();
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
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
                child: Icon(Icons.play_circle_fill, color: Colors.white, size: 64))),
      );
    }
    if (!c.value.isInitialized) {
      return const SizedBox(
          height: 200, child: Center(child: CircularProgressIndicator()));
    }
    return GestureDetector(
      onTap: () {
        if (c.value.isPlaying) {
          c.pause();
        } else {
          c.play();
        }
        setState(() {});
      },
      child: Stack(alignment: Alignment.bottomCenter, children: [
        AspectRatio(aspectRatio: c.value.aspectRatio, child: VideoPlayer(c)),
        VideoProgressIndicator(c, allowScrubbing: true),
      ]),
    );
  }
}
