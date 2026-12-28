import '../dummy/dummy_surahs.dart';

class Qari {
  final String qariId;
  final String nameEnglish;
  final String nameArabic;
  final List<int> availableSurahs;

  /// How much of the Quran this reciter has recorded, as the lists say it.
  String get coverage => switch (availableSurahs.length) {
        >= 114 => 'Whole Quran',
        1 => '1 surah',
        final n => '$n surahs',
      };

  const Qari({
    required this.qariId,
    required this.nameEnglish,
    required this.nameArabic,
    required this.availableSurahs,
  });

  factory Qari.fromJson(Map<String, dynamic> json) {
    return Qari(
      qariId: json['qariId'] as String,
      nameEnglish: json['nameEnglish'] as String,
      nameArabic: json['nameArabic'] as String,
      availableSurahs: (json['availableSurahs'] as List).cast<int>(),
    );
  }
}

class RecitationClip {
  final int ayah;
  final String url;
  const RecitationClip({required this.ayah, required this.url});

  factory RecitationClip.fromJson(Map<String, dynamic> json) {
    return RecitationClip(ayah: json['ayah'] as int, url: json['url'] as String);
  }
}

class RecitationResult {
  final String qariId;
  final String qariName;
  final int surah;
  final String surahNameEnglish;
  final List<RecitationClip> clips;

  const RecitationResult({
    required this.qariId,
    required this.qariName,
    required this.surah,
    required this.surahNameEnglish,
    required this.clips,
  });

  factory RecitationResult.fromJson(Map<String, dynamic> json) {
    final surah = json['surah'] as int;
    return RecitationResult(
      qariId: json['qari_id'] as String,
      qariName: json['qari_name'] as String,
      surah: surah,
      // As the rest of the app writes it.
      surahNameEnglish: surah >= 1 && surah <= dummySurahs.length ? dummySurahs[surah - 1].nameEnglish : 'Surah $surah',
      clips: (json['clips'] as List).map((c) => RecitationClip.fromJson(c as Map<String, dynamic>)).toList(),
    );
  }
}
