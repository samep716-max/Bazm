import 'package:flutter/material.dart';
import '../api.dart';
import 'chat_room_screen.dart';

class ChatsScreen extends StatefulWidget {
  /// 'cinema' = kino kanali + maxsus parolli kanallar; 'groups' = guruhlar, kanallar, shaxsiy chatlar
  final String mode;
  const ChatsScreen({super.key, this.mode = 'groups'});
  @override
  State<ChatsScreen> createState() => _ChatsScreenState();
}

class _ChatsScreenState extends State<ChatsScreen> {
  List<Map<String, dynamic>> _chats = [];
  bool _loading = true;
  String? _error;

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
      final d = await Api.i.get('/chats') as List;
      final all = d.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      setState(() => _chats = all
          .where((c) => _cinema == (c['movie'] == true || c['special'] == true))
          .toList());
    } on ApiError catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  bool get _cinema => widget.mode == 'cinema';

  void _snack(String m) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  Future<void> _open(Map<String, dynamic> c) async {
    final id = c['id'] as int;
    final staff = c['role'] == 'owner' || c['role'] == 'admin';
    if (c['special'] == true && !staff && !Api.i.hasChannelToken(id)) {
      final pw = await _ask('Kanal paroli', obscure: true);
      if (pw == null || pw.isEmpty) return;
      try {
        await Api.i.unlock(id, pw);
      } on ApiError catch (e) {
        _snack(e.message);
        return;
      }
    }
    if (!mounted) return;
    await Navigator.push(
        context, MaterialPageRoute(builder: (_) => ChatRoomScreen(chat: c)));
    _load();
  }

  Future<String?> _ask(String title, {bool obscure = false, String? hint}) {
    final ctl = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(title),
        content: TextField(
            controller: ctl,
            obscureText: obscure,
            autofocus: true,
            decoration: InputDecoration(hintText: hint)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Bekor')),
          FilledButton(
              onPressed: () => Navigator.pop(context, ctl.text.trim()),
              child: const Text('OK')),
        ],
      ),
    );
  }

  Future<void> _create() async {
    final isOwner = Api.i.user?['is_owner'] == true;
    if (_cinema) {
      if (isOwner) {
        await _createSpecial();
      } else {
        _snack('Kino bo\'limiga faqat ilova egasi kanal qo\'sha oladi');
      }
      return;
    }
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (_) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
              leading: const Icon(Icons.person_add_alt),
              title: const Text('Shaxsiy chat'),
              onTap: () => Navigator.pop(context, 'direct')),
          ListTile(
              leading: const Icon(Icons.group_add),
              title: const Text('Yangi guruh'),
              onTap: () => Navigator.pop(context, 'group')),
          ListTile(
              leading: const Icon(Icons.campaign_outlined),
              title: const Text('Yangi kanal'),
              onTap: () => Navigator.pop(context, 'channel')),
        ]),
      ),
    );
    if (choice == null) return;
    try {
      if (choice == 'direct') {
        final u = await _ask('Username', hint: 'masalan: ali');
        if (u == null || u.isEmpty) return;
        final c = await Api.i.post('/chats/direct', {'username': u.toLowerCase()});
        await _load();
        if (mounted) await _open(Map<String, dynamic>.from(c as Map));
        return;
      }
      final title = await _ask('Nomi');
      if (title == null || title.isEmpty) return;
      final body = <String, dynamic>{
        'type': choice == 'group' ? 'group' : 'channel',
        'title': title
      };
      await Api.i.post('/chats', body);
      _load();
    } on ApiError catch (e) {
      _snack(e.message);
    }
  }

  String _subtitle(Map c) {
    if (c['special'] == true) return "Parol bilan himoyalangan";
    if (c['type'] == 'direct') return "Shaxsiy";
    final n = c['members'];
    final joined = c['joined'] == true;
    return joined ? "$n a'zo" : "$n a'zo • qo'shilmagan";
  }

  Future<void> _createSpecial() async {
    try {
      final title = await _ask('Maxsus kanal nomi');
      if (title == null || title.isEmpty) return;
      final pw = await _ask('Kanal paroli (kamida 8 belgi)', obscure: true);
      if (pw == null || pw.isEmpty) return;
      await Api.i.post('/chats',
          {'type': 'channel', 'title': title, 'special': true, 'password': pw});
      _load();
    } on ApiError catch (e) {
      _snack(e.message);
    }
  }

  IconData _icon(Map c) {
    if (c['movie'] == true) return Icons.movie_outlined;
    if (c['special'] == true) return Icons.lock_outline;
    switch (c['type']) {
      case 'direct':
        return Icons.person_outline;
      case 'group':
        return Icons.group_outlined;
      default:
        return Icons.campaign_outlined;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(_cinema ? 'Kino va anime' : 'Guruhlar va chatlar')),
      floatingActionButton:
          FloatingActionButton(onPressed: _create, child: const Icon(Icons.edit)),
      body: RefreshIndicator(
        onRefresh: _load,
        child: _error != null
            ? ListView(children: [Padding(padding: const EdgeInsets.all(24), child: Text(_error!))])
            : _loading && _chats.isEmpty
                ? ListView(children: const [
                    SizedBox(height: 200, child: Center(child: CircularProgressIndicator()))
                  ])
                : ListView.separated(
                    itemCount: _chats.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (_, i) {
                      final c = _chats[i];
                      return ListTile(
                        leading: CircleAvatar(child: Icon(_icon(c))),
                        title: Text('${c['title']}'),
                        subtitle: Text(_subtitle(c)),
                        onTap: () => _open(c),
                      );
                    }),
      ),
    );
  }
}
