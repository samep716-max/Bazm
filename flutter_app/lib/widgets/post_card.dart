import 'package:flutter/material.dart';
import '../api.dart';
import 'media_widgets.dart';

void showComments(BuildContext context, int postId) {
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (_) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SizedBox(height: 420, child: _Comments(postId: postId)),
    ),
  );
}

class _Comments extends StatefulWidget {
  final int postId;
  const _Comments({required this.postId});
  @override
  State<_Comments> createState() => _CommentsState();
}

class _CommentsState extends State<_Comments> {
  List<dynamic> _items = [];
  final _text = TextEditingController();
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final d = await Api.i.get('/posts/${widget.postId}/comments');
      if (mounted) setState(() => _items = d as List);
    } on ApiError catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _send() async {
    final t = _text.text.trim();
    if (t.isEmpty) return;
    try {
      await Api.i.post('/posts/${widget.postId}/comments', {'text': t});
      _text.clear();
      await _load();
    } on ApiError catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(children: [
      const Padding(
          padding: EdgeInsets.all(12),
          child: Text('Izohlar', style: TextStyle(fontWeight: FontWeight.bold))),
      if (_error != null) Text(_error!, style: const TextStyle(color: Colors.red)),
      Expanded(
        child: _items.isEmpty
            ? const Center(child: Text('Hali izoh yo\'q'))
            : ListView.builder(
                itemCount: _items.length,
                itemBuilder: (_, i) {
                  final c = _items[i] as Map;
                  return ListTile(
                    dense: true,
                    title: Text('${c['user']['display_name']}'),
                    subtitle: Text('${c['text']}'),
                  );
                }),
      ),
      Padding(
        padding: const EdgeInsets.all(8),
        child: Row(children: [
          Expanded(
              child: TextField(
                  controller: _text,
                  onSubmitted: (_) => _send(),
                  decoration: const InputDecoration(
                      hintText: 'Izoh yozing...', border: OutlineInputBorder()))),
          IconButton(onPressed: _send, icon: const Icon(Icons.send)),
        ]),
      ),
    ]);
  }
}

class PostCard extends StatefulWidget {
  final Map<String, dynamic> post;
  final VoidCallback? onDeleted;
  const PostCard({super.key, required this.post, this.onDeleted});
  @override
  State<PostCard> createState() => _PostCardState();
}

class _PostCardState extends State<PostCard> {
  late Map<String, dynamic> p = widget.post;

  Future<void> _like() async {
    try {
      final d = await Api.i.post('/posts/${p['id']}/like');
      setState(() {
        p['liked'] = d['liked'];
        p['likes'] = d['likes'];
      });
    } on ApiError catch (e) {
      _snack(e.message);
    }
  }

  Future<void> _delete() async {
    try {
      await Api.i.delete('/posts/${p['id']}');
      widget.onDeleted?.call();
    } on ApiError catch (e) {
      _snack(e.message);
    }
  }

  void _snack(String m) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  @override
  Widget build(BuildContext context) {
    final mine = Api.i.user?['id'] == p['user']['id'] || Api.i.user?['is_owner'] == true;
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ListTile(
          leading: CircleAvatar(
              child: Text(_initial('${p['user']['display_name']}'))),
          title: Text('${p['user']['display_name']}'),
          subtitle: Text('@${p['user']['username']}'),
          trailing: mine
              ? IconButton(icon: const Icon(Icons.delete_outline), onPressed: _delete)
              : null,
        ),
        if (p['media'] != null)
          SizedBox(
              width: double.infinity,
              child: MediaView(media: Map<String, dynamic>.from(p['media'] as Map))),
        if ('${p['caption']}'.isNotEmpty)
          Padding(padding: const EdgeInsets.all(12), child: Text('${p['caption']}')),
        Row(children: [
          IconButton(
              onPressed: _like,
              icon: Icon(p['liked'] == true ? Icons.favorite : Icons.favorite_border,
                  color: p['liked'] == true ? Colors.red : null)),
          Text('${p['likes']}'),
          IconButton(
              onPressed: () => showComments(context, p['id'] as int),
              icon: const Icon(Icons.mode_comment_outlined)),
          Text('${p['comments']}'),
        ]),
      ]),
    );
  }
}

String _initial(String s) => s.isEmpty ? '?' : s.substring(0, 1).toUpperCase();
