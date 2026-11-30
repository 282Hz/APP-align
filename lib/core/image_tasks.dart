import 'dart:isolate';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

// These entry points capture only their explicit arguments. Defining closures
// inside service transactions can capture Futures or native PDF/UI handles.
Future<img.Image?> decodeImageInBackground(Uint8List bytes) =>
    Isolate.run(() => img.decodeImage(bytes));

Future<Uint8List> encodePngInBackground(img.Image bitmap) =>
    Isolate.run(() => Uint8List.fromList(img.encodePng(bitmap)));

Future<Uint8List> rotatePngInBackground(Uint8List bytes, int quarterTurns) =>
    Isolate.run(() => Uint8List.fromList(img.encodePng(
      img.copyRotate(img.decodePng(bytes)!, angle:(quarterTurns%4)*90),
    )));

Future<Uint8List> pngToJpegInBackground(Uint8List bytes) =>
    Isolate.run(() => Uint8List.fromList(
      img.encodeJpg(img.decodePng(bytes)!,quality:95),
    ));
