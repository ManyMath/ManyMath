import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:manymath/src/find_replace.dart';

void main() {
  test('finds every occurrence, ignoring case unless asked', () {
    const text = r'Let $x$ be X. Then x+x.';
    expect(findMatches(text, 'x'), const <TextRange>[
      TextRange(start: 5, end: 6),
      TextRange(start: 11, end: 12),
      TextRange(start: 19, end: 20),
      TextRange(start: 21, end: 22),
    ]);
    expect(findMatches(text, 'X', matchCase: true), const <TextRange>[
      TextRange(start: 11, end: 12),
    ]);
    expect(findMatches(text, ''), isEmpty);
    expect(findMatches(text, 'nothing'), isEmpty);
  });

  test('matches do not overlap', () {
    expect(findMatches('aaaa', 'aa'), const <TextRange>[
      TextRange(start: 0, end: 2),
      TextRange(start: 2, end: 4),
    ]);
  });

  test('a query that changes length when lower-cased matches exactly', () {
    // U+0130 lower-cases to two code units.
    expect(findMatches('İstanbul', 'İ'), const <TextRange>[
      TextRange(start: 0, end: 1),
    ]);
  });

  test('replace all rewrites each match and leaves the caret after it', () {
    const value = TextEditingValue(text: r'\alpha + \alpha = 2\alpha');
    final matches = findMatches(value.text, r'\alpha');
    final replaced = replaceAllMatches(value, matches, r'\beta');
    expect(replaced.text, r'\beta + \beta = 2\beta');
    expect(replaced.selection, const TextSelection.collapsed(offset: 22));
  });
}
