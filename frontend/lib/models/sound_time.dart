/// When one letter is said in a recording, in seconds from its beginning.
class SoundTime {
  /// Which word of the clip it begins in, from 0.
  final int word;

  /// The letter as it is said: a hidden noon is ن.
  final String letter;
  final double at;

  /// When its vowel begins; null for a letter without one.
  final double? vowelAt;

  /// When the next letter begins, or the voice falls silent.
  final double end;
  const SoundTime({required this.word, required this.letter, required this.at, required this.end, this.vowelAt});

  factory SoundTime.fromJson(Map<String, dynamic> json) => SoundTime(
        word: json['word'] as int,
        letter: json['letter'] as String,
        at: (json['at'] as num).toDouble(),
        vowelAt: (json['vowel_at'] as num?)?.toDouble(),
        end: (json['end'] as num).toDouble(),
      );

  static List<SoundTime> listFrom(Map<String, dynamic> json) =>
      [for (final s in json['sounds'] as List? ?? const []) SoundTime.fromJson(s as Map<String, dynamic>)];
}
