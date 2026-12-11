import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _ReviewBinding extends AutomatedTestWidgetsFlutterBinding {
  @override
  bool get disableShadows => false;
}

Future<void> testExecutable(FutureOr<void> Function() main) async {
  if (Platform.environment.containsKey('UI_REVIEW_DIR')) {
    _ReviewBinding();
  } else {
    TestWidgetsFlutterBinding.ensureInitialized();
  }
  final reviewFont = Platform.environment['UI_REVIEW_FONT'];
  if (Platform.isWindows || reviewFont != null) {
    final windows = Platform.environment['WINDIR'] ?? r'C:\Windows';
    final file = File(reviewFont ?? '$windows/Fonts/malgun.ttf');
    if (await file.exists()) {
      final bytes = await file.readAsBytes();
      // Match Timote's review harness: load the actual icon assets and replace
      // FlutterTest/Ahem aliases so custom-painted text can be reviewed too.
      final manifest =
          jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
      final families = <String>{};
      for (final font in manifest) {
        final name = font['family'] as String;
        families.add(name);
        final loader = FontLoader(name);
        for (final asset in font['fonts'] as List) {
          loader.addFont(rootBundle.load(asset['asset'] as String));
        }
        await loader.load();
      }
      if (Platform.isWindows) {
        final emoji = File('$windows/Fonts/seguiemj.ttf');
        if (await emoji.exists()) {
          final bytes = await emoji.readAsBytes();
          final emojiLoader = FontLoader('Segoe UI Emoji')
            ..addFont(Future.value(ByteData.sublistView(bytes)));
          await emojiLoader.load();
        }
      }
      for (final name in [
        'Malgun Gothic',
        'Noto Sans CJK KR',
        'Roboto',
        'sans-serif',
        'serif',
        'monospace',
        'Ahem',
        'FlutterTest',
      ]) {
        if (families.contains(name)) continue;
        final loader = FontLoader(name)
          ..addFont(Future.value(ByteData.sublistView(bytes)));
        await loader.load();
      }
    }
  }
  await main();
}
