import 'sound_time.dart';
import 'tajweed_error.dart';

/// A word Rattil's teacher wants said, and why it was chosen.
class LessonWord {
  final int surah;
  final int ayah;
  final int wordIndex;
  final String word;
  final TajweedErrorType? rule;

  /// What was told about it last time; empty for a word nobody flagged.
  final String explanation;

  /// The consonant it is practised for, and what was heard for it. Either may
  /// be empty.
  final String letter;
  final String said;

  /// How often it was flagged in the learner's recent recitations.
  final int times;

  const LessonWord({
    required this.surah,
    required this.ayah,
    required this.wordIndex,
    required this.word,
    this.rule,
    this.explanation = '',
    this.letter = '',
    this.said = '',
    this.times = 0,
  });

  factory LessonWord.fromJson(Map<String, dynamic> json) => LessonWord(
        surah: json['surah'] as int,
        ayah: json['ayah'] as int,
        wordIndex: json['word_index'] as int,
        word: json['word'] as String,
        rule: tajweedErrorTypeFromId(json['rule'] as String?),
        explanation: json['explanation'] as String? ?? '',
        letter: json['letter'] as String? ?? '',
        said: json['said'] as String? ?? '',
        times: json['times'] as int? ?? 0,
      );
}

/// Where a lesson's words come from: the learner's own [mistakes]; hard
/// letters, once every mistake was [cleared]; or hard letters because nothing
/// was ever flagged ([starter]).
enum LessonKind { mistakes, cleared, starter }

class TeacherLesson {
  final LessonKind kind;

  /// How many flagged words are waiting in all, these included.
  final int left;

  /// The rule most of them are about, and how many.
  final TajweedErrorType? rule;
  final int ruleCount;
  final List<LessonWord> words;

  const TeacherLesson({required this.kind, required this.words, this.left = 0, this.rule, this.ruleCount = 0});

  factory TeacherLesson.fromJson(Map<String, dynamic> json) => TeacherLesson(
        kind: LessonKind.values.asNameMap()[json['kind']] ?? LessonKind.starter,
        left: json['left'] as int? ?? 0,
        rule: tajweedErrorTypeFromId(json['rule'] as String?),
        ruleCount: json['rule_count'] as int? ?? 0,
        words: [for (final w in json['words'] as List) LessonWord.fromJson(w as Map<String, dynamic>)],
      );
}

/// Only [notYet] says that something was wrong. [unsure] could not be told,
/// [another] was a different word, and in [notHeard] there was no voice.
enum WordOutcome { right, notYet, unsure, another, notHeard }

class WordCheck {
  final WordOutcome outcome;

  /// What was not right, in a sentence. With [WordOutcome.unsure] it is a hint.
  final String message;
  final TajweedErrorType? rule;

  /// The sound it turned on and what was heard for it, where that is known.
  final String sound;
  final String said;
  const WordCheck(this.outcome, {this.message = '', this.rule, this.sound = '', this.said = ''});

  /// A hint about how long a sound is held: the next take is judged with it
  /// in mind.
  bool get isHint => outcome == WordOutcome.unsure && rule != null;

  factory WordCheck.fromJson(Map<String, dynamic> json) => WordCheck(
        switch (json['outcome']) {
          'right' => WordOutcome.right,
          'not_yet' => WordOutcome.notYet,
          'another' => WordOutcome.another,
          'not_heard' => WordOutcome.notHeard,
          _ => WordOutcome.unsure,
        },
        message: json['message'] as String? ?? '',
        rule: tajweedErrorTypeFromId(json['rule'] as String?),
        sound: json['sound'] as String? ?? '',
        said: json['said'] as String? ?? '',
      );
}

/// As much of an ayah as is recited at one go, and when each of its sounds is
/// said in the Qari's recording.
class RecitedPart {
  final int surah;
  final int ayah;

  /// Its first word, without the Basmala, and the next part's; null when the
  /// ayah ends here.
  final int first;
  final int? next;
  final int ayahCount;
  final List<String> words;
  final List<SoundTime> sounds;
  const RecitedPart({
    required this.surah,
    required this.ayah,
    required this.first,
    required this.words,
    required this.sounds,
    required this.ayahCount,
    this.next,
  });

  factory RecitedPart.fromJson(Map<String, dynamic> json) => RecitedPart(
        surah: json['surah'] as int,
        ayah: json['ayah'] as int,
        first: json['first'] as int,
        next: json['next'] as int?,
        ayahCount: json['ayah_count'] as int,
        words: (json['words'] as List).cast<String>(),
        sounds: SoundTime.listFrom(json),
      );
}

/// A run of an ayah's words. [first] counts them without the Basmala.
class AyahPart {
  final int ayah;
  final int first;
  final List<String> words;
  const AyahPart({required this.ayah, required this.first, required this.words});

  factory AyahPart.fromJson(Map<String, dynamic> json) => AyahPart(
        ayah: json['ayah'] as int,
        first: json['first'] as int,
        words: (json['words'] as List).cast<String>(),
      );
}

/// The Qari recites [cue]; the learner goes on with [rest].
class ExamQuestion {
  final AyahPart cue;
  final AyahPart rest;
  const ExamQuestion({required this.cue, required this.rest});
}

class ExamTurn {
  /// How many questions the surah has in all, and the next one, or null when
  /// each was asked.
  final int total;
  final ExamQuestion? question;
  const ExamTurn({required this.total, this.question});

  factory ExamTurn.fromJson(Map<String, dynamic> json) {
    final q = json['question'] as Map<String, dynamic>?;
    return ExamTurn(
      total: json['total'] as int,
      question: q == null
          ? null
          : ExamQuestion(
              cue: AyahPart.fromJson(q['cue'] as Map<String, dynamic>),
              rest: AyahPart.fromJson(q['rest'] as Map<String, dynamic>),
            ),
    );
  }
}

enum Recalled { said, missed, unclear }

class ExamAnswer {
  /// Null when no voice was heard; [message] then says so.
  final List<Recalled>? words;
  final String message;
  const ExamAnswer({this.words, this.message = ''});

  factory ExamAnswer.fromJson(Map<String, dynamic> json) => ExamAnswer(
        message: json['message'] as String? ?? '',
        words: json['heard'] != true
            ? null
            : [
                for (final w in json['words'] as List)
                  Recalled.values.asNameMap()[(w as Map<String, dynamic>)['outcome']] ?? Recalled.unclear,
              ],
      );
}
