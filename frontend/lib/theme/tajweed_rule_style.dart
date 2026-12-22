import 'package:flutter/material.dart';

import '../models/tajweed_error.dart';
import 'app_colors.dart';

/// How each Tajweed rule marks a word it was broken on.
///
/// Two signals, never one. Colour alone would fail the readers who most need
/// this: roughly one man in twelve cannot separate the red/green end of the
/// palette, and the app is read one-handed in whatever light the reciter
/// happens to be sitting in. So every rule also gets an underline whose
/// *shape* carries the same meaning, and which survives greyscale, a dimmed
/// screen, and a printed screenshot.
///
/// The shapes are chosen to echo the mistake rather than to be merely
/// different from each other:
///
/// | rule    | underline | why |
/// |---------|-----------|-----|
/// | madd    | dashed    | a long stroke — the elongation that was cut short |
/// | ghunnah | wavy      | the nasal hum |
/// | ikhfa   | wavy      | the same hum, over a hidden noon or meem |
/// | shaddah | double    | the letter that should have sounded twice |
/// | idgham  | double    | the letter doubled by the noon it takes in |
/// | harakat | solid     | the vowel mark itself |
/// | makhraj | dotted    | an unsteady letter, off its articulation point |
/// | skipped | struck through | a word that was never said |
///
/// Text has five underlines and there are more rules, so the two pairs that ask
/// for the same thing share one; their colours are far apart in lightness of hue,
/// and the rule's name is one tap away and in the legend.
abstract class TajweedRuleStyle {
  static Color color(TajweedErrorType type) {
    switch (type) {
      case TajweedErrorType.madd:
        return AppColors.ruleMadd;
      case TajweedErrorType.ghunnah:
        return AppColors.ruleGhunnah;
      case TajweedErrorType.ikhfa:
        return AppColors.ruleIkhfa;
      case TajweedErrorType.idgham:
        return AppColors.ruleIdgham;
      case TajweedErrorType.harakat:
        return AppColors.ruleHarakat;
      case TajweedErrorType.shaddah:
        return AppColors.ruleShaddah;
      case TajweedErrorType.makhraj:
        return AppColors.ruleMakhraj;
      case TajweedErrorType.skipped:
        return AppColors.ruleSkipped;
    }
  }

  static TextDecoration decoration(TajweedErrorType type) =>
      type == TajweedErrorType.skipped ? TextDecoration.lineThrough : TextDecoration.underline;

  static TextDecorationStyle decorationStyle(TajweedErrorType type) {
    switch (type) {
      case TajweedErrorType.madd:
        return TextDecorationStyle.dashed;
      case TajweedErrorType.ghunnah:
      case TajweedErrorType.ikhfa:
        return TextDecorationStyle.wavy;
      case TajweedErrorType.idgham:
      case TajweedErrorType.shaddah:
        return TextDecorationStyle.double;
      case TajweedErrorType.makhraj:
        return TextDecorationStyle.dotted;
      case TajweedErrorType.harakat:
      case TajweedErrorType.skipped:
        return TextDecorationStyle.solid;
    }
  }

  /// A one-word hint at what the underline means, for the legend.
  static String shapeHint(TajweedErrorType type) {
    switch (type) {
      case TajweedErrorType.madd:
        return 'dashed';
      case TajweedErrorType.ghunnah:
      case TajweedErrorType.ikhfa:
        return 'wavy';
      case TajweedErrorType.harakat:
        return 'solid';
      case TajweedErrorType.idgham:
      case TajweedErrorType.shaddah:
        return 'double';
      case TajweedErrorType.makhraj:
        return 'dotted';
      case TajweedErrorType.skipped:
        return 'struck out';
    }
  }
}
