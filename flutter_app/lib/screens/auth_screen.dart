import 'package:flutter/material.dart';
import '../api.dart';

class AuthScreen extends StatefulWidget {
  final VoidCallback onDone;
  const AuthScreen({super.key, required this.onDone});
  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final _server = TextEditingController(text: Api.i.base);
  final _user = TextEditingController();
  final _pass = TextEditingController();
  final _name = TextEditingController();
  bool _register = false, _busy = false;
  String? _error;

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (!_server.text.trim().startsWith('http')) {
        throw ApiError('Server manzili http:// yoki https:// bilan boshlansin');
      }
      await Api.i.setBase(_server.text);
      final u = _user.text.trim().toLowerCase();
      if (_register) {
        await Api.i.register(u, _pass.text, _name.text.trim());
      } else {
        await Api.i.login(u, _pass.text);
      }
      widget.onDone();
    } on ApiError catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text('Bazm',
                    style: Theme.of(context)
                        .textTheme
                        .displayMedium
                        ?.copyWith(fontWeight: FontWeight.bold)),
                const SizedBox(height: 4),
                const Text('Davra, chat va kino bir joyda'),
                const SizedBox(height: 24),
                TextField(
                    controller: _server,
                    keyboardType: TextInputType.url,
                    decoration: const InputDecoration(
                        labelText: 'Server manzili',
                        hintText: 'https://...',
                        border: OutlineInputBorder())),
                const SizedBox(height: 12),
                TextField(
                    controller: _user,
                    autocorrect: false,
                    decoration: const InputDecoration(
                        labelText: 'Username (a-z, 0-9, _)',
                        border: OutlineInputBorder())),
                if (_register) ...[
                  const SizedBox(height: 12),
                  TextField(
                      controller: _name,
                      decoration: const InputDecoration(
                          labelText: 'Ism', border: OutlineInputBorder())),
                ],
                const SizedBox(height: 12),
                TextField(
                    controller: _pass,
                    obscureText: true,
                    onSubmitted: (_) => _busy ? null : _submit(),
                    decoration: const InputDecoration(
                        labelText: 'Parol (kamida 8 belgi)',
                        border: OutlineInputBorder())),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(_error!,
                        style: TextStyle(color: Theme.of(context).colorScheme.error)),
                  ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                      onPressed: _busy ? null : _submit,
                      child: _busy
                          ? const SizedBox(
                              height: 20,
                              width: 20,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : Text(_register ? 'Ro\'yxatdan o\'tish' : 'Kirish')),
                ),
                TextButton(
                    onPressed: () => setState(() => _register = !_register),
                    child: Text(_register
                        ? 'Akkauntim bor — kirish'
                        : 'Akkaunt yo\'qmi? Ro\'yxatdan o\'ting')),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
