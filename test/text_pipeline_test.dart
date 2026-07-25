import 'package:echo/core/text_pipeline.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('TextSanitizer', () {
    test('replaces URLs with "link"', () {
      expect(
        TextSanitizer.clean('check https://example.com/x?y=1 out'),
        'check link out',
      );
      expect(TextSanitizer.clean('see www.foo.bar now'), 'see link now');
    });

    test('strips emoji', () {
      expect(TextSanitizer.clean('so funny 😂😂😂 right'), 'so funny right');
      expect(TextSanitizer.clean('🇳🇬 flag and ✨ sparkle'), 'flag and sparkle');
    });

    test('collapses repeated punctuation', () {
      expect(TextSanitizer.clean('WHY!!!!!'), 'WHY!');
      expect(TextSanitizer.clean('what????'), 'what?');
    });

    test('shortens stretched words but leaves numbers alone', () {
      expect(TextSanitizer.clean('WHYYYYY'), 'WHYY');
      expect(TextSanitizer.clean('okayyyy sure'), 'okayy sure');
      expect(TextSanitizer.clean('1,000,000 naira'), '1,000,000 naira');
    });

    test('strips WhatsApp export headers', () {
      const raw = '[12/07/25, 14:32] Demilade: the actual message';
      expect(TextSanitizer.clean(raw), 'the actual message');
    });

    test('keeps newlines as boundaries but collapses other whitespace', () {
      expect(
        TextSanitizer.clean('line one   \t x\n\n\nline two'),
        'line one x\nline two',
      );
    });

    test('empty input stays empty', () {
      expect(TextSanitizer.clean(''), '');
      expect(TextSanitizer.clean('   \n \t '), '');
    });
  });

  group('TextChunker', () {
    test('one word', () {
      expect(TextChunker.chunk('hello'), ['hello']);
    });

    test('splits on sentence boundaries', () {
      final chunks = TextChunker.chunk('One. Two! Three? Four…');
      expect(chunks, ['One.', 'Two!', 'Three?', 'Four…']);
    });

    test('splits on newlines when there is no punctuation', () {
      final chunks = TextChunker.chunk('first thought\nsecond thought');
      expect(chunks, ['first thought', 'second thought']);
    });

    test('12,000-char wall produces only sub-limit chunks', () {
      final wall = List.generate(400, (i) => 'word$i').join(' ') * 6;
      final chunks = TextChunker.chunk(wall);
      expect(chunks, isNotEmpty);
      for (final c in chunks) {
        expect(c.length, lessThanOrEqualTo(TextChunker.maxChars));
        expect(c.trim(), isNotEmpty);
      }
    });

    test('single unbroken 5,000-char token still gets hard-split', () {
      final blob = 'x' * 5000;
      final chunks = TextChunker.chunk(blob);
      expect(chunks, isNotEmpty);
      expect(chunks.every((c) => c.length <= TextChunker.maxChars), isTrue);
      expect(chunks.join().length, 5000);
    });

    test('empty input produces no chunks', () {
      expect(TextChunker.chunk(''), isEmpty);
    });
  });

  group('estimateSpokenDuration', () {
    test('150 words is about a minute', () {
      final text = List.filled(150, 'word').join(' ');
      expect(estimateSpokenDuration(text).inSeconds, 60);
    });

    test('empty is zero', () {
      expect(estimateSpokenDuration(''), Duration.zero);
    });
  });

  group('PreparedText end to end', () {
    test('emoji-only message comes out empty', () {
      final p = PreparedText.prepare('😂😂🔥🔥✨');
      expect(p.isEmpty, isTrue);
    });

    test('realistic group-chat message', () {
      const raw = '''
[12/07/25, 14:32] Demilade: GUYS!!! you wont belieeeeve what happened 😂😂
check this out https://example.com/thread?id=42
so basically the meeting that was supposed to start at 9 started at 11:45,
and the projector didnt work AT ALLLLL.
''';
      final p = PreparedText.prepare(raw);
      expect(p.isEmpty, isFalse);
      expect(p.clean, isNot(contains('http')));
      expect(p.clean, isNot(contains('😂')));
      expect(p.clean, isNot(contains('!!!')));
      expect(p.clean, contains('link'));
      expect(p.chunks.every((c) => c.length <= TextChunker.maxChars), isTrue);
      expect(p.estimate, greaterThan(Duration.zero));
    });
  });
}
