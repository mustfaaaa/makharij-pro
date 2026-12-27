class Surah {
  final int number;
  final String nameArabic;
  final String nameEnglish;
  final String meaning;
  final int ayahCount;
  final String revelationPlace;
  final double? lastScore;
  final bool isBookmarked;

  /// Recited at least once. [lastScore] is null for one of which no word could
  /// be judged.
  final bool practised;

  const Surah({
    required this.number,
    required this.nameArabic,
    required this.nameEnglish,
    required this.meaning,
    required this.ayahCount,
    required this.revelationPlace,
    this.lastScore,
    this.isBookmarked = false,
    this.practised = false,
  });

  Surah copyWith({double? lastScore, bool? isBookmarked, bool? practised}) {
    return Surah(
      number: number,
      nameArabic: nameArabic,
      nameEnglish: nameEnglish,
      meaning: meaning,
      ayahCount: ayahCount,
      revelationPlace: revelationPlace,
      lastScore: lastScore ?? this.lastScore,
      isBookmarked: isBookmarked ?? this.isBookmarked,
      practised: practised ?? this.practised,
    );
  }
}
