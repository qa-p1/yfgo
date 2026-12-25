import 'dart:convert';
import 'dart:io';

import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

import 'errors.dart';
import 'log.dart';
import 'words/words.dart';

/// The words in a picture, read on the device: by ML Kit on phones, by what the system brings on a computer.
Future<String> wordsIn(String path) async {
  if (Platform.isAndroid || Platform.isIOS) {
    final out = StringBuffer();
    for (final script in [
      TextRecognitionScript.latin,
      if (const {'hi', 'mr'}.contains(Words.language)) TextRecognitionScript.devanagiri,
    ]) {
      final r = TextRecognizer(script: script);
      try {
        out.writeln((await r.processImage(InputImage.fromFilePath(path))).text);
      } finally {
        await r.close();
      }
    }
    return out.toString().trim();
  }
  try {
    final r = await _byTheSystem(path);
    if (r != null && r.exitCode == 0) return '${r.stdout}'.trim();
    if (r != null) Log.say('picture', 'reader ended with ${r.exitCode}');
  } on Object catch (e) {
    Log.warn('picture', e);
  }
  throw AppFailure(
    'no-reader',
    Platform.isLinux
        ? w('This computer has no reader for pictures. Install "tesseract" to have one, or type the words here.')
        : w('This computer cannot read pictures. Type the words here.'),
  );
}

Future<ProcessResult?> _byTheSystem(String path) async {
  if (Platform.isLinux) return Process.run('tesseract', [path, '-', '--psm', '11'], stdoutEncoding: utf8);
  if (Platform.isWindows) {
    return Process.run(
      'powershell',
      ['-NoProfile', '-NonInteractive', '-Command', _windows],
      environment: {'YFGO_PICTURE': path},
      stdoutEncoding: utf8,
    );
  }
  if (Platform.isMacOS) return Process.run('osascript', ['-l', 'JavaScript', '-e', _mac, path], stdoutEncoding: utf8);
  return null;
}

/// Windows has a reader in it since Windows 10. The path comes in as a variable, never as a part of the script.
const _windows = r'''
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
Add-Type -AssemblyName System.Runtime.WindowsRuntime
$as = ([System.WindowsRuntimeSystemExtensions].GetMethods() | ? { $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' })[0]
function Await($t, $r) { $n = $as.MakeGenericMethod($r).Invoke($null, @($t)); $n.Wait(-1) | Out-Null; $n.Result }
[Windows.Storage.StorageFile,Windows.Storage,ContentType=WindowsRuntime] | Out-Null
[Windows.Media.Ocr.OcrEngine,Windows.Foundation,ContentType=WindowsRuntime] | Out-Null
[Windows.Graphics.Imaging.BitmapDecoder,Windows.Graphics,ContentType=WindowsRuntime] | Out-Null
$f = Await ([Windows.Storage.StorageFile]::GetFileFromPathAsync($env:YFGO_PICTURE)) ([Windows.Storage.StorageFile])
$s = Await ($f.OpenAsync([Windows.Storage.FileAccessMode]::Read)) ([Windows.Storage.Streams.IRandomAccessStream])
$d = Await ([Windows.Graphics.Imaging.BitmapDecoder]::CreateAsync($s)) ([Windows.Graphics.Imaging.BitmapDecoder])
$b = Await ($d.GetSoftwareBitmapAsync()) ([Windows.Graphics.Imaging.SoftwareBitmap])
$e = [Windows.Media.Ocr.OcrEngine]::TryCreateFromUserProfileLanguages()
$r = Await ($e.RecognizeAsync($b)) ([Windows.Media.Ocr.OcrResult])
$r.Lines | % { $_.Text }
''';

/// macOS reads with its Vision framework.
const _mac = r'''
function run(a) {
  ObjC.import('Vision');
  const h = $.VNImageRequestHandler.alloc.initWithURLOptions($.NSURL.fileURLWithPath(a[0]), $.NSDictionary.dictionary);
  const q = $.VNRecognizeTextRequest.alloc.init;
  q.recognitionLevel = 0;
  h.performRequestsError($.NSArray.arrayWithObject(q), null);
  const l = [], r = q.results;
  for (let i = 0; i < r.count; i++) l.push(ObjC.unwrap(r.objectAtIndex(i).topCandidates(1).objectAtIndex(0).string));
  return l.join('\n');
}
''';
