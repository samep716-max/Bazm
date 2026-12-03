import 'package:flutter/material.dart';
import '../api.dart';
import '../widgets/post_card.dart';
import 'create_post_screen.dart';

class FeedScreen extends StatefulWidget {
  const FeedScreen({super.key});
  @override
  State<FeedScreen> createState() => _FeedScreenState();
}

class _FeedScreenState extends State<FeedScreen> {
  List<Map<String, dynamic>> _posts = [];
  bool _loading = true, _more = true;
  String? _error;
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _load();
    _scroll.addListener(() {
      if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 300 &&
          !_loading &&
          _more) {
        _load(more: true);
      }
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load({bool more = false}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final before = more && _posts.isNotEmpty ? '&before=${_posts.last['id']}' : '';
      final d = await Api.i.get('/feed?kind=post&limit=20$before') as List;
      final items = d.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      setState(() {
        _posts = more ? [..._posts, ...items] : items;
        _more = items.length == 20;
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
      appBar: AppBar(title: const Text('Bazm')),
      floatingActionButton: FloatingActionButton(
        onPressed: () async {
          final ok = await Navigator.push<bool>(context,
              MaterialPageRoute(builder: (_) => const CreatePostScreen(reel: false)));
          if (ok == true) _load();
        },
        child: const Icon(Icons.add),
      ),
      body: RefreshIndicator(
        onRefresh: () => _load(),
        child: _error != null && _posts.isEmpty
            ? ListView(children: [
                Padding(padding: const EdgeInsets.all(24), child: Text(_error!))
              ])
            : _posts.isEmpty && !_loading
                ? ListView(children: const [
                    Padding(
                        padding: EdgeInsets.all(24),
                        child: Text('Hali postlar yo\'q. Birinchi bo\'ling!'))
                  ])
                : ListView.builder(
                    controller: _scroll,
                    itemCount: _posts.length + (_loading ? 1 : 0),
                    itemBuilder: (_, i) {
                      if (i >= _posts.length) {
                        return const Padding(
                            padding: EdgeInsets.all(16),
                            child: Center(child: CircularProgressIndicator()));
                      }
                      final p = _posts[i];
                      return PostCard(
                        key: ValueKey(p['id']),
                        post: p,
                        onDeleted: () => setState(() => _posts.removeAt(i)),
                      );
                    }),
      ),
    );
  }
}
