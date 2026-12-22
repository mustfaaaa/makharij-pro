import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/models/tajweed_error.dart';
import 'package:frontend/shared/ui/tajweed_marks.dart';
import 'package:frontend/theme/app_colors.dart';
import 'package:frontend/theme/tajweed_rule_style.dart';

double _contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return (x > y ? x + 0.05 : y + 0.05) / (x > y ? y + 0.05 : x + 0.05);
}

void main() {
  test('every rule the server names is known to the app', () {
    // backend/app/tajweed_diff.py
    for (final id in ['madd', 'ghunnah', 'ikhfa', 'idgham', 'shaddah', 'makhraj', 'harakat', 'skipped']) {
      expect(tajweedErrorTypeFromId(id)?.id, id);
    }
    expect(TajweedErrorType.values.length, 8);
    expect(tajweedErrorTypeFromId('a rule from a later server'), isNull);
  });

  for (final brightness in Brightness.values) {
    test('each rule has its own readable colour, name and wording ($brightness)', () {
      final before = AppColors.brightness;
      addTearDown(() => AppColors.brightness = before);
      AppColors.brightness = brightness;
      final rules = TajweedErrorType.values;
      expect(rules.map(TajweedRuleStyle.color).toSet().length, rules.length);
      expect(rules.map((r) => r.label).toSet().length, rules.length);
      expect(rules.map(TajweedCopy.headline).toSet().length, rules.length);
      expect(rules.map(TajweedCopy.fallbackBody).toSet().length, rules.length);
      for (final r in rules) {
        expect(_contrast(TajweedRuleStyle.color(r), AppColors.surface), greaterThanOrEqualTo(4.5), reason: r.label);
      }
      // Two rules that share an underline must differ clearly in hue.
      for (final a in rules) {
        for (final b in rules) {
          if (a.index >= b.index ||
              TajweedRuleStyle.decoration(a) != TajweedRuleStyle.decoration(b) ||
              TajweedRuleStyle.decorationStyle(a) != TajweedRuleStyle.decorationStyle(b)) {
            continue;
          }
          final apart = (HSLColor.fromColor(TajweedRuleStyle.color(a)).hue -
                  HSLColor.fromColor(TajweedRuleStyle.color(b)).hue)
              .abs();
          expect(apart > 180 ? 360 - apart : apart, greaterThan(60), reason: '${a.label} and ${b.label}');
        }
      }
    });
  }
}
