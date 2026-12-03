import 'package:flutter/material.dart';
import '../api.dart';
import 'chat_room_screen.dart';

/// Hamma foydalanuvchilar uchun bitta umumiy chat.
/// Pastki menyudagi "Chat" bo'limiga shuni qo'ying: const GlobalChatScreen()
class GlobalChatScreen extends StatefulWidget {
  const GlobalChatScreen({super.key});
  @override
  State<GlobalChatScreen> createState() => _GlobalChatScreenState();
}

class _GlobalChatScreenState extends State<GlobalChatScreen> {
  late Future<Map<String, dynamic>> _f = Api.i.openGlobalChat();

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>>(
      future: _f,
      builder: (_, s) {
        if (s.connectionState != ConnectionState.done) {
          return const Scaffold(
              body: Center(child: CircularProgressIndicator()));
        }
        if (s.hasError) {
          return Scaffold(
            body: Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text('${s.error}'),
                const SizedBox(height: 12),
                FilledButton(
                    onPressed: () =>
                        setState(() => _f = Api.i.openGlobalChat()),
                    child: const Text('Qayta urinish')),
              ]),
            ),
          );
        }
        return ChatRoomScreen(chat: s.data!);
      },
    );
  }
}
