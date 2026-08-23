import 'voice.dart';

/// Where sherpa-onnx publishes its pre-trained TTS models.
///
/// Override per app (a mirror, or a local server while testing) by passing
/// `baseUrl` to `NeuralVoiceStore`. Assets are `<id>.tar.bz2` under this.
const kSherpaTtsModelBase =
    'https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models';

/// A ready-made catalogue of the three English Piper voices, so a consumer
/// does not have to retype them. Nothing in this package requires it — pass
/// any list of [NeuralVoice] you like.
///
/// Sizes are the real `Content-Length` of each release asset.
const List<NeuralVoice> kPiperEnglishVoices = [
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
