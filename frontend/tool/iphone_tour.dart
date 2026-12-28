// The app's own screens, one after another, for Codemagic's iPhone simulator:
// codemagic.yaml takes a picture of each. It needs no account; the learner and
// the numbers are made up. Nothing here is part of the app that is released.
import 'dart:async';
import 'dart:io';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:frontend/app/cubit/hasanah_cubit.dart';
import 'package:frontend/app/cubit/quran_script_cubit.dart';
import 'package:frontend/app/cubit/theme_cubit.dart';
import 'package:frontend/app/cubit/verse_text_size_cubit.dart';
import 'package:frontend/features/ask_ai/presentation/screens/ask_ai_screen.dart';
import 'package:frontend/features/authentication/presentation/screens/login_screen.dart';
import 'package:frontend/features/authentication/presentation/screens/welcome_screen.dart';
import 'package:frontend/features/home/presentation/screens/home_dashboard_screen.dart';
import 'package:frontend/features/profile/presentation/screens/profile_screen.dart';
import 'package:frontend/features/progress/presentation/screens/progress_dashboard_screen.dart';
import 'package:frontend/features/qaida/presentation/screens/qaida_screen.dart';
import 'package:frontend/features/quran/presentation/screens/surah_details_screen.dart';
import 'package:frontend/features/quran/presentation/screens/surah_selection_screen.dart';
import 'package:frontend/features/recitation/presentation/bloc/recitation_cubit.dart';
import 'package:frontend/features/settings/presentation/screens/settings_screen.dart';
import 'package:frontend/features/tajweed_rules/presentation/screens/tajweed_rules_library_screen.dart';
import 'package:frontend/firebase_options.dart';
import 'package:frontend/models/achievement.dart';
import 'package:frontend/models/notification_item.dart';
import 'package:frontend/models/practice_plan_item.dart';
import 'package:frontend/models/progress_point.dart';
import 'package:frontend/models/progress_summary.dart';
import 'package:frontend/models/qari.dart';
import 'package:frontend/models/session_result.dart';
import 'package:frontend/models/user_profile.dart';
import 'package:frontend/services/achievement_service.dart';
import 'package:frontend/services/auth_service.dart';
import 'package:frontend/services/notification_service.dart';
import 'package:frontend/services/practice_plan_service.dart';
import 'package:frontend/services/progress_service.dart';
import 'package:frontend/services/rattil_service.dart';
import 'package:frontend/services/service_locator.dart';
import 'package:frontend/services/session_service.dart';
import 'package:frontend/services/user_service.dart';
import 'package:frontend/theme/app_colors.dart';
import 'package:frontend/theme/app_theme.dart';

final tourStops = <(String, bool, Widget Function())>[
  ('01-welcome', false, () => const WelcomeScreen()),
  ('02-login', false, () => const LoginScreen()),
  ('03-home', false, () => const HomeDashboardScreen()),
  ('04-quran', false, () => const SurahSelectionScreen()),
  ('05-reader', false, () => const SurahDetailsScreen(surahNumber: 112)),
  ('06-rattil', false, () => const AskAiScreen()),
  ('07-qaida', false, () => const QaidaScreen()),
  ('08-progress', false, () => const ProgressDashboardScreen()),
  ('09-profile', false, () => const ProfileScreen()),
  ('10-settings', false, () => const SettingsScreen()),
  ('11-rules', false, () => const TajweedRulesLibraryScreen()),
  ('12-home-dark', true, () => const HomeDashboardScreen()),
  ('13-reader-dark', true, () => const SurahDetailsScreen(surahNumber: 112)),
  ('14-rattil-dark', true, () => const AskAiScreen()),
];

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  await Services.prefs.load();
  useSampleLearner();
  // The script on the Mac reads this file to know which screen is up.
  final sign = File('${Directory.systemTemp.path}/tour.txt');
  runApp(IphoneTour(onStop: (name) => sign.writeAsStringSync(name)));
}

void useSampleLearner() {
  Services.auth = _Auth();
  Services.user = _Users();
  Services.session = _Sessions();
  Services.progress = _Progress();
  Services.practicePlan = _Plan();
  Services.achievement = _Badges();
  Services.notification = _News();
  Services.rattil = _Rattil();
}

class IphoneTour extends StatefulWidget {
  final void Function(String name) onStop;
  const IphoneTour({super.key, required this.onStop});

  @override
  State<IphoneTour> createState() => _IphoneTourState();
}

class _IphoneTourState extends State<IphoneTour> {
  int _at = 0;
  final List<Timer> _timers = [];

  @override
  void initState() {
    super.initState();
    _stop();
  }

  /// Four seconds for a screen to load, then its name, then four for the picture.
  void _stop() {
    _timers.add(Timer(const Duration(seconds: 4), () => widget.onStop(tourStops[_at].$1)));
    _timers.add(Timer(const Duration(seconds: 8), () {
      if (_at == tourStops.length - 1) return widget.onStop('done');
      setState(() => _at++);
      _stop();
    }));
  }

  @override
  void dispose() {
    for (final t in _timers) {
      t.cancel();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final (name, dark, screen) = tourStops[_at];
    AppColors.brightness = dark ? Brightness.dark : Brightness.light;
    return MultiBlocProvider(
      providers: [
        BlocProvider(
          create: (_) => HasanahCubit(
              authUids: const Stream.empty(), currentUid: () => 'sample', loadTotal: (_) async => 1240),
        ),
        BlocProvider(create: (_) => ThemeCubit()),
        BlocProvider(create: (_) => VerseTextSizeCubit()),
        BlocProvider(create: (_) => QuranScriptCubit()),
        BlocProvider(create: (_) => RecitationCubit()),
      ],
      child: MaterialApp(
        key: ValueKey(name),
        debugShowCheckedModeBanner: false,
        theme: AppTheme.build(),
        home: screen(),
      ),
    );
  }
}

class _User implements User {
  @override
  String get uid => 'sample';
  @override
  String? get email => 'amna@example.com';
  @override
  String? get displayName => 'Amna Tariq';
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Auth implements AuthService {
  @override
  User? get currentUser => _User();
  @override
  Stream<User?> get authStateChanges => const Stream.empty();
  @override
  Future<void> initializeGoogleSignIn() async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Users implements UserService {
  final _amna = UserProfile(
      name: 'Amna Tariq', email: 'amna@example.com', level: LearningLevel.beginner, currentStreak: 3,
      overallAccuracy: 88, totalSessions: 5, joinedAt: DateTime(2026, 9), targetSurahs: const ['Al-Mulk']);
  @override
  Future<UserProfile> getCurrentUser() async => _amna;
  @override
  Stream<UserProfile> watchCurrentUser() => Stream.value(_amna);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Sessions implements SessionService {
  static SessionResult _of(int surah, String name, int to) => SessionResult(
      id: 's$surah', surahName: name, surahNumber: surah, dateTime: DateTime(2026, 12, 22), accuracyScore: 90,
      duration: Duration.zero, errors: const [], wordsRecited: 10, totalWords: 10, fromAyah: 1, toAyah: to);
  @override
  Future<List<SessionResult>> getSessions() async => [_of(67, 'Al-Mulk', 5), _of(1, 'Al-Fatihah', 7)];
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Progress implements ProgressService {
  @override
  Future<ProgressSummary> getSummary() async => const ProgressSummary(
      totalSessions: 5, currentStreak: 3, overallAccuracy: 88, surahs: {1: 2, 67: 1, 112: 1, 114: 1});
  @override
  Future<List<ProgressPoint>> getProgressPoints() async => const [];
  @override
  Future<Map<String, double>> getErrorTypeBreakdown() async => const {};
}

class _Plan implements PracticePlanService {
  @override
  Future<List<PracticePlanItem>> getPlan() async => const [];
}

class _Badges implements AchievementService {
  @override
  Future<List<Achievement>> getAchievements() async => const [];
}

class _News implements NotificationService {
  @override
  Future<List<NotificationItem>> getNotifications() async => const [];
}

class _Rattil implements RattilService {
  static Qari _of(String id, String name) => Qari.fromJson({
        'qariId': id, 'nameEnglish': name, 'nameArabic': '', 'availableSurahs': [for (var i = 1; i <= 114; i++) i]});
  @override
  Future<List<Qari>> getQaris() async =>
      [_of('alafasy', 'Mishary Alafasy'), _of('yasser_ad_dussary', 'Yasser Al-Dosari')];
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
