import 'package:flutter/material.dart';
import 'api.dart';
import 'screens/auth_screen.dart';
import 'screens/home_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Api.i.init();
  runApp(const BazmApp());
}

class BazmApp extends StatefulWidget {
  const BazmApp({super.key});
  @override
  State<BazmApp> createState() => _BazmAppState();
}

class _BazmAppState extends State<BazmApp> {
  bool _in = Api.i.loggedIn;

  void _set(bool v) => setState(() => _in = v);

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Bazm',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF101010),
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFFC7A45A),
          brightness: Brightness.dark,
          surface: const Color(0xFF1B1B1B),
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF101010),
          foregroundColor: Colors.white,
          centerTitle: false,
        ),
        useMaterial3: true,
      ),
      home: _in
          ? HomeScreen(onLogout: () async {
              await Api.i.logout();
              _set(false);
            })
          : AuthScreen(onDone: () => _set(true)),
    );
  }
}
