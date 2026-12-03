import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import '../api.dart';
import '../widgets/media_widgets.dart';

class ChatRoomScreen extends StatefulWidget {
  final Map<String, dynamic> chat;
  const ChatRoomScreen({super.key, required this.chat});
  @override
  State<ChatRoomScreen> createState() => _ChatRoomScreenState();
}

class _ChatRoomScreenState extends State<ChatRoomScreen> {
  late Map<String, dynamic> chat = widget.chat;
  final List<Map<String, dynamic>> _msgs = [];
  final _text = TextEditingController();
  final _scroll = ScrollController();
  WebSocketChannel? _ws;
  StreamSubscription? _sub;
  bool _loading = true, _live = false, _closed = false;
  String? _error;
  int _retry = 0;

  int get _id => chat['id'] as int;
  bool get _staff => chat['role'] == 'owner' || chat['role'] == 'admin';
  bool get _canWrite {
    if (chat['type'] == 'direct' || chat['type'] == 'group') return chat['joined'] == true;
    return _staff;
  }

  bool get _canRead =>
      chat['type'] == 'channel' || chat['joined'] == true || _staff;

  @override
  void initState() {
    super.initState();
    if (_canRead) {
      _load().then((_) => _connect());
    } else {
      _loading = false;
    }
  }

  @override
  void dispose() {
    _closed = true;
    _sub?.cancel();
    _ws?.sink.close();
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final d = await Api.i.get('/chats/$_id/messages?limit=50', chatId: _id) as List;
      setState(() {
        _msgs
          ..clear()
          ..addAll(d.map((e) => Map<String, dynamic>.from(e as Map)));
        _error = null;
      });
      _toBottom();
    } on ApiError catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _connect() {
    if (_closed || !_canRead) return;
    try {
      final ws = WebSocketChannel.connect(Uri.parse(Api.i.wsUrl(_id)));
      _ws = ws;
      ws.ready.then((_) {
        if (mounted) setState(() => _live = true);
        _retry = 0;
      }).catchError((_) {});
      _sub = ws.stream.listen((raw) {
        try {
          final d = jsonDecode(raw as String) as Map<String, dynamic>;
          if (d['type'] == 'message') {
            _add(Map<String, dynamic>.from(d['message'] as Map));
          } else if (d['type'] == 'error') {
            _snack('${d['error']}');
          }
        } catch (_) {}
      }, onDone: _reconnect, onError: (_) => _reconnect());
    } catch (_) {
      _reconnect();
    }
  }

  void _reconnect() {
    if (_closed) return;
    if (mounted) setState(() => _live = false);
    _retry = _retry < 6 ? _retry + 1 : 6;
    Future.delayed(Duration(seconds: _retry * 2), () {
      if (_closed) return;
      _load().then((_) => _connect()); // uzilgan vaqtdagi xabarlarni ham oladi
    });
  }

  void _add(Map<String, dynamic> m) {
    if (_msgs.any((x) => x['id'] == m['id'])) return;
    if (!mounted) return;
    setState(() => _msgs.add(m));
    _toBottom();
  }

  void _toBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  void _snack(String m) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  Future<void> _send() async {
    final t = _text.text.trim();
    if (t.isEmpty) return;
    _text.clear();
    try {
      final m = await Api.i.post('/chats/$_id/messages', {'text': t}, _id);
      _add(Map<String, dynamic>.from(m as Map));
    } on ApiError catch (e) {
      _text.text = t;
      _snack(e.message);
    }
  }

  Future<void> _attach(bool video) async {
    final picker = ImagePicker();
    final f = video
        ? await picker.pickVideo(source: ImageSource.gallery)
        : await picker.pickImage(source: ImageSource.gallery);
    if (f == null) return;
    _snack('Yuklanmoqda... (katta video bo\'laklab yuboriladi)');
    try {
      final dynamic m;
      if (video) {
        final mid = await Api.i.uploadVideoChunked(f.path, f.name);
        m = await Api.i.post(
            '/chats/$_id/messages', {'text': _text.text.trim(), 'media_id': mid}, _id);
      } else {
        m = await Api.i.upload('/chats/$_id/messages', {'text': _text.text.trim()}, f.path,
            chatId: _id);
      }
      _text.clear();
      _add(Map<String, dynamic>.from(m as Map));
    } on ApiError catch (e) {
      _snack(e.message);
    }
  }

  Future<void> _join() async {
    try {
      final c = await Api.i.post('/chats/$_id/join');
      setState(() => chat = Map<String, dynamic>.from(c as Map));
      await _load();
      _connect();
    } on ApiError catch (e) {
      _snack(e.message);
    }
  }

  Future<void> _makeAdmin() async {
    final ctl = TextEditingController();
    final u = await showDialog<String>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Admin tayinlash'),
        content: TextField(
            controller: ctl, decoration: const InputDecoration(hintText: 'username')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Bekor')),
          FilledButton(
              onPressed: () => Navigator.pop(context, ctl.text.trim().toLowerCase()),
              child: const Text('Tayinlash')),
        ],
      ),
    );
    if (u == null || u.isEmpty) return;
    try {
      await Api.i.post('/chats/$_id/admins', {'username': u, 'admin': true});
      _snack('@$u admin qilindi');
    } on ApiError catch (e) {
      _snack(e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final myId = Api.i.user?['id'];
    return Scaffold(
      appBar: AppBar(
        title: Row(children: [
          Expanded(child: Text('${chat['title']}', overflow: TextOverflow.ellipsis)),
          Icon(Icons.circle, size: 10, color: _live ? Colors.green : Colors.grey),
        ]),
        actions: [
          if (chat['role'] == 'owner' && chat['type'] != 'direct')
            IconButton(
                tooltip: 'Admin tayinlash',
                onPressed: _makeAdmin,
                icon: const Icon(Icons.admin_panel_settings_outlined)),
        ],
      ),
      body: Column(children: [
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
                  ? Center(child: Text(_error!))
                  : !_canRead
                      ? Center(
                          child: FilledButton(
                              onPressed: _join, child: const Text('Qo\'shilish')))
                      : ListView.builder(
                          controller: _scroll,
                          padding: const EdgeInsets.all(8),
                          itemCount: _msgs.length,
                          itemBuilder: (_, i) => _Bubble(
                              msg: _msgs[i], mine: _msgs[i]['user']['id'] == myId, chatId: _id)),
        ),
        if (_canRead && !_canWrite && chat['type'] != 'channel')
          Padding(
              padding: const EdgeInsets.all(8),
              child: FilledButton(onPressed: _join, child: const Text('Qo\'shilish')))
        else if (_canWrite)
          SafeArea(
            child: Row(children: [
              IconButton(onPressed: () => _attach(true), icon: const Icon(Icons.videocam_outlined)),
              IconButton(onPressed: () => _attach(false), icon: const Icon(Icons.image_outlined)),
              Expanded(
                  child: TextField(
                      controller: _text,
                      minLines: 1,
                      maxLines: 4,
                      onSubmitted: (_) => _send(),
                      decoration: const InputDecoration(
                          hintText: 'Xabar...', border: OutlineInputBorder()))),
              IconButton(onPressed: _send, icon: const Icon(Icons.send)),
            ]),
          )
        else
          const Padding(
              padding: EdgeInsets.all(12),
              child: Text('Bu kanalga faqat egasi va adminlar yozadi')),
      ]),
    );
  }
}

class _Bubble extends StatelessWidget {
  final Map<String, dynamic> msg;
  final bool mine;
  final int chatId;
  const _Bubble({required this.msg, required this.mine, required this.chatId});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final media = msg['media'];
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 3),
        padding: const EdgeInsets.all(8),
        constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.8),
        decoration: BoxDecoration(
            color: mine ? cs.primaryContainer : cs.secondaryContainer,
            borderRadius: BorderRadius.circular(12)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (!mine)
            Text('${msg['user']['display_name']}',
                style: TextStyle(fontWeight: FontWeight.bold, color: cs.primary)),
          if (media != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: MediaView(
                  media: Map<String, dynamic>.from(media as Map), chatId: chatId),
            ),
          if ('${msg['text']}'.isNotEmpty) Text('${msg['text']}'),
        ]),
      ),
    );
  }
}
