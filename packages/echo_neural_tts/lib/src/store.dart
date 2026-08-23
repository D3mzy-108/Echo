import 'dart:async';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'catalogue.dart';
import 'platform.dart';
import 'voice.dart';

/// Downloads and unpacks neural voices into app-private storage.
///
/// Deliberately imports no `sherpa_onnx`: an app can depend on this half
/// alone, and the boundary is asserted by a test so it stays that way.
///
/// Voices land at `<root>/<subdirectory>/<voice id>/`.
class NeuralVoiceStore {
  NeuralVoiceStore({
    required this.catalogue,
    this.baseUrl = kSherpaTtsModelBase,
    this.subdirectory = 'voices',
    Future<String?> Function()? rootResolver,
  }) : _rootResolver = rootResolver ?? _defaultRoot;

  /// The voices this app offers. Supplied by the app, not by the package —
  /// otherwise adding a voice would mean releasing the package.
  final List<NeuralVoice> catalogue;

  /// Release host. Assets are read as `$baseUrl/<id>.tar.bz2`.
  final String baseUrl;

  /// Folder under the storage root that holds installed voices.
  final String subdirectory;

  final Future<String?> Function() _rootResolver;

  /// `path_provider` is channel-based, so it is dead inside a service-hosted
  /// Flutter engine. Apps with a background engine should pass their own
  /// `rootResolver` instead of relying on this.
  static Future<String?> _defaultRoot() async =>
      (await getApplicationSupportDirectory()).path;

  NeuralVoice? byId(String? id) {
    if (id == null) return null;
    for (final v in catalogue) {
      if (v.id == id) return v;
    }
    return null;
  }

  String urlFor(NeuralVoice voice) => '$baseUrl/${voice.id}.tar.bz2';

  Future<String?> _root() async {
    final dir = await _rootResolver();
    return dir == null ? null : '$dir/$subdirectory';
  }

  Future<String?> directoryFor(NeuralVoice voice) async {
    final root = await _root();
    return root == null ? null : '$root/${voice.id}';
  }

  /// A voice counts as installed only if all three pieces sherpa needs are
  /// present — a half-finished extraction must not look usable.
  Future<NeuralVoicePaths?> pathsFor(NeuralVoice voice) async {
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

  Future<bool> isInstalled(NeuralVoice voice) async =>
      await pathsFor(voice) != null;

  /// Downloads the archive, unpacks it natively, then deletes the archive.
  /// Throws on failure; the caller shows the message.
  Future<void> install(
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
      final request = await client.getUrl(Uri.parse(urlFor(voice)));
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
      await NeuralTtsPlatform.extractTarBz2(
        archive: archivePath,
        destDir: root,
      );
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

  Future<void> remove(NeuralVoice voice) async {
    final dir = await directoryFor(voice);
    if (dir == null) return;
    final d = Directory(dir);
    if (await d.exists()) await d.delete(recursive: true);
  }

  /// Bytes currently used by installed voices, for a settings UI.
  Future<int> installedBytes() async {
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
