// Home, Progress, the bell, signing up and the profile: what each says while
// it waits, when the server or Firebase is away, and to another learner.
import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/app/cubit/hasanah_cubit.dart';
import 'package:frontend/app/cubit/theme_cubit.dart';
import 'package:frontend/app/cubit/verse_text_size_cubit.dart';
import 'package:frontend/core/errors/app_exception.dart';
import 'package:frontend/features/authentication/presentation/screens/login_screen.dart';
import 'package:frontend/features/authentication/presentation/screens/register_screen.dart';
import 'package:frontend/features/authentication/presentation/screens/welcome_screen.dart';
import 'package:frontend/features/home/presentation/screens/home_dashboard_screen.dart';
import 'package:frontend/features/misc/presentation/screens/notifications_screen.dart';
import 'package:frontend/features/profile/presentation/screens/edit_profile_screen.dart';
import 'package:frontend/features/profile/presentation/screens/profile_screen.dart';
import 'package:frontend/features/progress/presentation/screens/progress_dashboard_screen.dart';
import 'package:frontend/features/settings/presentation/screens/help_faq_screen.dart';
import 'package:frontend/features/settings/presentation/screens/settings_screen.dart';
import 'package:frontend/models/achievement.dart';
import 'package:frontend/models/notification_item.dart';
import 'package:frontend/models/practice_plan_item.dart';
import 'package:frontend/models/progress_point.dart';
import 'package:frontend/models/progress_summary.dart';
import 'package:frontend/models/qari.dart';
import 'package:frontend/models/quran_position.dart';
import 'package:frontend/models/session_result.dart';
import 'package:frontend/models/user_profile.dart';
import 'package:frontend/routes/app_router.dart';
import 'package:frontend/routes/route_names.dart';
import 'package:frontend/services/account_watch.dart';
import 'package:frontend/services/achievement_service.dart';
import 'package:frontend/services/auth_service.dart';
import 'package:frontend/services/notification_service.dart';
import 'package:frontend/services/practice_plan_service.dart';
import 'package:frontend/services/progress_service.dart';
import 'package:frontend/services/rattil_service.dart';
import 'package:frontend/services/server_cache.dart';
import 'package:frontend/services/service_locator.dart';
import 'package:frontend/services/session_service.dart';
import 'package:frontend/services/user_service.dart';
import 'package:frontend/shared/widgets/buttons/google_sign_in_button.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _away = AppException('Could not reach the server.');

class _User implements User {
  @override
  final String uid;
  @override
  final String email = 'someone77@mail.test';
  @override
  final String? displayName = null;
  _User(this.uid);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Auth implements AuthService {
  @override
  User? currentUser = _User('amna');
  int google = 0, made = 0, deleted = 0;
  bool deletes = true;
  @override
  Future<void> deleteAccount() async => deletes ? deleted++ : throw _away;
  @override
  Stream<User?> get authStateChanges => const Stream.empty();
  @override
  Future<void> signInWithGoogle() async => google++;
  @override
  Future<void> registerWithEmail({required String name, required String email, required String password}) async => made++;
  @override
  String errorMessageFor(Object error) => 'no';
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Users implements UserService {
  UserProfile? profile;
  Completer<void>? wait;
  bool broken = false;
  final List<(String, bool)> targets = [];

  UserProfile _of(String name) => UserProfile(
      name: name, email: 'someone77@mail.test', level: LearningLevel.beginner, currentStreak: 0,
      overallAccuracy: 0, totalSessions: 0, joinedAt: DateTime(2026, 9), targetSurahs: const ['Al-Mulk']);

  @override
  Future<UserProfile> getCurrentUser() async {
    await wait?.future;
    if (broken) throw Exception('unavailable');
    return _of('Amna Tariq');
  }

  @override
  Stream<UserProfile> watchCurrentUser() => Stream.value(_of('Amna Tariq'));

  @override
  Future<void> setTargetSurah(String name, bool wanted) async {
    if (broken) throw Exception('permission-denied');
    targets.add((name, wanted));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Sessions implements SessionService {
  List<SessionResult> items = const [];
  bool up = true;
  Completer<void>? wait;
  @override
  Future<List<SessionResult>> getSessions() async {
    await wait?.future;
    return up ? items : throw _away;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Progress implements ProgressService {
  @override
  Future<ProgressSummary> getSummary() async => const ProgressSummary(
      totalSessions: 3, currentStreak: 1, overallAccuracy: 80, surahs: {1: 2, 112: 1, 113: 1, 114: 1});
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
  int asked = 0;
  @override
  Future<List<NotificationItem>> getNotifications() async {
    asked++;
    return [
      NotificationItem(
          id: 'achievement_first', title: 'Achievement unlocked', message: 'First recitation',
          type: NotificationType.achievement, dateTime: DateTime(2026, 12, 20)),
    ];
  }
}

class _Rattil implements RattilService {
  bool up = true;
  @override
  Future<List<Qari>> getQaris() async => up
      ? [Qari.fromJson({'qariId': 'yasser_ad_dussary', 'nameEnglish': 'Yasser Al-Dosari', 'nameArabic': 'ياسر', 'availableSurahs': [1]})]
      : throw _away;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

SessionResult _session(int surah, String name, {int? from, int? to, QuranPosition? reached}) => SessionResult(
      id: 's$surah', surahName: name, surahNumber: surah, dateTime: DateTime(2026, 12, 22), accuracyScore: 90,
      duration: Duration.zero, errors: const [], wordsRecited: 10, totalWords: 10,
      fromAyah: from, toAyah: to, reached: reached,
    );

void main() {
  late _Auth auth;
  late _Users users;
  late _Sessions sessions;
  late _News news;
  late _Rattil rattil;
  int? hasanah;

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Services.prefs.load();
    Services.auth = auth = _Auth();
    Services.user = users = _Users();
    Services.session = sessions = _Sessions();
    Services.progress = _Progress();
    Services.practicePlan = _Plan();
    Services.achievement = _Badges();
    Services.notification = news = _News();
    Services.rattil = rattil = _Rattil();
    hasanah = 1240;
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 80));
    }
  }

  void phone(WidgetTester tester, [Size size = const Size(390, 844)]) {
    tester.view.physicalSize = size * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
  }

  Future<void> show(WidgetTester tester, Widget page, {double text = 1}) async {
    await tester.pumpWidget(MultiBlocProvider(
      providers: [
        BlocProvider(
            create: (_) => HasanahCubit(
                authUids: const Stream.empty(),
                currentUid: () => 'amna',
                loadTotal: (_) async => hasanah ?? (throw _away))),
        BlocProvider(create: (_) => ThemeCubit()),
        BlocProvider(create: (_) => VerseTextSizeCubit()),
      ],
      child: MaterialApp(
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true, textScaler: TextScaler.linear(text)),
            child: child!),
        home: page,
      ),
    ));
    await settle(tester);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 13));
  }

  group('Home', () {
    testWidgets('a history that did not load is not a first recitation', (tester) async {
      phone(tester);
      sessions
        ..up = false
        ..items = [_session(67, 'Al-Mulk', from: 1, to: 5)];
      await show(tester, const HomeDashboardScreen());
      expect(find.text('Begin your first recitation'), findsNothing);
      expect(find.text('Start a recitation'), findsOneWidget);
      sessions.up = true;
      await tester.tap(find.text('Try again'));
      await settle(tester);
      expect(find.text('Continue your recitation'), findsOneWidget);
      await close(tester);
    });

    testWidgets('a recitation just finished is on it without starting the app again', (tester) async {
      phone(tester);
      sessions.items = [_session(1, 'Al-Fatihah', from: 1, to: 7)];
      await show(tester, const HomeDashboardScreen());
      sessions
        ..items = [_session(67, 'Al-Mulk', from: 1, to: 5), ...sessions.items]
        ..wait = Completer<void>();
      ServerCache.invalidate();
      await settle(tester);
      expect(find.text('Continue your recitation'), findsOneWidget, reason: 'what was there stays while it asks');
      sessions.wait!.complete();
      await settle(tester);
      expect(find.textContaining('Ayahs 1–5'), findsOneWidget);
      await Services.prefs.setLastRead(18, 10);
      await settle(tester);
      await tester.scrollUntilVisible(find.text('Continue Al-Kahf'), 200, scrollable: find.byType(Scrollable).first);
      await close(tester);
    });

    testWidgets('the side menu reaches Sign out on a short phone', (tester) async {
      phone(tester, const Size(360, 560));
      await show(tester, const HomeDashboardScreen());
      await tester.tap(find.byTooltip('Open menu'));
      await settle(tester);
      expect(tester.getRect(find.text('Sign out')).bottom, lessThan(560));
      await tester.drag(find.text('Settings'), const Offset(0, -300));
      await settle(tester);
      expect(find.text('About'), findsOneWidget);
      await close(tester);
    });

    testWidgets('greets by name, and not by e-mail first', (tester) async {
      phone(tester);
      users.wait = Completer<void>();
      await show(tester, const HomeDashboardScreen());
      expect(find.text('someone77'), findsNothing);
      users.wait!.complete();
      await settle(tester);
      expect(find.text('Amna'), findsOneWidget);
      await close(tester);
    });

    testWidgets('a hasanah total that could not be read is not 0', (tester) async {
      phone(tester);
      hasanah = null;
      await show(tester, const HomeDashboardScreen());
      await tester.scrollUntilVisible(find.text('hasanah'), 200, scrollable: find.byType(Scrollable).first);
      expect(find.text('–'), findsOneWidget);
      await close(tester);
    });

    testWidgets('the bell says when there is something new, unless switched off', (tester) async {
      phone(tester);
      bool dot() => tester
          .widget<Badge>(find.ancestor(of: find.byIcon(Icons.notifications_none_rounded), matching: find.byType(Badge)))
          .isLabelVisible;
      await show(tester, const HomeDashboardScreen());
      expect(dot(), isTrue);
      await Services.prefs.setSeenNotifications('amna', ['achievement_first']);
      await settle(tester);
      expect(dot(), isFalse);
      await close(tester);

      SharedPreferences.setMockInitialValues({'pref.notificationsEnabled': false});
      await Services.prefs.load();
      news.asked = 0;
      await show(tester, const HomeDashboardScreen());
      expect(dot(), isFalse);
      expect(news.asked, 0);
      await close(tester);
    });
  });

  group('Notifications', () {
    testWidgets('are new once', (tester) async {
      phone(tester);
      await show(tester, const NotificationsScreen());
      expect(find.bySemanticsLabel(RegExp('^New')), findsOneWidget);
      await close(tester);
      await show(tester, const NotificationsScreen());
      expect(find.bySemanticsLabel(RegExp('^Achievement unlocked')), findsOneWidget);
      await close(tester);
      // Another learner has not had it.
      auth.currentUser = _User('bilal');
      await show(tester, const NotificationsScreen());
      expect(find.bySemanticsLabel(RegExp('^New')), findsOneWidget);
      await close(tester);
    });

    testWidgets('switched off, are not shown, and can be switched on there', (tester) async {
      phone(tester);
      await Services.prefs.setNotificationsEnabled(false);
      await show(tester, const NotificationsScreen());
      expect(find.text('Notifications are off'), findsOneWidget);
      await tester.tap(find.text('Turn on'));
      await settle(tester);
      expect(find.text('First recitation'), findsOneWidget);
      expect(Services.prefs.notificationsEnabled, isTrue);
      await close(tester);
    });
  });

  testWidgets('Progress counts every surah recited, and tells how far each recitation got', (tester) async {
    phone(tester, const Size(390, 3000));
    sessions.items = [
      _session(2, 'Al-Baqarah', from: 1, to: 286, reached: const QuranPosition(2, 5, word: 3)),
      _session(112, 'Al-Ikhlas', from: 1, to: 6, reached: const QuranPosition(114, 6, word: 3)),
    ];
    await show(tester, const ProgressDashboardScreen());
    expect(find.textContaining('4 of 114 surahs recited'), findsOneWidget);
    expect(find.textContaining('Ayahs 1–5'), findsOneWidget);
    expect(find.textContaining('112:1 – 114:6'), findsOneWidget);
    await close(tester);
  });

  group('Before signing in', () {
    for (final (size, text) in const [(Size(360, 640), 1.0), (Size(360, 640), 1.3), (Size(320, 480), 1.3), (Size(412, 915), 1.0)]) {
      testWidgets('Welcome fits on ${size.width.toInt()}x${size.height.toInt()} with text $text', (tester) async {
        phone(tester, size);
        await show(tester, const WelcomeScreen(), text: text);
        await tester.ensureVisible(find.text('I already have an account'));
        await tester.pump();
        expect(tester.getRect(find.text('I already have an account')).bottom, lessThanOrEqualTo(size.height));
        await close(tester);
      });
    }

    testWidgets('Help opens from Welcome', (tester) async {
      phone(tester);
      auth.currentUser = null;
      await tester.pumpWidget(BlocProvider(
        create: (_) => ThemeCubit(),
        child: MaterialApp.router(routerConfig: appRouter),
      ));
      appRouter.go(RoutePaths.welcome);
      await settle(tester);
      await tester.tap(find.byTooltip('Help'));
      await settle(tester);
      expect(find.byType(HelpFaqScreen), findsOneWidget);
      await close(tester);
    });

    testWidgets('an account is made only once the terms are agreed to, with Google too', (tester) async {
      phone(tester, const Size(390, 1400));
      auth.currentUser = null;
      await show(tester, const RegisterScreen());
      expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isFalse);
      await tester.tap(find.byType(GoogleSignInButton));
      await settle(tester);
      expect(auth.google, 0);
      expect(find.textContaining('Please agree to the Terms'), findsOneWidget);
      await tester.enterText(find.byType(TextField).at(0), 'Amna Tariq');
      await tester.enterText(find.byType(TextField).at(1), 'amna@mail.test');
      await tester.enterText(find.byType(TextField).at(2), 'Aa345678!');
      await tester.tap(find.text('Create account'));
      await settle(tester);
      expect(auth.made, 0);
      await close(tester);
    });

    testWidgets('Login shows the one Google button', (tester) async {
      phone(tester, const Size(390, 1400));
      await show(tester, const LoginScreen());
      expect(find.byType(GoogleSignInButton), findsOneWidget);
      await close(tester);
    });
  });

  group('Profile', () {
    testWidgets('Edit profile says when it cannot load, and tries again', (tester) async {
      phone(tester);
      users.broken = true;
      await show(tester, const EditProfileScreen());
      expect(find.text('Your profile could not load'), findsOneWidget);
      users.broken = false;
      await tester.tap(find.text('Try again'));
      await settle(tester);
      expect(find.text('Amna Tariq'), findsOneWidget);
      expect(find.byIcon(Icons.camera_alt_rounded), findsNothing);
      await close(tester);
    });

    testWidgets('a surah worked towards that is not saved says so', (tester) async {
      phone(tester);
      await show(tester, const ProfileScreen());
      users.broken = true;
      await tester.tap(find.byTooltip('Remove Al-Mulk'));
      await settle(tester);
      expect(find.textContaining('Al-Mulk could not be removed'), findsOneWidget);
      users.broken = false;
      await tester.tap(find.byTooltip('Remove Al-Mulk'));
      await settle(tester);
      expect(users.targets, [('Al-Mulk', false)]);
      await close(tester);
    });

    testWidgets('Settings asks for the reciters again when they did not come', (tester) async {
      phone(tester);
      rattil.up = false;
      await show(tester, const SettingsScreen());
      rattil.up = true;
      await tester.scrollUntilVisible(find.text('Reciter in the reader'), 100, scrollable: find.byType(Scrollable).first);
      await tester.tap(find.text('Reciter in the reader'));
      await settle(tester);
      expect(find.text('Yasser Al-Dosari'), findsOneWidget);
      await close(tester);
    });
  });

  group('Deleting the account', () {
    testWidgets('is asked first, tells a failure, and ends on Welcome', (tester) async {
      phone(tester);
      final router = GoRouter(initialLocation: '/settings', routes: [
        GoRoute(path: '/settings', builder: (c, s) => const SettingsScreen()),
        GoRoute(path: RoutePaths.welcome, builder: (c, s) => const Text('Welcome page')),
      ]);
      addTearDown(router.dispose);
      await tester.pumpWidget(MultiBlocProvider(
        providers: [BlocProvider(create: (_) => ThemeCubit()), BlocProvider(create: (_) => VerseTextSizeCubit())],
        child: MaterialApp.router(routerConfig: router),
      ));
      await settle(tester);
      Future<void> choose(String answer) async {
        await tester.scrollUntilVisible(find.text('Delete account'), 200, scrollable: find.byType(Scrollable).first);
        await settle(tester);
        await tester.tap(find.text('Delete account'));
        await settle(tester);
        await tester.tap(find.text(answer));
        await settle(tester);
      }

      await choose('Keep it');
      expect(auth.deleted, 0);
      auth.deletes = false;
      await choose('Delete');
      expect(find.text('Could not reach the server.'), findsOneWidget);
      expect(find.text('Welcome page'), findsNothing);
      auth.deletes = true;
      await tester.pump(const Duration(seconds: 6));
      await settle(tester);
      await choose('Delete');
      expect(auth.deleted, 1);
      expect(find.text('Welcome page'), findsOneWidget);
      await close(tester);
    });

    test('takes what this phone kept of it, and nothing of anyone else\'s', () async {
      SharedPreferences.setMockInitialValues({
        'qaida.best.amna': '{}', 'qaida.visited.amna': <String>[], 'qaida.best.bilal': '{}', 'pref.themeMode': 'dark',
      });
      await Services.prefs.load();
      await Services.prefs.openedBy('amna');
      await Services.prefs.setLastRead(18, 10);
      await Services.prefs.forgetAccount('amna');
      final left = (await SharedPreferences.getInstance()).getKeys();
      expect(left, {'qaida.best.bilal', 'pref.themeMode'});
    });
  });

  group('Another learner on the phone', () {
    test('does not go on from where the one before was reading', () async {
      await Services.prefs.openedBy('amna');
      await Services.prefs.setLastRead(18, 10);
      await Services.prefs.openedBy('amna');
      expect(Services.prefs.lastRead?.surah, 18);
      await Services.prefs.openedBy('bilal');
      expect(Services.prefs.lastRead, isNull);
    });

    test('is not given what was asked for the one before', () async {
      final before = ServerCache.changes.value;
      AccountWatch.changed('amna');
      expect(ServerCache.changes.value, before);
      AccountWatch.changed('amna');
      AccountWatch.changed(null);
      expect(ServerCache.changes.value, before + 1);
      AccountWatch.changed('bilal');
      expect(ServerCache.changes.value, before + 2);
    });
  });
}
