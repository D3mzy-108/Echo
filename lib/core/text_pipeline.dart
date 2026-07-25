/// Turns a hostile WhatsApp message into a clean list of speakable chunks.
/// Pure Dart on purpose — this is the one part of the app that runs under
/// `flutter test` with no device attached.
library;

/// Strips or normalises the things that make TTS unbearable.
class TextSanitizer {
  TextSanitizer._();

  static final _url = RegExp(r'https?://\S+|www\.\S+');

  // Common emoji blocks, variation selectors, flags, keycaps, ZWJ. Not
  // exhaustive — the goal is "TTS stops reading U+1F602", not Unicode purity.
  static final _emoji = RegExp(
    r'[\u{1F000}-\u{1FAFF}\u{2600}-\u{27BF}\u{2B00}-\u{2BFF}'
    r'\u{FE00}-\u{FE0F}\u{1F1E6}-\u{1F1FF}\u{200D}\u{20E3}]',
    unicode: true,
  );

  // "[12/07/25, 14:32] Demilade: " — WhatsApp export/quoted-reply headers.
  static final _waHeader = RegExp(
    r'^\[?\d{1,2}/\d{1,2}(/\d{2,4})?,?\s*\d{1,2}:\d{2}\s*(am|pm)?\]?\s*'
    r'[^:\n]{0,40}:\s*',
    caseSensitive: false,
    multiLine: true,
  );

  static final _repeatPunct = RegExp(r'([!?.,])\1+');

  // Letters only: the plan's \w version would rewrite "1,000,000" → "1,00".
  static final _stretched = RegExp(r'([a-zA-Z])\1{2,}');

  // Collapse horizontal whitespace but keep newlines: chat messages often
  // have no punctuation at all, and the line break is the only sentence
  // boundary the chunker will ever get.
  static final _hSpace = RegExp(r'[ \t\r]+');
  static final _vSpace = RegExp(r'[ \t]*\n[ \t\n]*');

  static String clean(String raw) => raw
      .replaceAll(_waHeader, '')
      .replaceAll(_url, ' link ')
      .replaceAll(_emoji, ' ')
      .replaceAllMapped(_repeatPunct, (m) => m[1]!) // "WHY!!!!" -> "WHY!"
      .replaceAllMapped(_stretched, (m) => '${m[1]}${m[1]}') // "WHYYY"->"WHYY"
      .replaceAll(_hSpace, ' ')
      .replaceAll(_vSpace, '\n')
      .trim();
}

/// Splits on sentence boundaries and hard-caps each chunk below the TTS
/// engine's input limit.
class TextChunker {
  TextChunker._();

  /// Engine limit is ~4000 (TextToSpeech.getMaxSpeechInputLength); leave
  /// headroom.
  static const int maxChars = 3500;

  // Match forward instead of using lookbehind — portable across Dart
  // versions. A sentence is "text up to terminator(s), plus the
  // terminators"; a bare newline also ends a sentence (see sanitizer note).
  static final _sentence = RegExp(r'[^.!?…\n]+[.!?…]*\s*');

  static List<String> chunk(String input) {
    final out = <String>[];
    for (final m in _sentence.allMatches(input)) {
      final s = m.group(0)!.trim();
      if (s.isEmpty) continue;
      if (s.length <= maxChars) {
        out.add(s);
      } else {
        out.addAll(_hardSplit(s));
      }
    }
    return out;
  }

  static List<String> _hardSplit(String s) {
    final parts = <String>[];
    var start = 0;
    while (start < s.length) {
      var end = (start + maxChars).clamp(0, s.length);
      if (end < s.length) {
        // Prefer a soft boundary shortly before the cap.
        final cut = s.lastIndexOf(RegExp(r'[,;:\s]'), end);
        if (cut > start) end = cut + 1;
      }
      final part = s.substring(start, end).trim();
      if (part.isNotEmpty) parts.add(part);
      start = end;
    }
    return parts;
  }
}

/// Android TTS at a comfortable rate lands around 150 words/minute.
Duration estimateSpokenDuration(String text) {
  final words = text.trim().isEmpty
      ? 0
      : text.trim().split(RegExp(r'\s+')).length;
  return Duration(seconds: (words / 2.5).round());
}

/// One-stop shop for the overlay: clean, chunk, estimate.
class PreparedText {
  const PreparedText({
    required this.clean,
    required this.chunks,
    required this.estimate,
  });

  final String clean;
  final List<String> chunks;
  final Duration estimate;

  bool get isEmpty => chunks.isEmpty;

  static PreparedText prepare(String raw) {
    final clean = TextSanitizer.clean(raw);
    return PreparedText(
      clean: clean,
      chunks: TextChunker.chunk(clean),
      estimate: estimateSpokenDuration(clean),
    );
  }
}
