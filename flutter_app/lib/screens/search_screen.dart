import 'dart:async';
import 'package:flutter/material.dart';
import '../api.dart';
import '../widgets/avatar.dart';
import 'profile_screen.dart';

/// Foydalanuvchilarni ism yoki username bo'yicha qidirish.
/// Server: GET /users/search?q=...  -> [{id, username, display_name, avatar}]
class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});
  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _q = TextEditingController();
  Timer? _debounce;
  List<Map<String, dynamic>> _res = [];
  bool _busy = false;
  String? _error;
  String _last = '';

  @override
  void dispose() {
    _debounce?.cancel();
    _q.dispose();
    super.dispose();
  }

  void _onChanged(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () => _search(v.trim()));
  }

  Future<void> _search(String q) async {
    _last = q;
    if (q.isEmpty) {
      setState(() {
        _res = [];
        _error = null;
        _busy = false;
      });
      return;
    }
    setState(() => _busy = true);
    try {
      final d = await Api.i.get('/users/search?q=${Uri.encodeQueryComponent(q)}')
          as List;
      if (!mounted || q != _last) return; // eski javob yangisini bosib ketmasin
      setState(() {
        _res = d.map((e) => Map<String, dynamic>.from(e as Map)).toList();
        _error = null;
      });
    } on ApiError catch (e) {
      if (mounted && q == _last) setState(() => _error = e.message);
    } finally {
      if (mounted && q == _last) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          controller: _q,
          autofocus: true,
          onChanged: _onChanged,
          decoration: const InputDecoration(
              hintText: 'Qidirish',
              prefixIcon: Icon(Icons.search),
              isDense: true),
        ),
      ),
      body: Column(children: [
        if (_busy) const LinearProgressIndicator(minHeight: 2),
        Expanded(
          child: _error != null
              ? Center(child: Text(_error!))
              : _res.isEmpty
                  ? Center(
                      child: Text(
                          _q.text.trim().isEmpty
                              ? 'Ism yoki @username yozing'
                              : _busy ? '' : 'Hech narsa topilmadi',
                          style: TextStyle(color: Theme.of(context).colorScheme.outline)))
                  : ListView.builder(
                      itemCount: _res.length,
                      itemBuilder: (_, i) {
                        final u = _res[i];
                        return ListTile(
                          leading: Avatar(user: u, size: 44),
                          title: Text('${u['display_name'] ?? u['username']}',
                              style: const TextStyle(fontWeight: FontWeight.w700)),
                          subtitle: Text('@${u['username']}'),
                          onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                  builder: (_) =>
                                      ProfileScreen(username: '${u['username']}'))),
                        );
                      }),
        ),
      ]),
    );
  }
}
