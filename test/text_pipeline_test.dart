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

  group('markdown stripping', () {
    String md(String s) => TextSanitizer.stripMarkdown(s).trim();

    test('emphasis', () {
      expect(md('**bold**'), 'bold');
      expect(md('*italic*'), 'italic');
      expect(md('***both***'), 'both');
      expect(md('__bold__'), 'bold');
      expect(md('_italic_'), 'italic');
      expect(md('~~struck~~'), 'struck');
    });

    test('leaves snake_case and mid-word underscores alone', () {
      expect(md('call read_clipboard now'), 'call read_clipboard now');
      expect(md('a_b_c'), 'a_b_c');
    });

    test('headings, quotes and bullets lose their markers', () {
      expect(md('# Heading'), 'Heading');
      expect(md('### Smaller'), 'Smaller');
      expect(md('> quoted line'), 'quoted line');
      expect(md('- first\n- second'), 'first\nsecond');
      expect(md('* starred\n+ plussed'), 'starred\nplussed');
    });

    test('numbered lists keep their numbers', () {
      // "1." carries meaning when spoken; a leading dash does not.
      expect(md('1. first\n2. second'), '1. first\n2. second');
    });

    test('links and images reduce to their text', () {
      expect(md('see [the docs](https://example.com) now'), 'see the docs now');
      expect(md('![a diagram](img.png)'), 'a diagram');
      expect(md('[label][ref]'), 'label');
    });

    test('code survives without its backticks', () {
      expect(md('run `flutter test` first'), 'run flutter test first');
      expect(md('```dart\nvar x = 1;\n```'), 'var x = 1;');
    });

    test('rules and table pipes', () {
      // stripMarkdown removes the rule line itself; collapsing the blank
      // lines it leaves behind is clean()'s job, not this function's.
      expect(md('above\n\n---\n\nbelow'), isNot(contains('---')));
      expect(md('above\n\n---\n\nbelow'), contains('above'));
      expect(md('above\n\n---\n\nbelow'), contains('below'));
      expect(TextSanitizer.clean('above\n\n---\n\nbelow'), 'above\nbelow');

      expect(md('| a | b |\n|---|---|\n| 1 | 2 |').replaceAll('\n', ' '),
          contains('a, b'));
    });

    test('html tags and escapes', () {
      expect(md('<b>strong</b> text'), 'strong text');
      expect(md(r'literal \*not italic\*'), 'literal *not italic*');
    });

    test('a realistic assistant-written message reads as prose', () {
      const raw = '''
## Summary

Here are the **three** things you asked about:

1. The *first* item, which uses `flutter build`.
2. The second — see [the guide](https://example.com/guide).
3. A ~~dropped~~ revised third point.

> Note: this is **important**.

---

Let me know if that helps!
''';
      final out = TextSanitizer.clean(raw);
      // No markup characters survive into what gets spoken.
      expect(out, isNot(contains('**')));
      expect(out, isNot(contains('##')));
      expect(out, isNot(contains('`')));
      expect(out, isNot(contains('~~')));
      expect(out, isNot(contains('](')));
      expect(out, isNot(contains('---')));
      // The words do survive.
      expect(out, contains('Summary'));
      expect(out, contains('three'));
      expect(out, contains('the guide'));
      expect(out, contains('important'));
      // The bare URL inside the link is gone with the link syntax, so no
      // stray "link" announcement is left behind.
      expect(out, isNot(contains('example.com')));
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
