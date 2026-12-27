import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/shared/ui/mixed_text.dart';

/// Where each of [parts] starts on the line, from the left edge. The parts are
/// looked for one after another, as they are written.
List<double> _places(String line, List<String> parts) {
  final painter = TextPainter(
    text: TextSpan(text: line, style: const TextStyle(fontSize: 16)),
    textDirection: TextDirection.ltr,
  )..layout();
  var from = 0;
  return [
    for (final part in parts)
      () {
        final at = line.indexOf(part, from);
        expect(at, isNonNegative, reason: '$part is missing');
        from = at + part.length;
        return painter
            .getBoxesForSelection(TextSelection(baseOffset: at, extentOffset: from))
            .map((b) => b.left)
            .reduce((a, b) => a < b ? a : b);
      }(),
  ];
}

void main() {
  const makhraj = 'In “ٱلۡمُسۡتَقِيمَ”, “ق” sounded closer to “ك” — listen back and check its articulation point (makhraj).';
  const parts = ['In', 'ٱلۡمُسۡتَقِيمَ', 'ق', 'sounded', 'ك', 'listen'];

  test('without help the letter is drawn before its word', () {
    final at = _places(makhraj, parts);
    expect(at[2], lessThan(at[1]));
  });

  test('the makhraj line is drawn in the order it is written', () {
    final at = _places(inWrittenOrder(makhraj), parts);
    expect(at, [...at]..sort());
  });

  test('straight quotes, as Rattil may write them, are kept in order too', () {
    final at = _places(inWrittenOrder('The letters "ق", "ك" and "ص"'), ['letters', 'ق', 'ك', 'and', 'ص']);
    expect(at, [...at]..sort());
  });

  test('only quoted Arabic is touched, and only once', () {
    for (final line in ['Hold it for “two” counts.', 'بِسۡمِ ٱللَّهِ', '', 'Say "yes", then “no”.']) {
      expect(inWrittenOrder(line), line);
    }
    final once = inWrittenOrder(makhraj);
    expect(inWrittenOrder(once), once);
    expect(once.replaceAll(RegExp('[\u2068\u2069]'), ''), makhraj);
  });
}
