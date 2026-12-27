import 'achievement_service.dart';
import 'auth_service.dart';
import 'coach_service.dart';
import 'notification_service.dart';
import 'practice_plan_service.dart';
import 'preferences_service.dart';
import 'progress_service.dart';
import 'rattil_service.dart';
import 'session_service.dart';
import 'surah_service.dart';
import 'tajweed_reference_service.dart';
import 'tajweed_rule_service.dart';
import 'user_service.dart';

/// Simple singleton service locator. Dummy implementations hold in-memory
/// state (bookmarks, generated sessions) that must survive navigation, so
/// every consumer shares one instance per service rather than constructing
/// its own. A DI package (get_it / provider) can replace this without
/// touching call sites once real API-backed services arrive. Those that are not
/// final are replaced in tests, and nowhere else.
abstract class Services {
  static final SurahService surah = AssetSurahService(history: () => session.getSessions());
  static SessionService session = ApiSessionService();
  static final TajweedRuleService tajweedRule = LocalTajweedRuleService();
  static PracticePlanService practicePlan = ApiPracticePlanService();
  static AchievementService achievement = ApiAchievementService();
  static NotificationService notification = ApiNotificationService();
  static UserService user = FirebaseUserService();
  static ProgressService progress = ApiProgressService();
  static AuthService auth = FirebaseAuthService();
  static RattilService rattil = ApiRattilService();
  static final CoachService coach = ApiCoachService();

  /// Per-word Tajweed reference -- what a word *is*, not how it was recited.
  /// Unauthenticated and model-free, so it works on the reading page before
  /// anything has been recorded and on a server with no recogniser loaded.
  static final TajweedReferenceService tajweedReference = ApiTajweedReferenceService();

  /// On-device user preferences (theme, verse size, notifications).
  /// `main()` awaits [PreferencesService.load] before the first frame.
  static final PreferencesService prefs = PreferencesService();
}
