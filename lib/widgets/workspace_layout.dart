import 'dart:math' as math;

import 'package:flutter/material.dart';

class WorkspaceLayout {
  WorkspaceLayout(Size viewport, {double toolSize = 48, double textScale = 1})
    : tier = viewport.shortestSide >= 840 ? 2 : viewport.shortestSide >= 600 ? 1 : 0,
      extra = ((toolSize - 48) / 2).clamp(0.0, 8.0),
      textExtra = ((textScale - 1) * 14).clamp(0.0, 14.0);

  final int tier;
  final double extra, textExtra;
  bool get tablet => tier > 0;
  double get header => const [50.0, 56.0, 60.0][tier];
  double get hit => const [48.0, 52.0, 56.0][tier];
  double get headerIcon => const [22.0, 24.0, 26.0][tier];
  double get pathFont => tablet ? 16 : 14;
  double get tabs => const [40.0, 48.0, 52.0][tier];
  double get primary => hit + textExtra;
  double get secondary => const [64.0, 74.0, 80.0][tier] + extra + textExtra;
  double get cell => const [72.0, 84.0, 96.0][tier] + extra;
  double get icon => const [26.0, 32.0, 36.0][tier] + extra / 2;
  double get label => const [13.0, 15.0, 16.0][tier];
  double get special => const [52.0, 62.0, 68.0][tier] + extra;
  double get gap => const [5.0, 7.0, 8.0][tier];
  double get specialGap => const [6.0, 8.0, 10.0][tier];
  double get edge => tablet ? 16 : 12;
  double get radius => tablet ? 13 : 11;
  double get fit => tablet ? 56 : 48;
  double get title => const [18.0, 20.0, 22.0][tier];
  double get padding => const [12.0, 16.0, 20.0][tier];
  double get rail => cell * 2 + gap + special + specialGap;
  double get dockHeight => primary + secondary + gap + special + specialGap;
  double get fitBottom => math.max(tablet ? 232.0 : 204.0, dockHeight + edge * 2);
}
