import 'package:flutter/material.dart';

const _accent = Color(0xFFDB2777);
const _violet = Color(0xFF7C3AED);

/// Instagram'ga yaqin: oq fon, ingichka chiziqlar, bitta rangli urg'u.
ThemeData bazmTheme({required bool dark}) {
  final bg = dark ? Colors.black : Colors.white;
  final fg = dark ? Colors.white : Colors.black;
  final cs = ColorScheme.fromSeed(
    seedColor: _violet,
    brightness: dark ? Brightness.dark : Brightness.light,
  ).copyWith(primary: _accent, surface: bg, onSurface: fg);
  return ThemeData(
    useMaterial3: true,
    colorScheme: cs,
    scaffoldBackgroundColor: bg,
    appBarTheme: AppBarTheme(
        backgroundColor: bg,
        foregroundColor: fg,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle:
            TextStyle(color: fg, fontSize: 20, fontWeight: FontWeight.w800)),
    dividerTheme: DividerThemeData(
        color: dark ? Colors.white12 : Colors.black12, thickness: 0.6, space: 0),
    navigationBarTheme: NavigationBarThemeData(
        backgroundColor: bg,
        elevation: 0,
        height: 56,
        indicatorColor: Colors.transparent,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysHide,
        iconTheme: WidgetStateProperty.resolveWith((s) => IconThemeData(
            size: 28,
            color: s.contains(WidgetState.selected) ? fg : Colors.grey))),
    inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: dark ? const Color(0xFF1C1C1E) : const Color(0xFFF2F2F5),
        border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none)),
    filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
            backgroundColor: _accent,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            minimumSize: const Size.fromHeight(46))),
  );
}
