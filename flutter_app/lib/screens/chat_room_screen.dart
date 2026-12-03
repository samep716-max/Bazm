import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import '../api.dart';
import '../widgets/avatar.dart';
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
  bool _reconnecting = false, _sending = false;
  double? _upProgress; // null = yuklanmayapti
  String? _error;
  int _retry = 0;

  int get _id => chat['id'] as int;
  bool get _staff => chat['role'] == 'owner' || chat['role'] == 'admin';
  bool get _canWrite {
    if (chat['type'] == 'direct' || chat['type'] == 'group') {
      return chat['joined'] == true;
    }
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
      final d = await Api.i.get('/chats/$_id/messages?limit=50', chatId: _id)
          as List;
      if (!mounted) return;
      setState(() {
        _msgs
          ..clear()
          ..addAll(d.map((e) => Map<String, dynamic>.from(e as Map)));
        _error = null;
      });
      _toBottom(force: true);
    } on ApiError catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _connect() {
    if (_closed || !_canRead) return;
    // eski ulanishni yopamiz, aks holda xabarlar ikki marta keladi
    _sub?.cancel();
    _ws?.sink.close();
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
    if (_closed || _reconnecting) return; // onDone va onError ikkalasi chaqirishi mumkin
    _reconnecting = true;
    if (mounted) setState(() => _live = false);
    _retry = _retry < 6 ? _retry + 1 : 6;
    Future.delayed(Duration(seconds: _retry * 2), () async {
      _reconnecting = false;
      if (_closed) return;
      await _load(); // uzilgan vaqtdagi xabarlarni ham oladi
      _connect();
    });
  }

  bool _nearBottom() {
    if (!_scroll.hasClients) return true;
    final p = _scroll.position;
    return p.maxScrollExtent - p.pixels < 160;
  }

  void _add(Map<String, dynamic> m) {
    if (!mounted) return;
    if (_msgs.any((x) => x['id'] == m['id'])) return;
    final mine = m['user']?['id'] == Api.i.user?['id'];
    final stick = mine || _nearBottom(); // tepaga o'qiyotgan bo'lsa tortib yubormaymiz
    setState(() => _msgs.add(m));
    if (stick) _toBottom(force: true);
  }

  void _toBottom({bool force = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients && force) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  void _snack(String m) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
    }
  }

  Future<void> _send() async {
    final t = _text.text.trim();
    if (t.isEmpty || _sending) return;
    _sending = true;
    _text.clear();
    try {
      final m = await Api.i.post('/chats/$_id/messages', {'text': t}, _id);
      _add(Map<String, dynamic>.from(m as Map));
    } on ApiError catch (e) {
      if (mounted) _text.text = t;
      _snack(e.message);
    } finally {
      _sending = false;
    }
  }

  Future<void> _attach(bool video) async {
    final picker = ImagePicker();
    final f = video
        ? await picker.pickVideo(source: ImageSource.gallery)
        : await picker.pickImage(source: ImageSource.gallery);
    if (f == null) return;
    if (video) {
      final d = await localVideoDuration(f.path);
      if (d != null && d > kMaxVideo) {
        _snack('Video ${kMaxVideo.inMinutes} daqiqadan uzun bo\'lmasin');
        return;
      }
    }
    if (!mounted) return;
    setState(() => _upProgress = 0);
    try {
      final dynamic m;
      if (video) {
        final mid = await Api.i.uploadVideoChunked(f.path, f.name,
            onProgress: (v) {
          if (mounted) setState(() => _upProgress = v);
        });
        m = await Api.i.post('/chats/$_id/messages',
            {'text': _text.text.trim(), 'media_id': mid}, _id);
      } else {
        m = await Api.i.upload(
            '/chats/$_id/messages', {'text': _text.text.trim()}, f.path,
            chatId: _id);
      }
      _text.clear();
      _add(Map<String, dynamic>.from(m as Map));
    } on ApiError catch (e) {
      _snack(e.message);
    } finally {
      if (mounted) setState(() => _upProgress = null);
    }
  }

  Future<void> _join() async {
    try {
      final c = await Api.i.post('/chats/$_id/join');
      if (!mounted) return;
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
            controller: ctl,
            decoration: const InputDecoration(hintText: 'username')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Bekor')),
          FilledButton(
              onPressed: () =>
                  Navigator.pop(context, ctl.text.trim().toLowerCase()),
              child: const Text('Tayinlash')),
        ],
      ),
    );
    ctl.dispose();
    if (u == null || u.isEmpty) return;
    try {
      await Api.i.post('/chats/$_id/admins', {'username': u, 'admin': true});
      _snack('@$u admin qilindi');
    } on ApiError catch (e) {
      _snack(e.message);
    }
  }

  Widget _inputBar(ColorScheme cs) {
    final busy = _upProgress != null;
    return SafeArea(
      top: false,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        if (busy) LinearProgressIndicator(value: _upProgress, minHeight: 2),
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 6, 8, 8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            IconButton(
                onPressed: busy ? null : () => _attach(false),
                icon: const Icon(Icons.image_outlined)),
            IconButton(
                onPressed: busy ? null : () => _attach(true),
                icon: const Icon(Icons.videocam_outlined)),
            Expanded(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                decoration: BoxDecoration(
                    color: cs.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(24)),
                child: TextField(
                  controller: _text,
                  minLines: 1,
                  maxLines: 4,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                      hintText: 'Xabar...',
                      border: InputBorder.none,
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(vertical: 12)),
                ),
              ),
            ),
            const SizedBox(width: 8),
            GestureDetector(
              onTap: _send,
              child: Container(
                width: 44,
                height: 44,
                decoration: const BoxDecoration(
                    shape: BoxShape.circle, gradient: kBazmGradient),
                child:
                    const Icon(Icons.send_rounded, color: Colors.white, size: 20),
              ),
            ),
          ]),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final myId = Api.i.user?['id'];
    return Scaffold(
      appBar: AppBar(
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleSpacing: 0,
        title: Row(children: [
          Container(
            width: 36,
            height: 36,
            decoration: const BoxDecoration(
                shape: BoxShape.circle, gradient: kBazmGradient),
            child: const Icon(Icons.forum_rounded, color: Colors.white, size: 19),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('${chat['title']}',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 16, fontWeight: FontWeight.w700)),
                  Text(_live ? 'onlayn' : 'ulanmoqda...',
                      style: TextStyle(
                          fontSize: 11,
                          color: _live ? Colors.green : cs.outline)),
                ]),
          ),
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
              : (_error != null && _msgs.isEmpty)
                  ? Center(child: Text(_error!))
                  : !_canRead
                      ? Center(
                          child: FilledButton(
                              onPressed: _join,
                              child: const Text('Qo\'shilish')))
                      : _msgs.isEmpty
                          ? Center(
                              child: Text('Hali xabar yo\'q. Birinchi bo\'lib yozing!',
                                  style: TextStyle(color: cs.outline)))
                          : ListView.builder(
                              controller: _scroll,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 8),
                              itemCount: _msgs.length,
                              itemBuilder: (_, i) {
                                final u = _msgs[i]['user'];
                                final prev =
                                    i > 0 ? _msgs[i - 1]['user']['id'] : null;
                                return _Bubble(
                                    msg: _msgs[i],
                                    mine: u['id'] == myId,
                                    head: prev != u['id'],
                                    chatId: _id);
                              }),
        ),
        if (_canRead && !_canWrite && chat['type'] != 'channel')
          Padding(
              padding: const EdgeInsets.all(8),
              child: FilledButton(
                  onPressed: _join, child: const Text('Qo\'shilish')))
        else if (_canWrite)
          _inputBar(cs)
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
  final bool head; // ketma-ket xabarlarning birinchisi: ism va rasm shu yerda
  final int chatId;
  const _Bubble(
      {required this.msg,
      required this.mine,
      required this.head,
      required this.chatId});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final media = msg['media'];
    final text = '${msg['text'] ?? ''}';
    final user = Map<String, dynamic>.from(msg['user'] as Map);
    final bubble = Container(
      padding: EdgeInsets.fromLTRB(
          media != null ? 4 : 12, media != null ? 4 : 8, media != null ? 4 : 12, 8),
      constraints:
          BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.72),
      decoration: BoxDecoration(
        gradient: mine
            ? const LinearGradient(
                colors: [Color(0xFF7C3AED), Color(0xFFDB2777)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight)
            : null,
        color: mine ? null : cs.surfaceContainerHighest,
        borderRadius: BorderRadius.only(
          topLeft: const Radius.circular(18),
          topRight: const Radius.circular(18),
          bottomLeft: Radius.circular(mine ? 18 : 4),
          bottomRight: Radius.circular(mine ? 4 : 18),
        ),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (!mine && head)
          Padding(
            padding: EdgeInsets.fromLTRB(media != null ? 8 : 0, 0, 0, 2),
            child: Text('${user['display_name'] ?? user['username']}',
                style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                    color: Color(0xFFDB2777))),
          ),
        if (media != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: MediaView(
                  media: Map<String, dynamic>.from(media as Map),
                  chatId: chatId),
            ),
          ),
        if (text.isNotEmpty)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: media != null ? 8 : 0),
            child: Text(text,
                style: TextStyle(
                    fontSize: 15, color: mine ? Colors.white : cs.onSurface)),
          ),
      ]),
    );
    return Padding(
      padding: EdgeInsets.only(top: head ? 10 : 2),
      child: Row(
        mainAxisAlignment:
            mine ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (!mine)
            SizedBox(
                width: 34,
                child: head ? Avatar(user: user, size: 28) : null),
          Flexible(child: bubble),
        ],
      ),
    );
  }
}
