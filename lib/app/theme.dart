import 'package:flutter/material.dart';

const photoYellow = Color(0xfff2d34f),
    opticalBlue = Color(0xffa8d8ed),
    graphite = Color(0xff29333d);
// Timote categoryPalette, plus the two Align accents.
const baseColors = <int>[
  0xfff2d34f,
  0xffa8d8ed,
  0xff29333d,
  0xffe0afcb,
  0xffe9b58f,
  0xffddcc8b,
  0xffb9cd95,
  0xff96c4ab,
  0xff8cc6c4,
  0xff98bed8,
  0xffa0ade0,
  0xffb9a4d3,
  0xffb09180,
  0xffffffff,
];
const alignGold = Color(0xfff1e18a);
const motion = Duration(milliseconds: 220);
ThemeData alignTheme(bool dark) {
  final scheme = ColorScheme.fromSeed(
    seedColor: alignGold,
    brightness: dark ? Brightness.dark : Brightness.light,
    primary: dark ? alignGold : const Color(0xff6e5900),
    onPrimary: dark ? const Color(0xff242424) : Colors.white,
    surface: dark ? const Color(0xff303030) : const Color(0xfffffdf7),
    onSurface: dark ? const Color(0xffe5e5e5) : const Color(0xff292721),
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: dark
        ? const Color(0xff242424)
        : const Color(0xfff6f5f0),
    fontFamilyFallback: const [
      'Malgun Gothic',
      'Noto Sans CJK KR',
      'sans-serif',
    ],
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      toolbarHeight: 56,
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        minimumSize: const Size(48, 48),
        foregroundColor: scheme.onSurface,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: photoYellow,
        foregroundColor: graphite,
        minimumSize: const Size(48, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: dark ? const Color(0xff383838) : const Color(0xffefede5),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide.none,
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surface,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
    ),
  );
}
