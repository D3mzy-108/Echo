import 'package:shared_preferences/shared_preferences.dart';

/// Which synthesis path a selected voice belongs to.
enum VoiceKind {
  /// Android's own TextToSpeech engine — instant, free, quality varies
  /// wildly by device.
  system,

  /// On-device neural model run through sherpa-onnx. Better prosody, costs
  /// a download and CPU time.
  neural,
}

/// The user's voice choice, shared between the launcher (where it is
/// picked) and the overlay (where it is used). Those are two separate
/// Flutter engines with separate memory, so this travels through
/// shared_preferences rather than a provider.
class VoiceSettings {
  const VoiceSettings({
    this.kind = VoiceKind.system,
    this.systemVoiceName,
    this.systemVoiceLocale,
    this.neuralModelId,
    this.rate = 0.5,
    this.pitch = 1.0,
  });

  final VoiceKind kind;

  /// Android voice identity is the (name, locale) pair — flutter_tts's
  /// setVoice wants both.
  final String? systemVoiceName;
  final String? systemVoiceLocale;

  /// Id of a downloaded neural model (see NeuralVoiceCatalog).
  final String? neuralModelId;

  /// flutter_tts scale: 0.5 is Android's normal speaking rate, not half.
  final double rate;
  final double pitch;

  static const _kKind = 'echo.voice.kind';
  static const _kName = 'echo.voice.name';
  static const _kLocale = 'echo.voice.locale';
  static const _kNeural = 'echo.voice.neural';
  static const _kRate = 'echo.rate';
  static const _kPitch = 'echo.pitch';

  /// [fresh] forces a reload from disk first. The overlay engine holds its
  /// own SharedPreferences cache, so without it the overlay keeps serving
  /// the values it read at startup and voice changes appear to do nothing.
  static Future<VoiceSettings> load({bool fresh = false}) async {
    final prefs = await SharedPreferences.getInstance();
    if (fresh) await prefs.reload();
    return VoiceSettings(
      kind: prefs.getString(_kKind) == 'neural'
          ? VoiceKind.neural
          : VoiceKind.system,
      systemVoiceName: prefs.getString(_kName),
      systemVoiceLocale: prefs.getString(_kLocale),
      neuralModelId: prefs.getString(_kNeural),
      rate: prefs.getDouble(_kRate) ?? 0.5,
      pitch: prefs.getDouble(_kPitch) ?? 1.0,
    );
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kKind, kind == VoiceKind.neural ? 'neural' : 'sys');
    await prefs.setDouble(_kRate, rate);
    await prefs.setDouble(_kPitch, pitch);
    await _set(prefs, _kName, systemVoiceName);
    await _set(prefs, _kLocale, systemVoiceLocale);
    await _set(prefs, _kNeural, neuralModelId);
  }

  static Future<void> _set(
    SharedPreferences prefs,
    String key,
    String? value,
  ) async {
    if (value == null) {
      await prefs.remove(key);
    } else {
      await prefs.setString(key, value);
    }
  }

  VoiceSettings copyWith({
    VoiceKind? kind,
    String? systemVoiceName,
    String? systemVoiceLocale,
    String? neuralModelId,
    double? rate,
    double? pitch,
  }) {
    return VoiceSettings(
      kind: kind ?? this.kind,
      systemVoiceName: systemVoiceName ?? this.systemVoiceName,
      systemVoiceLocale: systemVoiceLocale ?? this.systemVoiceLocale,
      neuralModelId: neuralModelId ?? this.neuralModelId,
      rate: rate ?? this.rate,
      pitch: pitch ?? this.pitch,
    );
  }
}

/// A voice offered by Android's own TTS engine.
class SystemVoice {
  const SystemVoice({
    required this.name,
    required this.locale,
    this.quality = 300,
    this.requiresNetwork = false,
  });

  final String name;
  final String locale;

  /// Android's Voice.QUALITY_* scale: 100 very low … 500 very high.
  final int quality;
  final bool requiresNetwork;

  /// Parse one entry from flutter_tts's getVoices. Keys and value types
  /// differ across engine versions, so everything is read defensively.
  static SystemVoice? fromMap(Map<Object?, Object?> map) {
    final name = map['name']?.toString();
    final locale = map['locale']?.toString();
    if (name == null || locale == null) return null;
    return SystemVoice(
      name: name,
      locale: locale,
      quality: _int(map['quality']) ?? 300,
      requiresNetwork: _truthy(map['network_required']),
    );
  }

  static int? _int(Object? v) =>
      v is int ? v : int.tryParse(v?.toString() ?? '');

  static bool _truthy(Object? v) {
    if (v is bool) return v;
    final s = v?.toString().toLowerCase();
    return s == '1' || s == 'true';
  }

  /// The engine's own default for a locale, usually named "…-language".
  bool get isLocaleDefault =>
      name.toLowerCase().endsWith('-language') ||
      name.toLowerCase() == locale.toLowerCase();

  /// Android voice ids are machine-ish ("en-us-x-tpd-network") and the
  /// speaker code carries no meaning for a user, so callers number the
  /// voices within a locale instead. This is only a fallback.
  String get rawSpeakerCode {
    final m = RegExp(r'x[-_]([a-z0-9]+)').firstMatch(name.toLowerCase());
    return m?.group(1) ?? name;
  }

  String? get qualityLabel => switch (quality) {
        >= 500 => 'Very high quality',
        >= 400 => 'High quality',
        >= 200 && < 300 => 'Low quality',
        < 200 => 'Very low quality',
        // "Normal" is the default for nearly every voice; saying so on every
        // row is noise.
        _ => null,
      };

  /// Human name for a BCP-47-ish locale tag, for the handful of English
  /// variants Android ships. Falls back to the tag itself.
  static String localeLabel(String locale) {
    final tag = locale.replaceAll('_', '-');
    const names = {
      'en-US': 'English (United States)',
      'en-GB': 'English (United Kingdom)',
      'en-NG': 'English (Nigeria)',
      'en-IN': 'English (India)',
      'en-AU': 'English (Australia)',
      'en-CA': 'English (Canada)',
      'en-IE': 'English (Ireland)',
      'en-NZ': 'English (New Zealand)',
      'en-ZA': 'English (South Africa)',
      'en-GH': 'English (Ghana)',
      'en-KE': 'English (Kenya)',
      'en-SG': 'English (Singapore)',
      'en-PH': 'English (Philippines)',
      'en-BD': 'English (Bangladesh)',
      'en-PK': 'English (Pakistan)',
    };
    return names[tag] ?? names['$tag-'] ?? tag;
  }
}
