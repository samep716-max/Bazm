import 'package:flutter/material.dart';
import '../api.dart';
import '../widgets/avatar.dart';
import 'chat_room_screen.dart';

/// Har bir foydalanuvchining o'z sahifasi. O'zinikida rasm almashtiriladi.
/// Server: GET /users/{username}, GET /users/{username}/posts
class ProfileScreen extends StatefulWidget {
  final String username;
  final VoidCallback? onLogout; // faqat o'z sahifasida "Chiqish" uchun
  const ProfileScreen({super.key, required this.username, this.onLogout});
  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  Map<String, dynamic>? _u;
  List<Map<String, dynamic>> _posts = [];
  String? _error;
  bool _loading = true;

  bool get _me => widget.username == Api.i.user?['username'];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final name = Uri.encodeComponent(widget.username);
    try {
      final u = await Api.i.get('/users/$name');
      List<Map<String, dynamic>> posts = [];
      try {
        final p = await Api.i.get('/users/$name/posts') as List;
        posts = p.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      } on ApiError {
        // postlar yuklanmasa ham sahifa ochiladi
      }
      if (!mounted) return;
      setState(() {
        _u = Map<String, dynamic>.from(u as Map);
        _posts = posts;
        _error = null;
      });
    } on ApiError catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _message() async {
    try {
      final c = await Api.i.post('/chats/direct', {'username': widget.username});
      if (!mounted) return;
      Navigator.push(
          context,
          MaterialPageRoute(
              builder: (_) => ChatRoomScreen(
                  chat: Map<String, dynamic>.from(c as Map))));
    } on ApiError catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  Widget _tile(Map<String, dynamic> p) {
    final m = p['media'];
    if (m is Map && m['kind'] == 'image') {
      return Image.network(Api.i.mediaUrl(m['url'] as String),
          headers: Api.i.headers(json: false),
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => Container(color: Colors.black12));
    }
    if (m is Map) {
      return Container(
          color: Colors.black,
          child: const Icon(Icons.play_circle_outline,
              color: Colors.white, size: 36));
    }
    return Container(
        padding: const EdgeInsets.all(8),
        decoration: const BoxDecoration(gradient: kBazmGradient),
        alignment: Alignment.center,
        child: Text('${p['caption'] ?? ''}',
            maxLines: 5,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white, fontSize: 12)));
  }

  @override
  Widget build(BuildContext context) {
    final u = _u;
    return Scaffold(
      appBar: AppBar(title: Text('@${widget.username}')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : u == null
              ? Center(child: Text(_error ?? 'Topilmadi'))
              : RefreshIndicator(
                  onRefresh: _load,
                  child: CustomScrollView(slivers: [
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(children: [
                          Row(children: [
                            _me
                                ? AvatarPicker(
                                    user: u,
                                    size: 84,
                                    onPicked: (f) async {
                                      await Api.i.uploadAvatar(f.path);
                                      await _load();
                                    })
                                : Avatar(user: u, size: 90),
                            const SizedBox(width: 24),
                            Expanded(
                                child: Column(children: [
                              Text('${_posts.length}',
                                  style: const TextStyle(
                                      fontSize: 18, fontWeight: FontWeight.w800)),
                              const Text('post'),
                            ])),
                          ]),
                          const SizedBox(height: 12),
                          Align(
                              alignment: Alignment.centerLeft,
                              child: Text('${u['display_name'] ?? u['username']}',
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w800, fontSize: 16))),
                          if ('${u['bio'] ?? ''}'.isNotEmpty)
                            Align(
                                alignment: Alignment.centerLeft,
                                child: Text('${u['bio']}')),
                          const SizedBox(height: 12),
                          if (_me)
                            OutlinedButton(
                                onPressed: widget.onLogout == null
                                    ? null
                                    : () async {
                                        await Api.i.logout();
                                        widget.onLogout!();
                                      },
                                child: const Text('Chiqish'))
                          else
                            FilledButton(
                                onPressed: _message,
                                child: const Text('Xabar yozish')),
                        ]),
                      ),
                    ),
                    SliverGrid(
                      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 3,
                          mainAxisSpacing: 2,
                          crossAxisSpacing: 2),
                      delegate: SliverChildBuilderDelegate(
                          (_, i) => _tile(_posts[i]),
                          childCount: _posts.length),
                    ),
                  ]),
                ),
    );
  }
}
