import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

/// Where an item's Qari recording comes from.
enum QaidaAudioSource {
  /// A recording made for the Qaida (a letter or syllable is in no ayah), in
  /// the backend's static/qaida folder. It may not have been added yet.
  qaida,

  /// The words cut from a Qari's recitation of the ayah, which the backend
  /// holds for Al-Fatihah and surahs 101-114.
  word,
}

/// A place in the Quran: [word] is the index `/rattil/word` takes (0-based,
/// Basmala excluded), [count] how many words from there.
class QuranRef {
  final int surah;
  final int ayah;
  final int word;
  final int count;
  const QuranRef(this.surah, this.ayah, this.word, this.count);
}

class QaidaItem {
  final String id;

  /// What the learner reads, in Uthmani script.
  final String text;

  /// How it sounds, in plain Latin letters.
  final String reading;
  final String? nameAr;
  final List<String> makhraj;

  /// The Tajweed rule the item shows, when it has one (madd, ghunnah ...).
  final String? rule;

  /// Beats to hold, for a madd.
  final int? counts;
  final String? note;
  final QuranRef? quran;
  final QaidaAudioSource audio;

  const QaidaItem({
    required this.id,
    required this.text,
    required this.reading,
    required this.makhraj,
    required this.audio,
    this.nameAr,
    this.rule,
    this.counts,
    this.note,
    this.quran,
  });

  /// Whether [text] carries a khari zer (U+0656) or an ulta pesh (U+0657).
  ///
  /// The KFGQPC Hafs font behind the Quran style reuses both code points for
  /// its own open tanween, so it draws a khari zer as two zer and an ulta pesh
  /// as a tanween. That is right for a Quran word taken from the Hafs text, and
  /// wrong for a Qaida drill written with the standard Unicode marks.
  bool get usesStandingMarks => quran == null && (text.contains('ٖ') || text.contains('ٗ'));

  factory QaidaItem.fromJson(Map<String, dynamic> j) {
    final q = j['quran'] as Map<String, dynamic>?;
    return QaidaItem(
      id: j['id'] as String,
      text: j['text'] as String,
      reading: (j['reading'] as String?) ?? '',
      nameAr: j['nameAr'] as String?,
      makhraj: [for (final m in (j['makhraj'] as List? ?? const [])) m as String],
      rule: j['rule'] as String?,
      counts: (j['counts'] as num?)?.toInt(),
      note: j['note'] as String?,
      quran: q == null
          ? null
          : QuranRef((q['surah'] as num).toInt(), (q['ayah'] as num).toInt(), (q['word'] as num).toInt(),
              (q['count'] as num? ?? 1).toInt()),
      audio: j['audio'] == 'word' ? QaidaAudioSource.word : QaidaAudioSource.qaida,
    );
  }
}

class QaidaLesson {
  final String id;

  /// The lesson's number in the book; null for a mashq (practice) lesson.
  final int? number;
  final bool mashq;
  final String title;
  final String subtitle;
  final String intro;

  /// What to do on "Your turn", e.g. "Say the letter's name, as the Qari does."
  final String say;
  final List<QaidaItem> items;

  const QaidaLesson({
    required this.id,
    required this.number,
    required this.mashq,
    required this.title,
    required this.subtitle,
    required this.intro,
    required this.say,
    required this.items,
  });

  factory QaidaLesson.fromJson(Map<String, dynamic> j) => QaidaLesson(
        id: j['id'] as String,
        number: (j['number'] as num?)?.toInt(),
        mashq: j['mashq'] == true,
        title: j['title'] as String,
        subtitle: j['subtitle'] as String,
        intro: j['intro'] as String,
        say: j['say'] as String,
        items: [for (final i in j['items'] as List) QaidaItem.fromJson(i as Map<String, dynamic>)],
      );
}

class QaidaStage {
  final String id;
  final String title;

  /// "Stage 1" ...
  final String label;
  final List<QaidaLesson> lessons;
  const QaidaStage({required this.id, required this.title, required this.label, required this.lessons});

  factory QaidaStage.fromJson(Map<String, dynamic> j) => QaidaStage(
        id: j['id'] as String,
        title: j['title'] as String,
        label: j['label'] as String,
        lessons: [for (final l in j['lessons'] as List) QaidaLesson.fromJson(l as Map<String, dynamic>)],
      );
}

/// The Noorani Qaida's lessons, in the book's order, from the bundled
/// assets/qaida/qaida.json (built by scripts/build_qaida_content.py).
class QaidaContent {
  final List<QaidaStage> stages;
  QaidaContent(this.stages) : lessons = [for (final s in stages) ...s.lessons];

  /// Every lesson, in order, across the stages.
  final List<QaidaLesson> lessons;

  QaidaLesson? lesson(String id) => lessons.where((l) => l.id == id).firstOrNull;

  /// The lesson after [lesson], or null for the last.
  QaidaLesson? after(QaidaLesson lesson) {
    final i = lessons.indexOf(lesson);
    return i < 0 || i + 1 >= lessons.length ? null : lessons[i + 1];
  }

  QaidaStage stageOf(QaidaLesson lesson) => stages.firstWhere((s) => s.lessons.contains(lesson));

  static Future<QaidaContent>? _loading;

  static Future<QaidaContent> load() => _loading ??= () async {
        final raw = jsonDecode(await rootBundle.loadString('assets/qaida/qaida.json')) as Map<String, dynamic>;
        return QaidaContent([for (final s in raw['stages'] as List) QaidaStage.fromJson(s as Map<String, dynamic>)]);
      }();
}
