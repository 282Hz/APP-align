import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> captureReview(WidgetTester tester,String name) async {
  final output=Platform.environment['UI_REVIEW_DIR'];if(output==null)return;
  await tester.pump();
  final view=tester.binding.renderViews.single;
  final layer=view.debugLayer! as OffsetLayer;
  final saved=await tester.runAsync(()async{
    await Directory(output).create(recursive:true);
    final image=await layer.toImage(view.paintBounds);
    try{
      final bytes=await image.toByteData(format:ui.ImageByteFormat.png);
      if(bytes==null)return false;
      final file=File('$output${Platform.pathSeparator}$name.png');
      await file.writeAsBytes(bytes.buffer.asUint8List(bytes.offsetInBytes,bytes.lengthInBytes));
      return file.lengthSync()>0;
    }finally{image.dispose();}
  });
  expect(saved,isTrue,reason:'Could not capture $name');
}
