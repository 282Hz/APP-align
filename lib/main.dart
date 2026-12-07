import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:pdfrx/pdfrx.dart';

import 'app/theme.dart';
import 'features/workspace/workspace_screen.dart';
import 'services/local_store.dart';
import 'services/pdf_service.dart';
import 'services/workspace_controller.dart';
import 'widgets/panels.dart';
import 'widgets/metal.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  PaintingBinding.instance.imageCache.maximumSizeBytes = 64 * 1024 * 1024;
  PaintingBinding.instance.imageCache.maximumSize = 60;
  try {
    await pdfrxFlutterInitialize();
    final store = await LocalStore.open();
    final data = await store.load();
    final controller = WorkspaceController(data, store: store);
    runApp(AlignApp(controller: controller, pdf: PdfService(store)));
  } catch (error) {
    runApp(
      MaterialApp(
        home: Scaffold(
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: SelectableText(
                'Align Notes를 열지 못했습니다.\n$error\n저장된 원본 파일은 보존되어 있습니다.',
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class AlignApp extends StatelessWidget {
  final WorkspaceController controller;
  final PdfService? pdf;
  const AlignApp({super.key, required this.controller, this.pdf});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) => MaterialApp(
      title: 'Align Notes',
      debugShowCheckedModeBanner: false,
      builder: (context, child) => ToolSizing(
        size: (controller.settings['toolSize'] as num?)?.toDouble() ?? 48,
        child: MetalConnections(child: child!),
      ),
      theme: alignTheme(false),
      darkTheme: alignTheme(true),
      themeMode: controller.dark ? ThemeMode.dark : ThemeMode.light,
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: const [Locale('ko'), Locale('en')],
      locale: const Locale('ko'),
      home: WorkspaceScreen(controller: controller, pdf: pdf),
    ),
  );
}
