import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class ApiError implements Exception {
  final String message;
  final int status;
  ApiError(this.message, [this.status = 0]);
  @override
  String toString() => message;
}

/// Server bilan barcha aloqa shu yerda.
class Api {
  Api._();
  static final Api i = Api._();

  late SharedPreferences _p;
  String base = '';
  String? token;
  Map<String, dynamic>? user;
  final Map<int, String> _channelTokens = {};

  Future<void> init() async {
    _p = await SharedPreferences.getInstance();
    base = _p.getString('base') ?? '';
    token = _p.getString('token');
    final u = _p.getString('user');
    if (u != null) user = jsonDecode(u) as Map<String, dynamic>;
  }

  bool get loggedIn => token != null && base.isNotEmpty;

  Future<void> setBase(String url) async {
    var u = url.trim();
    while (u.endsWith('/')) {
      u = u.substring(0, u.length - 1);
    }
    base = u;
    await _p.setString('base', u);
  }

  Future<void> _saveAuth(Map<String, dynamic> d) async {
    token = d['token'] as String;
    user = Map<String, dynamic>.from(d['user'] as Map);
    await _p.setString('token', token!);
    await _p.setString('user', jsonEncode(user));
  }

  Future<void> logout() async {
    token = null;
    user = null;
    _channelTokens.clear();
    await _p.remove('token');
    await _p.remove('user');
  }

  Map<String, String> headers({int? chatId, bool json = true}) {
    final h = <String, String>{};
    if (token != null) h['Authorization'] = 'Bearer $token';
    if (json) h['Content-Type'] = 'application/json';
    if (chatId != null && _channelTokens.containsKey(chatId)) {
      h['X-Channel-Token'] = _channelTokens[chatId]!;
    }
    return h;
  }

  String mediaUrl(String path) => '$base$path';

  String wsUrl(int chatId) {
    final w = base.replaceFirst(RegExp(r'^http'), 'ws');
    final ct = _channelTokens[chatId];
    return '$w/ws/chats/$chatId?t=${Uri.encodeComponent(token ?? '')}'
        '${ct != null ? '&ct=${Uri.encodeComponent(ct)}' : ''}';
  }

  dynamic _decode(http.Response r) {
    dynamic body;
    try {
      body = jsonDecode(utf8.decode(r.bodyBytes));
    } catch (_) {
      body = null;
    }
    if (r.statusCode >= 200 && r.statusCode < 300) return body;
    final msg = (body is Map && body['error'] != null)
        ? body['error'].toString()
        : 'Server xatosi (${r.statusCode})';
    throw ApiError(msg, r.statusCode);
  }

  Future<dynamic> _send(String method, String path,
      {Object? body, int? chatId}) async {
    if (base.isEmpty) throw ApiError('Server manzili kiritilmagan');
    final req = http.Request(method, Uri.parse('$base$path'));
    req.headers.addAll(headers(chatId: chatId));
    if (body != null) req.body = jsonEncode(body);
    try {
      final res = await http.Response.fromStream(
          await req.send().timeout(const Duration(seconds: 30)));
      return _decode(res);
    } on ApiError {
      rethrow;
    } catch (_) {
      throw ApiError('Serverga ulanib bo\'lmadi. Internetni va manzilni tekshiring');
    }
  }

  Future<dynamic> get(String path, {int? chatId}) =>
      _send('GET', path, chatId: chatId);
  Future<dynamic> post(String path, [Object? body, int? chatId]) =>
      _send('POST', path, body: body ?? {}, chatId: chatId);
  Future<dynamic> delete(String path) => _send('DELETE', path);

  /// Fayl bilan yuborish (video/rasm). Katta videolar uchun uzoq timeout.
  Future<dynamic> upload(String path, Map<String, String> fields, String filePath,
      {int? chatId}) async {
    if (base.isEmpty) throw ApiError('Server manzili kiritilmagan');
    final req = http.MultipartRequest('POST', Uri.parse('$base$path'));
    req.headers.addAll(headers(chatId: chatId, json: false));
    req.fields.addAll(fields);
    req.files.add(await http.MultipartFile.fromPath('file', filePath));
    try {
      final res = await http.Response.fromStream(
          await req.send().timeout(const Duration(minutes: 30)));
      return _decode(res);
    } on ApiError {
      rethrow;
    } catch (_) {
      throw ApiError('Yuklab bo\'lmadi. Aloqani tekshiring');
    }
  }

  static bool isVideoName(String name) {
    final n = name.toLowerCase();
    return n.endsWith('.mp4') ||
        n.endsWith('.mov') ||
        n.endsWith('.m4v') ||
        n.endsWith('.mkv') ||
        n.endsWith('.webm');
  }

  /// Videoni 8 MB lik bo'laklarga bo'lib yuboradi (bepul tunnel 100 MB dan katta so'rovni rad etadi).
  /// Har bir bo'lak uzilib qolsa 4 martagacha qayta uriniladi. Natija: media_id.
  Future<String> uploadVideoChunked(String filePath, String filename,
      {void Function(double)? onProgress}) async {
    final file = File(filePath);
    final size = await file.length();
    final init = await post('/uploads', {'filename': filename, 'size': size});
    final id = init['upload_id'] as String;
    final chunk = (init['chunk_size'] as num).toInt();
    final total = (size + chunk - 1) ~/ chunk;
    final raf = await file.open();
    try {
      for (var i = 0; i < total; i++) {
        await raf.setPosition(i * chunk);
        final bytes = await raf.read(chunk);
        ApiError? last;
        var ok = false;
        for (var t = 0; t < 4 && !ok; t++) {
          try {
            await _putChunk(id, i, bytes);
            ok = true;
          } on ApiError catch (e) {
            last = e;
            if (e.status >= 400 && e.status < 500 && e.status != 429) rethrow;
            await Future.delayed(Duration(seconds: 2 * (t + 1)));
          }
        }
        if (!ok) throw last ?? ApiError('Yuklab bo\'lmadi');
        onProgress?.call((i + 1) / total);
      }
    } finally {
      await raf.close();
    }
    final fin = await post('/uploads/$id/finish', {'total_chunks': total});
    return fin['media_id'] as String;
  }

  Future<void> _putChunk(String id, int index, List<int> bytes) async {
    http.Response res;
    try {
      res = await http
          .put(Uri.parse('$base/uploads/$id/$index'),
              headers: {...headers(json: false), 'Content-Type': 'application/octet-stream'},
              body: bytes)
          .timeout(const Duration(minutes: 5));
    } catch (_) {
      throw ApiError('Aloqa uzildi');
    }
    _decode(res);
  }

  Future<void> login(String username, String password) async {
    final d = await _send('POST', '/auth/login',
        body: {'username': username, 'password': password});
    await _saveAuth(Map<String, dynamic>.from(d as Map));
  }

  /// Ro'yxatdan o'tish. Rasm tanlangan bo'lsa akkaunt ochilgach yuklanadi;
  /// rasm yuklanmasa ham akkaunt ochiq qoladi (keyin profildan qo'yish mumkin).
  Future<void> register(String username, String password, String name,
      {String? avatarPath}) async {
    final d = await _send('POST', '/auth/register', body: {
      'username': username,
      'password': password,
      'display_name': name
    });
    await _saveAuth(Map<String, dynamic>.from(d as Map));
    if (avatarPath != null) {
      try {
        await uploadAvatar(avatarPath);
      } on ApiError {
        // akkaunt tayyor, rasmni keyinroq qo'yadi
      }
    }
  }

  /// Profil rasmini serverga yuklaydi va foydalanuvchi ma'lumotini yangilaydi.
  /// Server tomoni: POST /me/avatar (multipart, "file" maydoni).
  Future<void> uploadAvatar(String filePath) async {
    await upload('/me/avatar', {}, filePath);
    await refreshMe();
  }

  Future<void> refreshMe() async {
    final me = await get('/me');
    user = Map<String, dynamic>.from(me as Map);
    await _p.setString('user', jsonEncode(user));
  }

  static const globalChatTitle = 'Umumiy chat';

  /// Hamma uchun bitta umumiy chat: bor bo'lsa shuni (eng kichik id), yo'q bo'lsa yaratadi.
  /// A'zo bo'lmasa avtomatik qo'shiladi.
  Future<Map<String, dynamic>> openGlobalChat() async {
    final list = (await get('/chats') as List)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .where((c) => c['type'] == 'group' && c['title'] == globalChatTitle)
        .toList()
      ..sort((a, b) => (a['id'] as int).compareTo(b['id'] as int));
    var chat = list.isNotEmpty
        ? list.first
        : Map<String, dynamic>.from(await post('/chats',
            {'type': 'group', 'title': globalChatTitle}) as Map);
    if (chat['joined'] != true) {
      chat = Map<String, dynamic>.from(
          await post('/chats/${chat['id']}/join') as Map);
    }
    return chat;
  }

  /// Maxsus kanalni parol bilan ochish. 4 soatlik token xotirada saqlanadi.
  Future<void> unlock(int chatId, String password) async {
    final d = await post('/chats/$chatId/unlock', {'password': password});
    _channelTokens[chatId] = d['channel_token'] as String;
  }

  bool hasChannelToken(int chatId) => _channelTokens.containsKey(chatId);
  void forgetChannelToken(int chatId) => _channelTokens.remove(chatId);
}
