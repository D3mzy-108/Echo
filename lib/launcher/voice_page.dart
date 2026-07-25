import 'package:echo_native/echo_native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_tts/flutter_tts.dart';

import '../core/voice_settings.dart';

/// Lets the user hear and choose a voice. Two sections: whatever Android
/// already has (instant, free, quality varies enormously by device) and the
/// downloadable neural voices (better prosody, costs a download and CPU).
/// The trade-off is stated plainly and the choice is left to the user.
class VoicePage extends StatefulWidget {
  const VoicePage({super.key});

  @override
  State<VoicePage> createState() => _VoicePageState();
}

class _VoicePageState extends State<VoicePage> {
  final FlutterTts _preview = FlutterTts();

  VoiceSettings _settings = const VoiceSettings();

  /// Grouped by locale: Android exposes a dozen near-identical voices per
  /// language and a flat list of "Aua / Aub / Auc" is unusable.
  Map<String, List<SystemVoice>> _byLocale = const {};
  bool _loading = true;
  String? _previewing;

  static const _sample =
      'Hey, are we still meeting by six? I dropped the address in the group '
      'chat earlier.';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _preview.stop();
    super.dispose();
  }

  Future<void> _load() async {
    final settings = await VoiceSettings.load(fresh: true);
    final voices = await _loadSystemVoices();
    final grouped = <String, List<SystemVoice>>{};
    for (final v in voices) {
      grouped.putIfAbsent(v.locale.replaceAll('_', '-'), () => []).add(v);
    }
    if (!mounted) return;
    setState(() {
      _settings = settings;
      _byLocale = grouped;
      _loading = false;
    });
  }

  Future<List<SystemVoice>> _loadSystemVoices() async {
    try {
      final raw = await _preview.getVoices;
      if (raw is! List) return const [];
      final parsed = raw
          .whereType<Map<Object?, Object?>>()
          .map(SystemVoice.fromMap)
          .whereType<SystemVoice>()
          // The pipeline, the sanitizer and the sample are all English.
          .where((v) => v.locale.toLowerCase().startsWith('en'))
          .toList();

      // Same voice can appear per-locale; keep one row per name.
      final seen = <String>{};
      final unique = parsed.where((v) => seen.add(v.name)).toList();

      // Best first within each locale — this is the whole point of the
      // page. Most devices default to something mid-list.
      unique.sort((a, b) {
        if (a.isLocaleDefault != b.isLocaleDefault) {
          return a.isLocaleDefault ? -1 : 1;
        }
        final byQuality = b.quality.compareTo(a.quality);
        if (byQuality != 0) return byQuality;
        // Offline before online at equal quality.
        if (a.requiresNetwork != b.requiresNetwork) {
          return a.requiresNetwork ? 1 : -1;
        }
        return a.name.compareTo(b.name);
      });
      return unique;
    } catch (_) {
      return const [];
    }
  }

  Future<void> _speakPreview(SystemVoice voice) async {
    setState(() => _previewing = voice.name);
    try {
      await _preview.stop();
      await _preview.setVoice({'name': voice.name, 'locale': voice.locale});
      await _preview.setSpeechRate(_settings.rate);
      await _preview.setPitch(_settings.pitch);
      await _preview.awaitSpeakCompletion(true);
      await _preview.speak(_sample);
    } catch (_) {
      // Voice may refuse (e.g. network voice with no connection).
    }
    if (mounted) setState(() => _previewing = null);
  }

  Future<void> _select(SystemVoice voice) async {
    final next = _settings.copyWith(
      kind: VoiceKind.system,
      systemVoiceName: voice.name,
      systemVoiceLocale: voice.locale,
    );
    await next.save();
    if (!mounted) return;
    setState(() => _settings = next);
    await _speakPreview(voice);
  }

  Future<void> _setRate(double rate) async {
    final next = _settings.copyWith(rate: rate);
    setState(() => _settings = next);
    await next.save();
  }

  bool _isSelected(SystemVoice v) =>
      _settings.kind == VoiceKind.system && _settings.systemVoiceName == v.name;

  /// True when the device has nothing but genuinely poor voices — worth
  /// saying, since the fix is a free download in Android's own settings.
  bool get _onlyBasicVoices {
    final all = _byLocale.values.expand((v) => v);
    return all.isNotEmpty && all.every((v) => v.quality < 300);
  }

  /// Device language first, then the rest alphabetically — a Nigerian
  /// phone should not have to scroll past Australia to find en-NG.
  List<String> get _orderedLocales {
    final deviceTag =
        WidgetsBinding.instance.platformDispatcher.locale.toLanguageTag();
    final keys = _byLocale.keys.toList()
      ..sort((a, b) {
        if (a == deviceTag) return -1;
        if (b == deviceTag) return 1;
        return SystemVoice.localeLabel(a).compareTo(SystemVoice.localeLabel(b));
      });
    return keys;
  }

  /// The locale group holding the current selection, so it opens expanded.
  String? get _selectedLocale {
    if (_settings.kind != VoiceKind.system) return null;
    for (final entry in _byLocale.entries) {
      if (entry.value.any((v) => v.name == _settings.systemVoiceName)) {
        return entry.key;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Voice')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
              children: [
                Text(
                  'Pick a voice and hear it read a sample. Tap any voice to '
                  'preview it.',
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(color: const Color(0xFF64748B)),
                ),
                const SizedBox(height: 24),
                _SpeedControl(rate: _settings.rate, onChanged: _setRate),
                const SizedBox(height: 28),
                _SectionHeader(
                  title: 'On this device',
                  subtitle: 'Free and instant. Already installed — quality '
                      'depends on your phone.',
                ),
                const SizedBox(height: 8),
                if (_byLocale.isEmpty)
                  _EmptyVoices(onInstall: EchoNative.installTtsData)
                else
                  ..._orderedLocales.map(_localeGroup),
                if (_onlyBasicVoices) ...[
                  const SizedBox(height: 8),
                  _Hint(
                    text: 'Your phone only has basic voices installed. '
                        'Android can download better ones for free.',
                    actionLabel: 'Get more voices',
                    onAction: EchoNative.installTtsData,
                  ),
                ],
                const SizedBox(height: 32),
                _SectionHeader(
                  title: 'More natural',
                  subtitle: 'Downloadable neural voices that sound closer to '
                      'a person reading.',
                ),
                const SizedBox(height: 8),
                const _NeuralPlaceholder(),
              ],
            ),
    );
  }

  Widget _localeGroup(String locale) {
    final voices = _byLocale[locale] ?? const <SystemVoice>[];
    final hasSelection = _selectedLocale == locale;
    return Theme(
      // Kill the default expansion divider lines — the design has none.
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        initiallyExpanded: hasSelection,
        tilePadding: EdgeInsets.zero,
        childrenPadding: const EdgeInsets.only(bottom: 8),
        title: Text(
          SystemVoice.localeLabel(locale),
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
        ),
        subtitle: Text(
          hasSelection
              ? '${voices.length} voices · in use'
              : '${voices.length} voices',
          style: TextStyle(
            fontSize: 12,
            color: hasSelection
                ? const Color(0xFF818CF8)
                : const Color(0xFF64748B),
          ),
        ),
        children: [
          for (var i = 0; i < voices.length; i++)
            _voiceTile(voices[i], voices[i].isLocaleDefault ? null : i),
        ],
      ),
    );
  }

  /// [index] numbers the voices within their locale — Android's speaker
  /// codes ("aua", "tpd") mean nothing to a reader.
  Widget _voiceTile(SystemVoice v, int? index) {
    final selected = _isSelected(v);
    final busy = _previewing == v.name;
    final title = index == null ? 'Default voice' : 'Voice ${index + 1}';
    final details = [
      if (v.qualityLabel != null) v.qualityLabel!,
      if (v.requiresNetwork) 'needs internet',
    ];
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 8),
      color: selected ? const Color(0xFFEEF2FF) : const Color(0xFFF8FAFC),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: selected ? const Color(0xFF818CF8) : Colors.transparent,
        ),
      ),
      child: ListTile(
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        onTap: () => _select(v),
        leading: busy
            ? const SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Icon(
                selected
                    ? Icons.check_circle_rounded
                    : Icons.play_circle_outline_rounded,
                color: selected
                    ? const Color(0xFF818CF8)
                    : const Color(0xFF94A3B8),
              ),
        title: Text(title, style: const TextStyle(fontSize: 15)),
        subtitle: details.isEmpty
            ? null
            : Text(
                details.join(' · '),
                style:
                    const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
              ),
      ),
    );
  }
}

class _SpeedControl extends StatelessWidget {
  const _SpeedControl({required this.rate, required this.onChanged});

  final double rate;
  final ValueChanged<double> onChanged;

  // flutter_tts maps 0.5 to Android's normal speaking rate.
  String get _label => switch (rate) {
        < 0.35 => 'Slow',
        < 0.45 => 'Relaxed',
        < 0.6 => 'Normal',
        < 0.75 => 'Brisk',
        _ => 'Fast',
      };

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('Speed', style: Theme.of(context).textTheme.titleSmall),
            Text(
              _label,
              style: const TextStyle(color: Color(0xFF64748B), fontSize: 13),
            ),
          ],
        ),
        Slider(
          value: rate.clamp(0.2, 0.9),
          min: 0.2,
          max: 0.9,
          divisions: 14,
          onChanged: onChanged,
        ),
      ],
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, required this.subtitle});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(
          subtitle,
          style: const TextStyle(fontSize: 13, color: Color(0xFF64748B)),
        ),
      ],
    );
  }
}

class _EmptyVoices extends StatelessWidget {
  const _EmptyVoices({required this.onInstall});

  final VoidCallback onInstall;

  @override
  Widget build(BuildContext context) {
    return _Hint(
      text: 'No voices found. Your phone may not have text-to-speech data '
          'installed yet.',
      actionLabel: 'Install voice data',
      onAction: onInstall,
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint({
    required this.text,
    required this.actionLabel,
    required this.onAction,
  });

  final String text;
  final String actionLabel;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            text,
            style: const TextStyle(fontSize: 13, color: Color(0xFF475569)),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(onPressed: onAction, child: Text(actionLabel)),
          ),
        ],
      ),
    );
  }
}

class _NeuralPlaceholder extends StatelessWidget {
  const _NeuralPlaceholder();

  @override
  Widget build(BuildContext context) {
    return const _Hint(
      text: 'Coming in the next build.',
      actionLabel: '',
      onAction: _noop,
    );
  }

  static void _noop() {}
}
