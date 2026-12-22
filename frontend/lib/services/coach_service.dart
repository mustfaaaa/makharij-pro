import 'dart:typed_data';

import '../core/audio/wav_encoder.dart';
import '../models/coach.dart';
import 'api_client.dart';

/// Rattil's teacher and examiner. Both are judged by the project's own models
/// on our server; neither uses Gemini.
abstract class CoachService {
  Future<TeacherLesson> lesson();

  /// A word of the Quran with [letter] in it, the learner's own flagged one if
  /// there is one; null when none was found.
  Future<LessonWord?> wordWith(String letter);

  /// [again]: the last take of this word came back with a hint
  /// ([WordCheck.isHint]).
  Future<WordCheck> checkWord(LessonWord word, Uint8List pcm, {bool again = false});

  /// The next question of [surah]; [asked] are the ayat already gone on with.
  Future<ExamTurn> question(int surah, {Iterable<int> asked = const []});
  Future<ExamAnswer> answer(int surah, AyahPart rest, Uint8List pcm);

  /// A Qari's recording of [count] words from [first] on, or null when it
  /// cannot be had. [first] counts as the app shows an ayah, Basmala included,
  /// when [shown], and the ayah's own words otherwise.
  Future<Uint8List?> qari(String qariId, int surah, int ayah, int first, {int count = 1, bool shown = false});

  /// The words to recite next, from [first] of an ayah on, and when each is said
  /// in the recording [qari] gives of them.
  Future<RecitedPart> part(String qariId, int surah, int ayah, {int first = 0});
}

class ApiCoachService implements CoachService {
  final ApiClient _client;
  const ApiCoachService([this._client = const ApiClient()]);

  @override
  Future<TeacherLesson> lesson() async => TeacherLesson.fromJson(await _client.get('/api/v1/rattil/teacher/lesson'));

  @override
  Future<LessonWord?> wordWith(String letter) async {
    final found = TeacherLesson.fromJson(
        await _client.get('/api/v1/rattil/teacher/lesson?letter=${Uri.encodeQueryComponent(letter)}'));
    return found.words.firstOrNull;
  }

  @override
  Future<RecitedPart> part(String qariId, int surah, int ayah, {int first = 0}) async => RecitedPart.fromJson(
      await _client.get('/api/v1/rattil/sounds?surah=$surah&ayah=$ayah&word_index=$first&qari_id=$qariId'));

  @override
  Future<WordCheck> checkWord(LessonWord word, Uint8List pcm, {bool again = false}) async =>
      WordCheck.fromJson(await _client.postAudio('/api/v1/rattil/teacher/word', pcm16ToWav(pcm), fields: {
        'surah': '${word.surah}',
        'ayah': '${word.ayah}',
        'word_index': '${word.wordIndex}',
        'again': '$again',
      }));

  @override
  Future<ExamTurn> question(int surah, {Iterable<int> asked = const []}) async => ExamTurn.fromJson(
      await _client.get('/api/v1/rattil/examiner/question?surah=$surah&asked=${asked.join('%2C')}'));

  @override
  Future<ExamAnswer> answer(int surah, AyahPart rest, Uint8List pcm) async =>
      ExamAnswer.fromJson(await _client.postAudio('/api/v1/rattil/examiner/answer', pcm16ToWav(pcm), fields: {
        'surah': '$surah',
        'ayah': '${rest.ayah}',
        'first': '${rest.first}',
        'count': '${rest.words.length}',
      }));

  @override
  Future<Uint8List?> qari(String qariId, int surah, int ayah, int first, {int count = 1, bool shown = false}) =>
      _client.getBytes('/api/v1/rattil/word?surah=$surah&ayah=$ayah&word_index=$first&word_count=$count'
          '&index_base=${shown ? 'display' : 'ayah'}&qari_id=$qariId');
}
