/// [harakat]: a zabar, zer or pesh said as another. The rest are the Tajweed
/// rules by name. Every screen lists them in this order.
enum TajweedErrorType { makhraj, harakat, madd, ghunnah, ikhfa, idgham, shaddah, skipped }

extension TajweedErrorTypeLabel on TajweedErrorType {
  String get label {
    switch (this) {
      case TajweedErrorType.makhraj:
        return 'Makhraj';
      case TajweedErrorType.harakat:
        return 'Harakat';
      case TajweedErrorType.ghunnah:
        return 'Ghunnah';
      case TajweedErrorType.ikhfa:
        return 'Ikhfa';
      case TajweedErrorType.idgham:
        return 'Idgham';
      case TajweedErrorType.shaddah:
        return 'Shaddah';
      case TajweedErrorType.madd:
        return 'Madd';
      case TajweedErrorType.skipped:
        return 'Skipped';
    }
  }

  /// Wire id used by the backend's word-level analysis -- must stay in sync
  /// with backend/app/tajweed_diff.py.
  String get id => name;
}

/// Maps the backend's `error_type` string onto the enum. Returns null for
/// null/unknown ids rather than throwing, so a server that later adds a new
/// rule category doesn't crash an older client.
TajweedErrorType? tajweedErrorTypeFromId(String? id) {
  if (id == null) return null;
  for (final type in TajweedErrorType.values) {
    if (type.id == id) return type;
  }
  return null;
}

class TajweedError {
  final String word;

  /// The word's surah. Null: the one the session began in.
  final int? surahNumber;
  final int ayahNumber;
  final TajweedErrorType type;
  final String explanation;

  /// The reciter said that they had said it right.
  final bool disputed;

  const TajweedError({
    required this.word,
    this.surahNumber,
    required this.ayahNumber,
    required this.type,
    required this.explanation,
    this.disputed = false,
  });
}
