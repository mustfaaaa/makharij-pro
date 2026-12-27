import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../services/quran_script_repository.dart';
import '../services/quran_text_repository.dart';
import '../shared/ui/photo.dart';
import '../shared/widgets/navigation/app_bottom_nav.dart';
import '../theme/app_spacing.dart';

/// Wraps the five bottom-nav tabs (Home, Quran, Rattil, Progress, Profile) in
/// a single scaffold with a persistent [AppBottomNav], as required by
/// [StatefulShellRoute].
///
/// The bar is opaque and laid out by the Scaffold (no `extendBody`), so tab
/// screens end above it instead of scrolling underneath it.
class AppShell extends StatefulWidget {
  final StatefulNavigationShell navigationShell;

  const AppShell({super.key, required this.navigationShell});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  StatefulNavigationShell get navigationShell => widget.navigationShell;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _prepare());
  }

  /// The Quran tab's photograph, so that the tab does not open on an empty
  /// card, and then the text, so that the first surah opens as the others do.
  /// One after the other: the first page is still being drawn.
  Future<void> _prepare() async {
    if (!mounted) return;
    final width = MediaQuery.sizeOf(context).width - 2 * AppSpacing.screenPadding;
    await AppPhoto.ready(context, AppPhotos.quranGreenCloth, width);
    try {
      await QuranTextRepository.instance.prepare();
      await QuranScriptRepository.instance.ensureLoaded();
    } catch (_) {
      // The page that needs the text says so.
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: navigationShell,
      bottomNavigationBar: AppBottomNav(
        currentIndex: navigationShell.currentIndex,
        onTap: (index) => navigationShell.goBranch(
          index,
          initialLocation: index == navigationShell.currentIndex,
        ),
      ),
    );
  }
}
