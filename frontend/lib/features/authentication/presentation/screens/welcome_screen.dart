import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/utils/hijri_date.dart';
import '../../../../routes/route_names.dart';
import '../../../../shared/ui/ornaments.dart';
import '../../../../shared/ui/photo.dart';
import '../../../../shared/ui/system_bars.dart';
import '../../../../theme/app_colors.dart';
import '../../../../theme/app_spacing.dart';
import '../../../../theme/app_typography.dart';

/// The first screen a signed-out reciter sees: an open Mushaf, the name, one
/// line on what MakharijPro does, and the two ways in.
class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      // On a short phone, or with large text, the photograph gives way first and
      // then the page scrolls: the buttons were cut off.
      body: LayoutBuilder(
        builder: (context, box) => SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: box.maxHeight),
            child: IntrinsicHeight(
              child: _page(context, photo: box.maxHeight * (box.maxHeight < 720 ? 0.36 : 0.52)),
            ),
          ),
        ),
      ),
    );
  }

  Widget _page(BuildContext context, {required double photo}) {
    final textTheme = Theme.of(context).textTheme;
    final top = MediaQuery.paddingOf(context).top;
    final reduce = MediaQuery.disableAnimationsOf(context);
    return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AnnotatedRegion<SystemUiOverlayStyle>(
            value: SystemBars.photo,
            child: SizedBox(
              height: photo,
              child: Stack(
                fit: StackFit.expand,
                clipBehavior: Clip.none,
                children: [
                  const AppPhoto(AppPhotos.mushafGreen, alignment: Alignment(0, 0.25)),
                  // Over the edge by a hair: a photograph that ends between two
                  // pixels left a thin dark line under it.
                  Positioned.fill(
                    bottom: -1,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          stops: const [0.0, 0.55, 0.99],
                          colors: [
                            AppColors.photoScrim.withValues(alpha: 0.35),
                            AppColors.photoScrim.withValues(alpha: 0.0),
                            AppColors.background,
                          ],
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    top: top + 4,
                    right: 8,
                    child: IconButton(
                      tooltip: 'Help',
                      onPressed: () => context.push(RoutePaths.helpFaq),
                      style: IconButton.styleFrom(foregroundColor: AppColors.textOnPhoto),
                      icon: const Icon(Icons.help_outline_rounded),
                    ),
                  ),
                  Positioned(
                    top: top + 16,
                    left: AppSpacing.screenPadding,
                    child: Text(HijriDate.currentYearLabel(),
                        textDirection: TextDirection.rtl,
                        style: AppTypography.arabicWord(fontSize: 16, color: AppColors.textOnPhotoSecondary)),
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(AppSpacing.screenPadding + 4, 0, AppSpacing.screenPadding + 4, AppSpacing.lg),
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: reduce ? 1 : 0, end: 1),
                  duration: const Duration(milliseconds: 420),
                  curve: Curves.easeOutCubic,
                  builder: (context, t, child) =>
                      Opacity(opacity: t, child: Transform.translate(offset: Offset(0, (1 - t) * 12), child: child)),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const BrandMark(size: 56),
                      const SizedBox(height: AppSpacing.md),
                      Semantics(header: true, child: Text('MakharijPro', style: textTheme.displayMedium)),
                      const SizedBox(height: AppSpacing.sm),
                      Text(
                        'Recite the Quran and see, word by word, what was heard. Understand each rule, and try again.',
                        style: textTheme.bodyLarge?.copyWith(color: AppColors.textSecondary, height: 1.6),
                      ),
                      const SizedBox(height: AppSpacing.lg),
                      const Spacer(),
                      SizedBox(
                        width: double.infinity,
                        height: 54,
                        child: FilledButton(
                          onPressed: () => context.push(RoutePaths.register),
                          child: const Text('Create an account'),
                        ),
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        height: 54,
                        child: OutlinedButton(
                          onPressed: () => context.push(RoutePaths.login),
                          child: const Text('I already have an account'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
    );
  }
}
