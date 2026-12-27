import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../routes/route_names.dart';
import '../../../services/service_locator.dart';
import '../feedback/app_snackbar.dart';
import 'google_sign_in_button.dart';
import 'google_web_button.dart';

/// Google, for signing in and for signing up: the same account either way.
///
/// On the web a button of our own cannot open Google's window (see
/// GoogleSignIn.supportsAuthenticate): Google's own button is shown there, and
/// what it did is heard of afterwards.
class GoogleAccess extends StatefulWidget {
  /// Why it cannot go on yet, such as terms still to be agreed to. Shown when
  /// the button is tapped; null when nothing is in the way.
  final String? notYet;
  const GoogleAccess({super.key, this.notYet});

  @override
  State<GoogleAccess> createState() => _GoogleAccessState();
}

class _GoogleAccessState extends State<GoogleAccess> {
  bool _loading = false;
  bool _webReady = false;
  StreamSubscription<void>? _webSignIns;

  @override
  void initState() {
    super.initState();
    if (!kIsWeb) return;
    Services.auth.initializeGoogleSignIn().then((_) {
      if (mounted) setState(() => _webReady = true);
    }, onError: _failed);
    _webSignIns = Services.auth.googleWebSignInCompleted.listen((_) => _done(), onError: _failed);
  }

  @override
  void dispose() {
    _webSignIns?.cancel();
    super.dispose();
  }

  void _done() {
    if (mounted) context.go(RoutePaths.home);
  }

  void _failed(Object error) {
    if (!mounted) return;
    final message = Services.auth.errorMessageFor(error);
    if (message.isNotEmpty) AppSnackbar.show(context, message, isError: true);
  }

  Future<void> _signIn() async {
    setState(() => _loading = true);
    try {
      await Services.auth.signInWithGoogle();
      _done();
    } catch (e) {
      _failed(e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.notYet case final why?) {
      return GoogleSignInButton(onPressed: () => AppSnackbar.show(context, why, isError: true));
    }
    if (!kIsWeb) return GoogleSignInButton(onPressed: _signIn, isLoading: _loading);
    return SizedBox(
      width: double.infinity,
      height: 52,
      child: Center(child: _webReady ? renderGoogleWebButton() : const CircularProgressIndicator(strokeWidth: 2.4)),
    );
  }
}
