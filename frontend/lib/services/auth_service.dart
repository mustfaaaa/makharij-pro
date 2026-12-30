import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:google_sign_in/google_sign_in.dart';

import 'api_client.dart';
import 'server_cache.dart';
import 'service_locator.dart';

abstract class AuthService {
  Stream<User?> get authStateChanges;
  User? get currentUser;

  Future<void> signInWithEmail({required String email, required String password});
  Future<void> registerWithEmail({required String name, required String email, required String password});

  /// Android/desktop: opens the account picker directly. Not supported on
  /// web — see [initializeGoogleSignIn]/[googleWebSignInCompleted].
  Future<void> signInWithGoogle();

  /// Must resolve before rendering the web-only Google button.
  Future<void> initializeGoogleSignIn();

  /// Emits (or errors) each time the web-rendered Google button completes a
  /// sign-in — already exchanged for a Firebase session by the time it fires.
  Stream<void> get googleWebSignInCompleted;

  Future<void> sendPasswordResetEmail(String email);
  Future<void> signOut();

  /// Deletes the account and all that is kept about it, on the server and on
  /// this phone, and signs out. Throws when the server did not delete it; the
  /// account is then still there and still signed in.
  Future<void> deleteAccount();

  /// Maps a thrown auth error to a user-facing message. Returns an empty
  /// string for a user-initiated cancellation (caller should show nothing).
  String errorMessageFor(Object error);
}

class FirebaseAuthService implements AuthService {
  final FirebaseAuth _auth = FirebaseAuth.instance;
  final GoogleSignIn _googleSignIn = GoogleSignIn.instance;
  bool _googleInitialized = false;

  /// The project's auto-created "Web client" OAuth id (client_type: 3 in
  /// google-services.json).
  static const webClientId = '639830542253-76krmb3ql1numt1fsbfae2qi5drkuol0.apps.googleusercontent.com';

  @override
  Stream<User?> get authStateChanges => _auth.authStateChanges();

  @override
  User? get currentUser => _auth.currentUser;

  @override
  Stream<void> get googleWebSignInCompleted {
    return _googleSignIn.authenticationEvents
        .where((event) => event is GoogleSignInAuthenticationEventSignIn)
        .asyncMap((event) => _completeGoogleSignIn((event as GoogleSignInAuthenticationEventSignIn).user));
  }

  /// On Android the id is given here too: the plugin would look for it among the
  /// app's resources, and the release build does not have it there.
  /// The web takes no server id.
  static ({String? clientId, String? serverClientId}) googleClientIds({
    required bool isWeb,
    required TargetPlatform platform,
  }) =>
      (
        clientId: isWeb ? webClientId : null,
        serverClientId: !isWeb && platform == TargetPlatform.android ? webClientId : null,
      );

  Future<void> _ensureGoogleInitialized() async {
    if (_googleInitialized) return;
    final ids = googleClientIds(isWeb: kIsWeb, platform: defaultTargetPlatform);
    await _googleSignIn.initialize(clientId: ids.clientId, serverClientId: ids.serverClientId);
    _googleInitialized = true;
  }

  @override
  Future<void> initializeGoogleSignIn() => _ensureGoogleInitialized();

  @override
  Future<void> signInWithEmail({required String email, required String password}) async {
    // FLOW-START 07 [Frontend]: Password seedha Firebase check karta hai. Hamare server ko password
    //   kabhi nahi jata.
    //   Agla: 08, app_router.dart
    await _auth.signInWithEmailAndPassword(email: email.trim(), password: password);
  }

  @override
  Future<void> registerWithEmail({required String name, required String email, required String password}) async {
    final trimmedName = name.trim();
    final credential = await _auth.createUserWithEmailAndPassword(email: email.trim(), password: password);
    final user = credential.user!;
    // The account exists from here on. A connection lost now was told as "Something
    // went wrong", and trying again as "An account already exists".
    await Future.wait([
      _quietly(user.updateDisplayName(trimmedName)),
      // Not looked up first: nobody has this id yet, and what is only written is
      // kept on the phone and sent later when there is no connection.
      _quietly(_userDocument(user.uid).set(_newUser(trimmedName, user.email ?? email.trim()), SetOptions(merge: true))),
    ]);
    ServerCache.invalidate();                          // Home opened before the name was there
  }

  static Future<void> _quietly(Future<void> work) async {
    try {
      await work.timeout(const Duration(seconds: 8));
    } catch (_) {
      // The name can be set again in Edit profile.
    }
  }

  @override
  Future<void> signInWithGoogle() async {
    await _ensureGoogleInitialized();
    if (!_googleSignIn.supportsAuthenticate()) {
      throw StateError(
        'Google sign-in needs the rendered Google button on this platform (web) — '
        'use initializeGoogleSignIn()/googleAuthEvents/completeGoogleSignIn instead.',
      );
    }
    final account = await _googleSignIn.authenticate();
    await _completeGoogleSignIn(account);
  }

  Future<void> _completeGoogleSignIn(GoogleSignInAccount account) async {
    final idToken = account.authentication.idToken;
    if (idToken == null) {
      throw StateError('Google sign-in did not return an ID token.');
    }
    final userCredential = await _auth.signInWithCredential(GoogleAuthProvider.credential(idToken: idToken));
    final user = userCredential.user;
    if (user != null) {
      await _quietly(_createUserDocumentIfAbsent(
        uid: user.uid,
        name: user.displayName ?? account.displayName ?? '',
        email: user.email ?? account.email,
      ));
    }
  }

  /// Only writes on first sign-in, so a later name edit is never clobbered
  /// by a repeat Google/email sign-in re-running this method.
  Future<void> _createUserDocumentIfAbsent({required String uid, required String name, required String email}) async {
    final doc = _userDocument(uid);
    final snapshot = await doc.get();
    if (snapshot.exists) return;
    await doc.set(_newUser(name, email));
  }

  DocumentReference<Map<String, dynamic>> _userDocument(String uid) =>
      FirebaseFirestore.instance.collection('users').doc(uid);

  static Map<String, dynamic> _newUser(String name, String email) => {
        if (name.isNotEmpty) 'name': name,
        'email': email,
        'createdAt': FieldValue.serverTimestamp(),
      };

  @override
  Future<void> sendPasswordResetEmail(String email) async {
    await _auth.sendPasswordResetEmail(email: email.trim());
  }

  @override
  Future<void> signOut() async {
    await _auth.signOut();
    if (_googleInitialized) {
      await _googleSignIn.signOut();
    }
  }

  @override
  Future<void> deleteAccount() async {
    final uid = _auth.currentUser?.uid;
    await const ApiClient().delete('/api/v1/account');
    // It is deleted from here on, whatever becomes of the rest.
    try {
      if (uid != null) await Services.prefs.forgetAccount(uid);
      await signOut();
    } catch (_) {}
  }

  @override
  String errorMessageFor(Object error) {
    if (error is FirebaseAuthException) {
      switch (error.code) {
        case 'invalid-email':
          return 'That email address looks invalid.';
        case 'user-disabled':
          return 'This account has been disabled.';
        case 'user-not-found':
        case 'invalid-credential':
          return 'No account found with that email and password.';
        case 'wrong-password':
          return 'Incorrect password.';
        case 'email-already-in-use':
          return 'An account already exists with that email.';
        case 'weak-password':
          return 'Choose a stronger password (at least 6 characters).';
        case 'too-many-requests':
          return 'Too many attempts. Please wait a moment and try again.';
        case 'network-request-failed':
          return 'Network error. Check your connection and try again.';
        default:
          return error.message ?? 'Something went wrong. Please try again.';
      }
    }
    if (error is GoogleSignInException) {
      if (error.code == GoogleSignInExceptionCode.canceled) return '';
      return 'Google sign-in failed: ${error.description ?? error.code}';
    }
    return 'Something went wrong. Please try again.';
  }
}
