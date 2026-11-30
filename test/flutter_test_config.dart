import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
Future<void> testExecutable(FutureOr<void> Function() main) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  if(Platform.isWindows){
    final file=File(r'C:\Windows\Fonts\malgun.ttf');
    if(await file.exists()){
      final bytes=await file.readAsBytes();
      for(final name in ['Malgun Gothic','Roboto']){
        final loader=FontLoader(name)..addFont(Future.value(ByteData.sublistView(bytes)));await loader.load();
      }
    }
  }
  await main();
}
