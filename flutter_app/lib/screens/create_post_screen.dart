import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../api.dart';
import '../widgets/media_widgets.dart';

class CreatePostScreen extends StatefulWidget {
  final bool reel;
  const CreatePostScreen({super.key, required this.reel});
  @override
  State<CreatePostScreen> createState() => _CreatePostScreenState();
}

class _CreatePostScreenState extends State<CreatePostScreen> {
  final _caption = TextEditingController();

  @override
  void dispose() {
    _caption.dispose();
    super.dispose();
  }

  XFile? _file;
  bool _busy = false;
  String? _error;
  double _progress = 0;

  Future<void> _pick(bool video) async {
    final picker = ImagePicker();
    final f = video
        ? await picker.pickVideo(source: ImageSource.gallery)
        : await picker.pickImage(source: ImageSource.gallery);
    if (f == null) return;
    if (video) {
      final d = await localVideoDuration(f.path);
      if (d != null && d > kMaxVideo) {
        if (mounted) setState(() => _error = 'Video ${kMaxVideo.inMinutes} daqiqadan uzun bo\'lmasin');
        return;
      }
    }
    if (mounted) setState(() { _file = f; _error = null; });
  }

  Future<void> _submit() async {
    if (widget.reel && _file == null) {
      setState(() => _error = 'Reels uchun video tanlang');
      return;
    }
    if (!widget.reel && _file == null && _caption.text.trim().isEmpty) {
      setState(() => _error = 'Matn yozing yoki rasm/video tanlang');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final fields = {
        'kind': widget.reel ? 'reel' : 'post',
        'caption': _caption.text.trim()
      };
      if (_file != null && Api.isVideoName(_file!.name)) {
        final mid = await Api.i.uploadVideoChunked(_file!.path, _file!.name,
            onProgress: (v) {
              if (mounted) setState(() => _progress = v);
            });
        await Api.i.post('/posts', {...fields, 'media_id': mid});
      } else if (_file != null) {
        await Api.i.upload('/posts', fields, _file!.path);
      } else {
        await Api.i.post('/posts', fields);
      }
      if (mounted) Navigator.pop(context, true);
    } on ApiError catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.reel ? 'Yangi Reels' : 'Yangi post')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        TextField(
            controller: _caption,
            maxLines: 4,
            maxLength: 2000,
            decoration: const InputDecoration(
                hintText: 'Nima haqida?', border: OutlineInputBorder())),
        const SizedBox(height: 8),
        Wrap(spacing: 8, children: [
          OutlinedButton.icon(
              onPressed: _busy ? null : () => _pick(true),
              icon: const Icon(Icons.videocam),
              label: const Text('Video (maks 25 daqiqa)')),
          if (!widget.reel)
            OutlinedButton.icon(
                onPressed: _busy ? null : () => _pick(false),
                icon: const Icon(Icons.image),
                label: const Text('Rasm')),
        ]),
        if (_file != null)
          Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text('Tanlandi: ${_file!.name}')),
        if (_error != null)
          Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_error!, style: const TextStyle(color: Colors.red))),
        const SizedBox(height: 16),
        FilledButton(
            onPressed: _busy ? null : _submit,
            child: _busy
                ? Text('Yuklanmoqda ${(_progress * 100).round()}%')
                : const Text('Joylash')),
      ]),
    );
  }
}
