import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../../../../routes/route_names.dart';
import '../../../../services/service_locator.dart';
import '../../../../shared/ui/cinematic.dart';
import '../../../../shared/ui/system_bars.dart';
import '../widgets/makharij_launch.dart';

/// The first screen: the makharij launch, then straight on.
///
/// A fresh app process always plays the whole sequence. Returning from the
/// background does not rebuild the router or this screen, so it resumes exactly
/// where the user left it rather than interrupting them with another launch.
/// A tap skips the animation.
class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  void _next() {
    if (!mounted) return;
    final String next;
    // FLOW-START 05 [Frontend]: Splash faisla karta hai: login hai to Home, warna Welcome, pehli
    //   dafa ho to Onboarding.
    //   Agla: 06, login_screen.dart
    if (Services.auth.currentUser != null) {
      next = RoutePaths.home;
    } else if (Services.prefs.onboardingSeen) {
      next = RoutePaths.welcome;
    } else {
      next = RoutePaths.onboarding;
    }
    context.go(next);
  }

  @override
  Widget build(BuildContext context) {
    // Dark ground, so the status bar's icons go light for the launch.
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemBars.dark(Cinema.deep),
      child: Scaffold(body: MakharijLaunch(full: true, onDone: _next)),
    );
  }
}
