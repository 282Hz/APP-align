import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart'
    as ml;

class OcrLine {
  final String text;
  final Rect rect;
  const OcrLine(this.text, this.rect);
}

/// Both engines run on device. Windows uses installed OS recognition languages;
/// Android bundles the Korean/Latin ML Kit model with the application.
class OcrService {
  Future<List<OcrLine>> recognize(String path) async {
    if (Platform.isAndroid) {
      final recognizer = ml.TextRecognizer(
        script: ml.TextRecognitionScript.korean,
      );
      try {
        final text = await recognizer.processImage(
          ml.InputImage.fromFilePath(path),
        );
        return [
          for (final block in text.blocks)
            for (final line in block.lines)
              OcrLine(line.text, line.boundingBox),
        ];
      } finally {
        await recognizer.close();
      }
    }
    if (Platform.isWindows) {
      final script = _windows.replaceFirst(
        '__IMAGE_PATH__',
        path.replaceAll("'", "''"),
      );
      final encoded = base64Encode(
        Uint8List.fromList(
          script.codeUnits.expand((v) => [v & 255, v >> 8]).toList(),
        ),
      );
      final result = await Process.run('powershell.exe', [
        '-NoLogo',
        '-NoProfile',
        '-NonInteractive',
        '-WindowStyle',
        'Hidden',
        '-EncodedCommand',
        encoded,
      ]);
      if (result.exitCode != 0)
        throw StateError('Windows OCR: ${result.stderr}');
      final output = result.stdout.toString().trim();
      if (output.isEmpty) return [];
      final decoded = jsonDecode(output),
          lines = decoded is List ? decoded : [decoded];
      return [
        for (final line in lines)
          OcrLine(
            line['text'] as String,
            Rect.fromLTWH(
              (line['x'] as num).toDouble(),
              (line['y'] as num).toDouble(),
              (line['w'] as num).toDouble(),
              (line['h'] as num).toDouble(),
            ),
          ),
      ];
    }
    return [];
  }
}

const _windows = r'''
$ErrorActionPreference='Stop'
[Console]::OutputEncoding=[Text.UTF8Encoding]::new($false)
Add-Type -AssemblyName System.Runtime.WindowsRuntime
[Windows.Storage.StorageFile,Windows.Storage,ContentType=WindowsRuntime] | Out-Null
[Windows.Graphics.Imaging.BitmapDecoder,Windows.Graphics.Imaging,ContentType=WindowsRuntime] | Out-Null
[Windows.Graphics.Imaging.SoftwareBitmap,Windows.Graphics.Imaging,ContentType=WindowsRuntime] | Out-Null
[Windows.Media.Ocr.OcrEngine,Windows.Media.Ocr,ContentType=WindowsRuntime] | Out-Null
$asTask=([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object { $_.Name -eq 'AsTask' -and $_.IsGenericMethod -and $_.GetParameters().Count -eq 1 })[0]
function Await($operation,$type) { return $asTask.MakeGenericMethod($type).Invoke($null,@($operation)).GetAwaiter().GetResult() }
$file=Await ([Windows.Storage.StorageFile]::GetFileFromPathAsync('__IMAGE_PATH__')) ([Windows.Storage.StorageFile])
$stream=Await ($file.OpenReadAsync()) ([Windows.Storage.Streams.IRandomAccessStreamWithContentType])
try {
  $decoder=Await ([Windows.Graphics.Imaging.BitmapDecoder]::CreateAsync($stream)) ([Windows.Graphics.Imaging.BitmapDecoder])
  $bitmap=Await ($decoder.GetSoftwareBitmapAsync()) ([Windows.Graphics.Imaging.SoftwareBitmap])
  try {
    $engine=[Windows.Media.Ocr.OcrEngine]::TryCreateFromUserProfileLanguages()
    if (!$engine) { throw 'No Windows OCR language is installed.' }
    $recognized=Await ($engine.RecognizeAsync($bitmap)) ([Windows.Media.Ocr.OcrResult])
    $lines=@(foreach ($line in $recognized.Lines) {
      $left=[double]::PositiveInfinity; $top=[double]::PositiveInfinity; $right=0; $bottom=0
      foreach ($word in $line.Words) { $r=$word.BoundingRect; $left=[Math]::Min($left,$r.X); $top=[Math]::Min($top,$r.Y); $right=[Math]::Max($right,$r.X+$r.Width); $bottom=[Math]::Max($bottom,$r.Y+$r.Height) }
      if ($line.Words.Count -gt 0) { @{ text=$line.Text; x=$left; y=$top; w=$right-$left; h=$bottom-$top } }
    })
    ConvertTo-Json -InputObject $lines -Depth 5 -Compress
  } finally { $bitmap.Dispose() }
} finally { $stream.Dispose() }
''';
