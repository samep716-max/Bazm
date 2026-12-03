import 'package:flutter/material.dart';
import '../api.dart';
import '../widgets/media_widgets.dart';
import '../widgets/post_card.dart';
import 'create_post_screen.dart';

class ReelsScreen extends StatefulWidget {
  const ReelsScreen({super.key});
  @override
  State<ReelsScreen> createState() => _ReelsScreenState();
}

class _ReelsScreenState extends State<ReelsScreen> {
  List<Map<String, dynamic>> _reels = [];
  bool _loading = true;
  String? _error;
  int _page = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final d = await Api.i.get('/feed?kind=reel&limit=30') as List;
      setState(() {
        _reels = d.map((e) => Map<String, dynamic>.from(e as Map)).toList();
        _page = 0;
      });
    } on ApiError catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('Reels'),
        actions: [
          IconButton(
              icon: const Icon(Icons.add_box_outlined),
              onPressed: () async {
                final ok = await Navigator.push<bool>(
                    context,
                    MaterialPageRoute(
                        builder: (_) => const CreatePostScreen(reel: true)));
                if (ok == true) _load();
              }),
          IconButton(icon: const Icon(Icons.refresh), onPressed: _load),
        ],
      ),
      body: _loading && _reels.isEmpty
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Text(_error!, style: const TextStyle(color: Colors.white)))
              : _reels.isEmpty
                  ? const Center(
                      child: Text('Hali Reels yo\'q',
                          style: TextStyle(color: Colors.white)))
                  : PageView.builder(
                      scrollDirection: Axis.vertical,
                      itemCount: _reels.length,
                      onPageChanged: (i) => setState(() => _page = i),
                      itemBuilder: (_, i) => _ReelPage(
                          key: ValueKey(_reels[i]['id']),
                          post: _reels[i],
                          active: i == _page),
                    ),
    );
  }
}

class _ReelPage extends StatefulWidget {
  final Map<String, dynamic> post;
  final bool active;
  const _ReelPage({super.key, required this.post, required this.active});
  @override
  State<_ReelPage> createState() => _ReelPageState();
}

class _ReelPageState extends State<_ReelPage> {
  Future<void> _like() async {
    try {
      final d = await Api.i.post('/posts/${widget.post['id']}/like');
      setState(() {
        widget.post['liked'] = d['liked'];
        widget.post['likes'] = d['likes'];
      });
    } on ApiError catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.post;
    return Stack(children: [
      Positioned.fill(
        child: Center(
          // Faqat ko'rinib turgan sahifa video yuklaydi (trafik va xotira tejaladi)
          child: widget.active
              ? MediaView(
                  media: Map<String, dynamic>.from(p['media'] as Map),
                  autoplay: true,
                  fill: true)
              : const SizedBox.shrink(),
        ),
      ),
      Positioned(
        left: 12,
        right: 80,
        bottom: 24,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('@${p['user']['username']}',
              style: const TextStyle(
                  color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16)),
          if ('${p['caption']}'.isNotEmpty)
            Text('${p['caption']}', style: const TextStyle(color: Colors.white)),
        ]),
      ),
      Positioned(
        right: 8,
        bottom: 24,
        child: Column(children: [
          IconButton(
              onPressed: _like,
              icon: Icon(p['liked'] == true ? Icons.favorite : Icons.favorite_border,
                  color: p['liked'] == true ? Colors.red : Colors.white, size: 32)),
          Text('${p['likes']}', style: const TextStyle(color: Colors.white)),
          IconButton(
              onPressed: () => showComments(context, p['id'] as int),
              icon: const Icon(Icons.mode_comment_outlined,
                  color: Colors.white, size: 30)),
          Text('${p['comments']}', style: const TextStyle(color: Colors.white)),
        ]),
      ),
    ]);
  }
}
