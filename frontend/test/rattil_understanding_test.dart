// What a message means: a question that only names a surah, "not", "3 times",
// and letters asked about in any words.
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/data/tajweed_rules.dart';
import 'package:frontend/dummy/dummy_surahs.dart';
import 'package:frontend/models/qari.dart';
import 'package:frontend/services/letter_request.dart';
import 'package:frontend/services/rattil_request_parser.dart';

final _parser = RattilRequestParser(
  surahs: dummySurahs,
  qaris: [
    Qari(
      qariId: 'alafasy',
      nameEnglish: 'Mishary Rashid Alafasy',
      nameArabic: 'مشاري راشد العفاسي',
      availableSurahs: [for (var i = 1; i <= 114; i++) i],
    ),
  ],
  rules: tajweedRules,
);

RattilReply _reply(String text) => _parser.decide(_parser.parse(text));

void main() {
  test('a question that names a surah is not a request to hear it', () {
    for (final text in [
      'what does surah kahf teach',
      'fajr ki namaz ka waqt',
      'Fajr ki namaz kab hoti hai',
      'why is surah yaseen called the heart of the Quran?',
      'surah mulk ki fazilat kya hai',
      'how many ayat does al-baqarah have?',
      'what is the meaning of al-fatihah',
      'where was surah maryam revealed',
      'is it good to read al-kahf on friday',
    ]) {
      final reply = _reply(text);
      expect(reply.plays, isFalse, reason: text);
      expect(reply.unread, isTrue, reason: text);
    }
  });

  test('asking to hear one still plays it', () {
    for (final (text, surah) in [
      ('can you recite surah kahf for me please', 18),
      ('surah yaseen', 36),
      ('al-kahf', 18),
      ('surah rehman sunao', 55),
      ('mujhe surah mulk sunao', 67),
      ('i want to listen to surah maryam', 19),
      ('play the cow', 2),
      ('an-naba by alafasy', 78),
      ('Ayat al-Kursi on loop', 2),
      ('سورة الفاتحة', 1),
      ('surah ya sin please', 36),
      ('kahf 1-10', 18),
      ('last two ayat of baqarah', 2),
      ('surah yaseen ki tilawat', 36),
    ]) {
      final reply = _reply(text);
      expect(reply.plays, isTrue, reason: text);
      expect(reply.surah!.number, surah, reason: text);
    }
  });

  test('a greeting before a question is not the whole message', () {
    expect(_reply('Hello, what is madd?').rule?.title, startsWith('Madd'));
    expect(_reply('salam, which surah should I learn first?').unread, isTrue);
    expect(_reply('hello').message, contains('Wa alaikum assalam'));
    expect(_reply('hi rattil').message, contains('Wa alaikum assalam'));
  });

  test('"don\'t" is heard', () {
    for (final text in ["don't play", 'dont play it', 'do not play', 'mat chalao', 'chalao mat']) {
      expect(_reply(text).commands, {RattilCommand.pause}, reason: text);
    }
    expect(_reply("don't stop").commands, {RattilCommand.resume});
    expect(_reply("don't repeat").commands, {RattilCommand.once});
    expect(_reply("don't play al-fatihah").plays, isFalse);
  });

  test('how often is heard', () {
    for (final (text, times) in [
      ('Al-Ikhlas 3 times', 3), ('ayat al-kursi teen baar', 3), ('surah ikhlas twice', 2), ('surah ikhlas 3x', 3), //
    ]) {
      final reply = _reply(text);
      expect(reply.plays, isTrue, reason: text);
      expect(reply.times, times, reason: text);
    }
    for (final (text, times) in [('repeat 3 times', 3), ('3 times', 3), ('do baar chalao', 2), ('repeat it twice', 2)]) {
      final reply = _reply(text);
      expect(reply.controls, isTrue, reason: text);
      expect(reply.times, times, reason: text);
    }
    expect(_reply('repeat').times, isNull);
    expect(_reply('kahf 3').times, isNull);
    expect(_reply('kahf 3').ayahStart, 3);
  });

  test('letters, however they are asked about', () {
    for (final (asked, letters) in [
      ('ق اور ک میں کیا فرق ہے', ['ق', 'ك']),
      ('ص کا مخرج کیا ہے', ['ص']),
      ('ض kaise parhte hain', ['ض']),
      ('how do i say qaaf', ['ق']),
      ('ain kaise ada karte hain', ['ع']),
      ('ع کیسے پڑھتے ہیں', ['ع']),
      ('how do I pronounce haa', ['ح', 'ه']),
      ('makhraj of و', ['و']),
      ('و اور ب میں فرق', ['و', 'ب']),
      ('ما الفرق بين ق و ك', ['ق', 'ك']),
      ('difference between waw and baa', ['و', 'ب']),
      ('alif ka makhraj', ['ا']),
      ('difference between alif and hamza', ['ا', 'ء']),
    ]) {
      expect(lettersAskedAbout(asked).map((l) => l == 'ک' ? 'ك' : l), letters, reason: asked);
      expect(_reply(asked).letters, letters, reason: asked);
      expect(_reply(asked).message, isNotEmpty);
    }
    for (final asked in ['how are you', 'kaise ho', 'surah kaise parhte hain', 'qaf', 'recite qaf']) {
      expect(lettersAskedAbout(asked), isEmpty, reason: asked);
    }
  });

  test('a recitation is named as the app names the surah', () {
    final json = {'qari_id': 'alafasy', 'qari_name': 'x', 'surah': 112, 'surah_name': {'english': 'Al-Ikhlaas'}, 'clips': <Object>[]};
    expect(RecitationResult.fromJson(json).surahNameEnglish, 'Al-Ikhlas');
  });
}
