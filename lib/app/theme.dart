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
const alignGold = Color(0xffb59a5d);
const motion = Duration(milliseconds: 220);
ThemeData alignTheme(bool dark) {
  final scheme = ColorScheme.fromSeed(
    seedColor: alignGold,
    brightness: dark ? Brightness.dark : Brightness.light,
    primary: dark ? const Color(0xffd1b779) : const Color(0xff735820),
    onPrimary: dark ? const Color(0xff191b1f) : Colors.white,
    surface: dark ? const Color(0xff30353b) : const Color(0xfffafbfc),
    outline: dark ? const Color(0xff777f87) : const Color(0xffa2aab1),
    outlineVariant: dark ? const Color(0xff505960) : const Color(0xffcdd2d6),
    onSurface: dark ? const Color(0xffe1e5e8) : const Color(0xff384149),
    onSurfaceVariant: dark ? const Color(0xffaeb6be) : const Color(0xff65707a),
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: dark
        ? const Color(0xff25292e)
        : const Color(0xffe8eaec),
    fontFamilyFallback: const [
      'Malgun Gothic',
      'Noto Sans CJK KR',
      'sans-serif',
    ],
    textTheme: TextTheme(
      bodyMedium: TextStyle(fontSize: 14, color: scheme.onSurface),
      bodySmall: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
      titleMedium: TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w600,
        color: scheme.onSurface,
      ),
    ),
    listTileTheme: ListTileThemeData(
      dense: true,
      minTileHeight: 48,
      titleTextStyle: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w400,
        color: scheme.onSurface,
      ),
    ),
    dividerTheme: DividerThemeData(
      color: scheme.outlineVariant,
      thickness: .6,
      space: 1,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: TextStyle(
        fontSize: 17,
        color: scheme.onSurface,
        fontWeight: FontWeight.w600,
      ),
      contentTextStyle: TextStyle(fontSize: 13, color: scheme.onSurface),
    ),
    switchTheme: SwitchThemeData(
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      thumbIcon: WidgetStateProperty.all(const Icon(Icons.circle, size: 14)),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      toolbarHeight: 50,
      titleTextStyle: TextStyle(
        fontSize: 18,
        fontWeight: FontWeight.w600,
        color: scheme.onSurface,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        minimumSize: const Size(48, 48),
        foregroundColor: scheme.onSurface,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: alignGold,
        foregroundColor: graphite,
        minimumSize: const Size(48, 40),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: dark ? const Color(0xff2c3035) : const Color(0xfff7f7f8),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide.none,
      ),
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: alignGold,
      thumbColor: alignGold,
      inactiveTrackColor: scheme.outlineVariant,
      trackHeight: 2,
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surface,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
    ),
  );
}
