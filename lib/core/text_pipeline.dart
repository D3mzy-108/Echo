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

  // ── Markdown ────────────────────────────────────────────────────────────
  // Assistant-written text pasted into chat arrives full of markup, and a
  // speech engine reads it literally ("asterisk asterisk important"). These
  // strip the markup and keep the words. Order matters — see stripMarkdown.

  // ```lang ... ``` — drop the fences, keep the code's text. These
  // line-level patterns swallow their own line break, or removing them
  // leaves a blank line behind.
  static final _fence = RegExp(r'^[ \t]*```[^\n]*\r?\n?', multiLine: true);
  // ![alt](url) before [text](url), or the leading ! is orphaned.
  static final _mdImage = RegExp(r'!\[([^\]]*)\]\([^)]*\)');
  static final _mdLink = RegExp(r'\[([^\]]+)\]\((?:[^)]*)\)');
  // [text][ref] and bare [text] reference-style links.
  static final _mdRefLink = RegExp(r'\[([^\]]+)\]\[[^\]]*\]');
  // Emphasis: ***x*** / **x** / *x* / ___x___ / __x__ / _x_ / ~~x~~.
  // Underscores require a word boundary so snake_case survives intact.
  static final _mdStars = RegExp(r'(\*{1,3})(\S(?:.*?\S)?)\1', dotAll: true);
  static final _mdUnders = RegExp(r'(?<![A-Za-z0-9_])(_{1,3})(\S(?:.*?\S)?)\1(?![A-Za-z0-9_])', dotAll: true);
  static final _mdStrike = RegExp(r'~~(.+?)~~', dotAll: true);
  static final _mdInlineCode = RegExp(r'`([^`\n]+)`');
  // Leading block markers, per line.
  static final _mdHeading = RegExp(r'^[ \t]*#{1,6}[ \t]+', multiLine: true);
  static final _mdQuote = RegExp(r'^[ \t]*>[ \t]?', multiLine: true);
  // Bullets go (they read as "dash"); numbers stay, they carry meaning.
  static final _mdBullet = RegExp(r'^[ \t]*[-*+][ \t]+', multiLine: true);
  static final _mdRule =
      RegExp(r'^[ \t]*(?:[-*_][ \t]*){3,}$\r?\n?', multiLine: true);
  // |---|:--:| separator rows, then the remaining cell pipes.
  static final _mdTableSep = RegExp(
    r'^[ \t]*\|?[ \t]*:?-{2,}:?[ \t]*(?:\|[ \t]*:?-{2,}:?[ \t]*)+\|?[ \t]*$\r?\n?',
    multiLine: true,
  );
  static final _mdTableCell = RegExp(r'[ \t]*\|[ \t]*');
  static final _htmlTag = RegExp(r'</?[A-Za-z][A-Za-z0-9-]*(?:\s[^>]*)?/?>');
  static final _mdEscape = RegExp(r'\\([\\`*_{}\[\]()#+\-.!~>|])');
  // Sentinel used to hide escaped punctuation from the emphasis patterns.
  static final _mdRestore = RegExp('\u0000(\\d+)\u0001');

  /// Removes markdown markup while keeping the words. Not a parser — a
  /// best-effort cleaner aimed at what actually turns up in chat messages.
  static String stripMarkdown(String input) {
    // Escapes are handled first, but the character has to be hidden rather
    // than unescaped: turning `\*` into `*` here would just feed the
    // emphasis patterns a delimiter the author explicitly escaped.
    final hidden = input.replaceAllMapped(
      _mdEscape,
      (m) => '\u0000${m[1]!.codeUnitAt(0)}\u0001',
    );

    final stripped = hidden
        // Fences first so their contents are treated as ordinary text.
        .replaceAll(_fence, '')
        .replaceAll(_mdRule, '')
        .replaceAll(_mdTableSep, '')
        .replaceAllMapped(_mdImage, (m) => m[1] ?? '')
        .replaceAllMapped(_mdLink, (m) => m[1]!)
        .replaceAllMapped(_mdRefLink, (m) => m[1]!)
        .replaceAll(_mdHeading, '')
        .replaceAll(_mdQuote, '')
        .replaceAll(_mdBullet, '')
        .replaceAllMapped(_mdStrike, (m) => m[1]!)
        .replaceAllMapped(_mdStars, (m) => m[2]!)
        .replaceAllMapped(_mdUnders, (m) => m[2]!)
        .replaceAllMapped(_mdInlineCode, (m) => m[1]!)
        .replaceAll(_htmlTag, '')
        // Table cells become commas so the row still reads as a list.
        .replaceAll(_mdTableCell, ', ');

    return stripped.replaceAllMapped(
      _mdRestore,
      (m) => String.fromCharCode(int.parse(m[1]!)),
    );
  }

  static final _repeatPunct = RegExp(r'([!?.,])\1+');

  // Letters only: the plan's \w version would rewrite "1,000,000" → "1,00".
  static final _stretched = RegExp(r'([a-zA-Z])\1{2,}');

  // Collapse horizontal whitespace but keep newlines: chat messages often
  // have no punctuation at all, and the line break is the only sentence
  // boundary the chunker will ever get.
  static final _hSpace = RegExp(r'[ \t\r]+');
  static final _vSpace = RegExp(r'[ \t]*\n[ \t\n]*');

  static String clean(String raw) => stripMarkdown(raw.replaceAll(_waHeader, ''))
      // After markdown, so [text](url) has already yielded its label and
      // only genuinely bare URLs are left to announce.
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
