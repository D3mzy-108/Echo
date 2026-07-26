import 'dart:async';
import 'dart:io';

import 'package:echo_native/echo_native.dart';
import 'package:flutter/services.dart';

/// A downloadable on-device neural voice (Piper VITS, run by sherpa-onnx).
///
/// Every one of these is ~64MB to download and ~78MB on disk, because the
/// archive carries espeak-ng's pronunciation data alongside the model. The
/// quality tier barely moves the size, so only medium-quality voices are
/// offered.
class NeuralVoice {
  const NeuralVoice({
    required this.id,
    required this.name,
    required this.accent,
    required this.downloadBytes,
  });

  /// sherpa-onnx model id, e.g. `vits-piper-en_US-amy-medium`. Doubles as
  /// the directory name inside the archive.
  final String id;
  final String name;
  final String accent;
  final int downloadBytes;

  /// Overridable so a mirror (or a local server, when testing) can be used
  /// without touching this file:
  /// `--dart-define=ECHO_MODEL_BASE=http://127.0.0.1:8770`
  static const _releaseBase = String.fromEnvironment(
    'ECHO_MODEL_BASE',
    defaultValue:
        'https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models',
  );

  String get url => '$_releaseBase/$id.tar.bz2';

  /// Archives name the model after the voice minus the framework prefix:
  /// `vits-piper-en_US-amy-medium` → `en_US-amy-medium.onnx`.
  String get modelFileName => '${id.replaceFirst('vits-piper-', '')}.onnx';

  String get downloadLabel =>
      '${(downloadBytes / (1024 * 1024)).round()} MB download';
}

/// Sizes are the real Content-Length of each release asset.
const List<NeuralVoice> kNeuralVoices = [
  NeuralVoice(
    id: 'vits-piper-en_US-amy-medium',
    name: 'Amy',
    accent: 'American English',
    downloadBytes: 67200000,
  ),
  NeuralVoice(
    id: 'vits-piper-en_US-lessac-medium',
    name: 'Lessac',
    accent: 'American English',
    downloadBytes: 67100000,
  ),
  NeuralVoice(
    id: 'vits-piper-en_GB-alba-medium',
    name: 'Alba',
    accent: 'British English',
    downloadBytes: 67100000,
  ),
];

/// Resolved on-disk locations for an installed voice.
class NeuralVoicePaths {
  const NeuralVoicePaths({
    required this.model,
    required this.tokens,
    required this.dataDir,
  });

  final String model;
  final String tokens;
  final String dataDir;
}

enum InstallStage { downloading, extracting, done }

class InstallProgress {
  const InstallProgress(this.stage, [this.fraction]);
  final InstallStage stage;

  /// 0..1 while downloading; null when the stage has no measurable progress.
  final double? fraction;
}

/// Downloads and unpacks neural voices into app-private storage.
class NeuralVoiceStore {
  NeuralVoiceStore._();

  static const _install = MethodChannel('echo/install');

  static Future<String?> _root() async {
    final dir = await EchoNative.filesDir();
    return dir == null ? null : '$dir/voices';
  }

  static Future<String?> directoryFor(NeuralVoice voice) async {
    final root = await _root();
    return root == null ? null : '$root/${voice.id}';
  }

  /// A voice counts as installed only if all three pieces sherpa needs are
  /// present — a half-finished extraction must not look usable.
  static Future<NeuralVoicePaths?> pathsFor(NeuralVoice voice) async {
    final dir = await directoryFor(voice);
    if (dir == null) return null;
    final paths = NeuralVoicePaths(
      model: '$dir/${voice.modelFileName}',
      tokens: '$dir/tokens.txt',
      dataDir: '$dir/espeak-ng-data',
    );
    final ok = await File(paths.model).exists() &&
        await File(paths.tokens).exists() &&
        await Directory(paths.dataDir).exists();
    return ok ? paths : null;
  }

  static Future<bool> isInstalled(NeuralVoice voice) async =>
      await pathsFor(voice) != null;

  /// Downloads the archive, unpacks it natively, then deletes the archive.
  /// Throws on failure; the caller shows the message.
  static Future<void> install(
    NeuralVoice voice, {
    void Function(InstallProgress)? onProgress,
  }) async {
    final root = await _root();
    if (root == null) throw Exception('No storage available');
    await Directory(root).create(recursive: true);

    final archivePath = '$root/${voice.id}.tar.bz2';
    final archive = File(archivePath);

    onProgress?.call(const InstallProgress(InstallStage.downloading, 0));
    final client = HttpClient();
    try {
      final request = await client.getUrl(Uri.parse(voice.url));
      final response = await request.close();
      if (response.statusCode != 200) {
        throw Exception('Download failed (${response.statusCode})');
      }
      final total = response.contentLength > 0
          ? response.contentLength
          : voice.downloadBytes;
      var received = 0;
      final sink = archive.openWrite();
      try {
        await for (final chunk in response) {
          sink.add(chunk);
          received += chunk.length;
          onProgress?.call(
            InstallProgress(
              InstallStage.downloading,
              (received / total).clamp(0.0, 1.0),
            ),
          );
        }
      } finally {
        await sink.close();
      }
    } finally {
      client.close();
    }

    onProgress?.call(const InstallProgress(InstallStage.extracting));
    try {
      await _install.invokeMethod<bool>('extractTarBz2', {
        'archive': archivePath,
        'destDir': root,
      });
    } finally {
      // ~64MB of archive is not worth keeping around either way.
      if (await archive.exists()) {
        await archive.delete();
      }
    }

    if (await pathsFor(voice) == null) {
      throw Exception('Install finished but the voice files are missing');
    }
    onProgress?.call(const InstallProgress(InstallStage.done, 1));
  }

  static Future<void> remove(NeuralVoice voice) async {
    final dir = await directoryFor(voice);
    if (dir == null) return;
    final d = Directory(dir);
    if (await d.exists()) await d.delete(recursive: true);
  }

  /// Bytes currently used by installed voices, for the settings UI.
  static Future<int> installedBytes() async {
    final root = await _root();
    if (root == null) return 0;
    final d = Directory(root);
    if (!await d.exists()) return 0;
    var total = 0;
    await for (final f in d.list(recursive: true, followLinks: false)) {
      if (f is File) {
        total += await f.length();
      }
    }
    return total;
  }
}
