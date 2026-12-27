import '../../models/user_profile.dart';
import '../../services/service_locator.dart';

/// Email of the signed-in account (whatever the person entered at login /
/// signup), or empty when no one is signed in.
String currentUserEmail() {
  final email = Services.auth.currentUser?.email;
  if (email != null && email.trim().isNotEmpty) return email.trim();
  return '';
}

/// The part of the signed-in email before the '@': the fallback display name
/// when no profile name is known.
String currentUserName() {
  final email = currentUserEmail();
  final at = email.indexOf('@');
  return at > 0 ? email.substring(0, at) : email;
}

/// Single-letter avatar initial derived from the display name.
String currentUserInitial() {
  final name = currentUserName();
  return name.isNotEmpty ? name[0].toUpperCase() : 'M';
}

/// The first name to greet someone by: the name they gave (Firestore profile,
/// then Firebase Auth), else their email prefix. While the profile is still
/// [loading] nothing takes that place: the email was shown first, and a moment
/// later the name.
String greetingName(UserProfile? profile, {bool loading = false}) {
  final name = profile?.name.trim() ?? '';
  if (name.isNotEmpty) return name.split(RegExp(r'\s+')).first;
  final authName = Services.auth.currentUser?.displayName?.trim() ?? '';
  if (authName.isNotEmpty) return authName.split(RegExp(r'\s+')).first;
  return loading ? '' : currentUserName();
}
