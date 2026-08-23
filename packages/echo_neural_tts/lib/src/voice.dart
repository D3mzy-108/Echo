/// A downloadable on-device neural voice (Piper VITS, run by sherpa-onnx).
///
/// Every one of these is ~64MB to download and ~78MB on disk, because the
/// archive carries espeak-ng's pronunciation data alongside the model. The
/// quality tier barely moves the size, so medium quality is the usual pick.
///
/// This is plain data. The app owns the catalogue — see `kPiperEnglishVoices`
/// for a ready-made one, or build your own list from a manifest you host.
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

  /// Human name for a picker, e.g. "Amy".
  final String name;

  /// Human accent label, e.g. "American English".
  final String accent;

  /// Real `Content-Length` of the release asset, for progress and for
  /// warning the user before they spend it.
  final int downloadBytes;

  /// Archives name the model after the voice minus the framework prefix:
  /// `vits-piper-en_US-amy-medium` → `en_US-amy-medium.onnx`.
  String get modelFileName => '${id.replaceFirst('vits-piper-', '')}.onnx';

  String get downloadLabel =>
      '${(downloadBytes / (1024 * 1024)).round()} MB download';

  @override
  String toString() => 'NeuralVoice($id)';
}

/// Resolved on-disk locations for an installed voice. Only ever handed out
/// when all three exist — see `NeuralVoiceStore.pathsFor`.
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
