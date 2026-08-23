import 'package:echo_neural_tts/echo_neural_tts.dart';
import 'package:flutter/material.dart';

void main() => runApp(const ExampleApp());

class ExampleApp extends StatelessWidget {
  const ExampleApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'echo_neural_tts',
        theme: ThemeData(colorSchemeSeed: Colors.indigo),
        home: const VoicesPage(),
      );
}

class VoicesPage extends StatefulWidget {
  const VoicesPage({super.key});

  @override
  State<VoicesPage> createState() => _VoicesPageState();
}

class _VoicesPageState extends State<VoicesPage> {
  /// No rootResolver: the default path_provider root is correct for an app
  /// with a single Flutter engine. Echo overrides it because its overlay
  /// runs in a service-hosted engine where path_provider is dead.
  final _store = NeuralVoiceStore(catalogue: kPiperEnglishVoices);
  final _tts = NeuralTts();

  final _installed = <String>{};
  String? _busyId;
  InstallProgress? _progress;
  String? _error;
  String? _speakingId;
  int _bytes = 0;

  static const _sample =
      'The quick brown fox jumps over the lazy dog. On-device synthesis, no '
      'network, no account, no telemetry.';

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _tts.stop();
    _tts.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final found = <String>{};
    for (final v in _store.catalogue) {
      if (await _store.isInstalled(v)) found.add(v.id);
    }
    final bytes = await _store.installedBytes();
    if (!mounted) return;
    setState(() {
      _installed
        ..clear()
        ..addAll(found);
      _bytes = bytes;
    });
  }

  Future<void> _install(NeuralVoice voice) async {
    setState(() {
      _busyId = voice.id;
      _error = null;
      _progress = const InstallProgress(InstallStage.downloading, 0);
    });
    try {
      await _store.install(
        voice,
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
      );
    } catch (e) {
      if (mounted) setState(() => _error = '${voice.name}: $e');
    } finally {
      if (mounted) {
        setState(() {
          _busyId = null;
          _progress = null;
        });
      }
      await _refresh();
    }
  }

  Future<void> _remove(NeuralVoice voice) async {
    await _store.remove(voice);
    await _refresh();
  }

  Future<void> _speak(NeuralVoice voice) async {
    setState(() {
      _speakingId = voice.id;
      _error = null;
    });
    try {
      final paths = await _store.pathsFor(voice);
      if (paths == null) throw Exception('not installed');
      if (!await _tts.load(paths)) throw Exception('model failed to load');
      final pcm = _tts.synthesize(_sample);
      if (pcm == null) throw Exception('synthesis produced nothing');
      await _tts.play(pcm);
    } catch (e) {
      if (mounted) setState(() => _error = '${voice.name}: $e');
    }
    if (mounted) setState(() => _speakingId = null);
  }

  String get _diskLabel => _bytes == 0
      ? 'Nothing installed'
      : '${(_bytes / (1024 * 1024)).toStringAsFixed(1)} MB on disk';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('echo_neural_tts'),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(28),
          child: Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              '$_diskLabel · runtime ${NeuralTts.isAvailable ? "present" : "absent"}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          if (_error != null)
            Card(
              color: Theme.of(context).colorScheme.errorContainer,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(_error!),
              ),
            ),
          ..._store.catalogue.map(_tile),
        ],
      ),
    );
  }

  Widget _tile(NeuralVoice voice) {
    final installed = _installed.contains(voice.id);
    final busy = _busyId == voice.id;
    final speaking = _speakingId == voice.id;

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(voice.name, style: Theme.of(context).textTheme.titleMedium),
            Text(
              installed ? voice.accent : '${voice.accent} · ${voice.downloadLabel}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            if (busy)
              _ProgressLine(progress: _progress)
            else
              Row(
                children: [
                  if (!installed)
                    FilledButton(
                      onPressed: () => _install(voice),
                      child: const Text('Install'),
                    )
                  else ...[
                    FilledButton(
                      onPressed: speaking ? null : () => _speak(voice),
                      child: Text(speaking ? 'Speaking…' : 'Speak'),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: speaking ? () => _tts.stop() : null,
                      child: const Text('Stop'),
                    ),
                    const Spacer(),
                    IconButton(
                      tooltip: 'Remove',
                      onPressed: () => _remove(voice),
                      icon: const Icon(Icons.delete_outline),
                    ),
                  ],
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class _ProgressLine extends StatelessWidget {
  const _ProgressLine({required this.progress});

  final InstallProgress? progress;

  @override
  Widget build(BuildContext context) {
    final p = progress;
    final label = switch (p?.stage) {
      InstallStage.downloading =>
        'Downloading ${((p?.fraction ?? 0) * 100).round()}%',
      InstallStage.extracting => 'Unpacking — this takes a moment',
      InstallStage.done => 'Ready',
      null => 'Starting…',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LinearProgressIndicator(
          value: p?.stage == InstallStage.downloading ? p?.fraction : null,
        ),
        const SizedBox(height: 6),
        Text(label, style: Theme.of(context).textTheme.bodySmall),
      ],
    );
  }
}
