import 'package:flutter/material.dart';
import '../api.dart';
import 'chats_screen.dart';
import 'feed_screen.dart';
import 'reels_screen.dart';

class HomeScreen extends StatefulWidget {
  final VoidCallback onLogout;
  const HomeScreen({super.key, required this.onLogout});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    final pages = <Widget>[
      const FeedScreen(),
      const ReelsScreen(),
      const ChatsScreen(mode: 'cinema'),
      const ChatsScreen(mode: 'groups'),
      _Profile(onLogout: widget.onLogout),
    ];
    return Scaffold(
      body: IndexedStack(index: _tab, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), label: 'Bosh sahifa'),
          NavigationDestination(icon: Icon(Icons.play_circle_outline), label: 'Reels'),
          NavigationDestination(icon: Icon(Icons.movie_outlined), label: 'Kino'),
          NavigationDestination(icon: Icon(Icons.groups_outlined), label: 'Guruhlar'),
          NavigationDestination(icon: Icon(Icons.person_outline), label: 'Profil'),
        ],
      ),
    );
  }
}

class _Profile extends StatelessWidget {
  final VoidCallback onLogout;
  const _Profile({required this.onLogout});

  @override
  Widget build(BuildContext context) {
    final u = Api.i.user ?? {};
    return Scaffold(
      appBar: AppBar(title: const Text('Profil')),
      body: ListView(children: [
        ListTile(
          leading: const CircleAvatar(child: Icon(Icons.person)),
          title: Text('${u['display_name'] ?? ''}'),
          subtitle: Text('@${u['username'] ?? ''}'
              '${u['is_owner'] == true ? '  •  Ilova egasi' : ''}'),
        ),
        ListTile(
          leading: const Icon(Icons.cloud_outlined),
          title: const Text('Server'),
          subtitle: Text(Api.i.base),
        ),
        const Divider(),
        ListTile(
          leading: const Icon(Icons.logout),
          title: const Text('Chiqish'),
          onTap: onLogout,
        ),
      ]),
    );
  }
}
