abstract class RouteNames {
  static const String splash = 'splash';
  static const String onboarding = 'onboarding';
  static const String welcome = 'welcome';
  static const String login = 'login';
  static const String register = 'register';
  static const String forgotPassword = 'forgotPassword';

  static const String home = 'home';
  static const String quran = 'quran';
  static const String askAi = 'askAi';
  static const String teacher = 'teacher';
  static const String examiner = 'examiner';
  static const String follow = 'follow';
  static const String letterPair = 'letterPair';
  static const String letterSteps = 'letterSteps';
  static const String progress = 'progress';
  static const String profile = 'profile';

  static const String surahDetails = 'surahDetails';
  static const String juz = 'juz';
  static const String recitation = 'recitation';
  static const String listening = 'listening';
  static const String processing = 'processing';
  static const String result = 'result';
  static const String detailedFeedback = 'detailedFeedback';

  static const String practicePlan = 'practicePlan';
  static const String statistics = 'statistics';
  static const String achievements = 'achievements';

  static const String tajweedRules = 'tajweedRules';
  static const String qaida = 'qaida';
  static const String qaidaLesson = 'qaidaLesson';
  static const String ruleDetails = 'ruleDetails';
  static const String bookmarks = 'bookmarks';
  static const String search = 'search';
  static const String notifications = 'notifications';

  static const String editProfile = 'editProfile';
  static const String settings = 'settings';
  static const String about = 'about';
  static const String helpFaq = 'helpFaq';
  static const String contact = 'contact';
  static const String terms = 'terms';
  static const String privacy = 'privacy';

  static const String devStyleGuide = 'devStyleGuide';
  static const String devComponents = 'devComponents';
}

abstract class RoutePaths {
  static const String splash = '/splash';
  static const String onboarding = '/onboarding';
  static const String welcome = '/welcome';
  static const String login = '/login';
  static const String register = '/register';
  static const String forgotPassword = '/forgot-password';

  static const String home = '/home';
  static const String quran = '/quran';
  static const String askAi = '/ask-ai';
  static const String teacher = '/teacher';
  static const String examiner = '/examiner';
  static const String follow = '/follow';
  static const String letterPair = '/letters';
  static const String letterSteps = '/letters/steps';
  static const String progress = '/progress';
  static const String profile = '/profile';

  static const String surahDetails = '/surah/:surahNumber';
  static const String juz = '/juz/:juzNumber';
  static const String recitation = '/recitation/:surahNumber';
  static const String listening = '/recitation/:surahNumber/listening';
  static const String processing = '/recitation/:surahNumber/processing';
  static const String result = '/recitation/:surahNumber/result';
  static const String detailedFeedback = '/session/:sessionId/feedback';

  static const String practicePlan = '/practice-plan';
  static const String statistics = '/statistics';
  static const String achievements = '/achievements';

  static const String tajweedRules = '/tajweed-rules';
  static const String qaida = '/qaida';
  static const String qaidaLesson = '/qaida/:lessonId';
  static const String ruleDetails = '/tajweed-rules/:ruleId';
  static const String bookmarks = '/bookmarks';
  static const String search = '/search';
  static const String notifications = '/notifications';

  static const String editProfile = '/profile/edit';
  static const String settings = '/settings';
  static const String about = '/settings/about';
  static const String helpFaq = '/settings/help';
  static const String contact = '/settings/contact';
  static const String terms = '/terms';
  static const String privacy = '/privacy';

  static const String devStyleGuide = '/dev/style-guide';
  static const String devComponents = '/dev/components';

  /// The reader for [number]. [from]/[to] preselect a practice range and
  /// [ayah] scrolls to one ayah; all optional, so existing links still work.
  static String surahDetailsPath(
    int number, {
    int? from,
    int? to,
    int? ayah,
    String? reattemptSessionId,
  }) {
    final query = <String, String>{
      if (from != null) 'from': '$from',
      if (to != null) 'to': '$to',
      if (ayah != null) 'ayah': '$ayah',
      'reattempt': ?reattemptSessionId,
    };
    return Uri(path: '/surah/$number', queryParameters: query.isEmpty ? null : query).toString();
  }

  /// The Quran opened at the start of juz [number], with recitation beginning
  /// there.
  static String juzPath(int number) => '/juz/$number';
  static String recitationPath(int number) => '/recitation/$number';
  static String listeningPath(int number) => '/recitation/$number/listening';
  static String processingPath(int number) => '/recitation/$number/processing';
  static String resultPath(int number) => '/recitation/$number/result';
  static String detailedFeedbackPath(String sessionId) => '/session/$sessionId/feedback';
  static String ruleDetailsPath(String ruleId) => '/tajweed-rules/$ruleId';
  static String examinerPath({String? qariId}) =>
      Uri(path: examiner, queryParameters: qariId == null ? null : {'qari': qariId}).toString();
  static String followPath({String? qariId}) =>
      Uri(path: follow, queryParameters: qariId == null ? null : {'qari': qariId}).toString();
  static String letterPairPath(String first, String second) =>
      Uri(path: letterPair, queryParameters: {'first': first, 'second': second}).toString();
  static String letterStepsPath(String letter) => Uri(path: letterSteps, queryParameters: {'letter': letter}).toString();
  static String qaidaLessonPath(String lessonId) => '/qaida/$lessonId';
}
