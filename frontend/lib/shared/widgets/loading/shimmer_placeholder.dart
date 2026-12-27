import 'package:flutter/material.dart';
import 'package:shimmer/shimmer.dart';

import '../../../theme/app_colors.dart';
import '../../../theme/app_radii.dart';
import '../../../theme/app_spacing.dart';

class ShimmerBox extends StatelessWidget {
  final double width;
  final double height;
  final BorderRadius? borderRadius;

  const ShimmerBox({super.key, this.width = double.infinity, this.height = 16, this.borderRadius});

  @override
  Widget build(BuildContext context) {
    // Without animations the shape alone says that something is coming.
    if (MediaQuery.disableAnimationsOf(context)) {
      return Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: AppColors.container.withValues(alpha: 0.7),
          borderRadius: borderRadius ?? AppRadii.smRadius,
        ),
      );
    }
    return Shimmer.fromColors(
      baseColor: AppColors.container.withValues(alpha: 0.7),
      highlightColor: AppColors.surface,
      child: Container(
        width: width,
        height: height,
        decoration: BoxDecoration(color: Colors.white, borderRadius: borderRadius ?? AppRadii.smRadius),
      ),
    );
  }
}

/// Shimmer skeleton mimicking a list of cards — used while dummy async
/// data is "loading" (simulated delay) on list screens.
class ShimmerListPlaceholder extends StatelessWidget {
  final int itemCount;
  final double itemHeight;

  const ShimmerListPlaceholder({super.key, this.itemCount = 5, this.itemHeight = 72});

  @override
  Widget build(BuildContext context) {
    // shrinkWrap + NeverScrollableScrollPhysics: sizes to its content instead
    // of demanding a bounded height, so it's safe to nest inside another
    // scrollable (e.g. shown as one item of an outer ListView while loading).
    return ListView.separated(
      padding: const EdgeInsets.all(AppSpacing.screenPadding),
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: itemCount,
      separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.sm),
      itemBuilder: (_, _) => ShimmerBox(height: itemHeight, borderRadius: AppRadii.mdRadius),
    );
  }
}

/// A content-aware skeleton shaped like a [SurahCard] (avatar circle, two
/// text lines, trailing block) so the loading state previews the real layout
/// instead of a plain bar.
class SurahCardSkeleton extends StatelessWidget {
  const SurahCardSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.cardPadding),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: AppColors.divider)),
      ),
      child: Row(
        children: [
          const ShimmerBox(width: 44, height: 44, borderRadius: BorderRadius.all(Radius.circular(22))),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: const [
                ShimmerBox(width: 120, height: 13),
                SizedBox(height: 8),
                ShimmerBox(width: 80, height: 11),
              ],
            ),
          ),
          const SizedBox(width: 12),
          const ShimmerBox(width: 52, height: 20, borderRadius: BorderRadius.all(Radius.circular(6))),
        ],
      ),
    );
  }
}

/// A list of [SurahCardSkeleton]s for surah-listing screens.
class ShimmerSurahList extends StatelessWidget {
  final int itemCount;
  const ShimmerSurahList({super.key, this.itemCount = 6});

  @override
  Widget build(BuildContext context) {
    return ListView.separated(
      padding: const EdgeInsets.all(AppSpacing.screenPadding),
      itemCount: itemCount,
      separatorBuilder: (_, _) => const SizedBox.shrink(),
      itemBuilder: (_, _) => const SurahCardSkeleton(),
    );
  }
}

/// The shape of a coach's page while its lesson is fetched: where it stands,
/// what is said first, the word, the Qari's buttons and the one to answer with.
class ShimmerCoachPage extends StatelessWidget {
  const ShimmerCoachPage({super.key});

  @override
  Widget build(BuildContext context) {
    const pill = BorderRadius.all(Radius.circular(24));
    return _Filling(
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.screenPadding),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const ShimmerBox(height: 4),
              const SizedBox(height: AppSpacing.lg),
              const ShimmerBox(height: 14),
              const SizedBox(height: 10),
              const ShimmerBox(width: 200, height: 14),
              const Spacer(),
              Center(child: ShimmerBox(width: 170, height: 64, borderRadius: AppRadii.mdRadius)),
              const SizedBox(height: AppSpacing.lg),
              const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  ShimmerBox(width: 130, height: 44, borderRadius: pill),
                  SizedBox(width: 10),
                  ShimmerBox(width: 90, height: 44, borderRadius: pill),
                ],
              ),
              const Spacer(flex: 2),
              const ShimmerBox(height: 52, borderRadius: BorderRadius.all(Radius.circular(AppRadii.md))),
            ],
          ),
        ),
      ),
    );
  }
}

/// The words of an ayah while its recording is fetched.
class ShimmerWords extends StatelessWidget {
  const ShimmerWords({super.key});

  @override
  Widget build(BuildContext context) {
    return _Filling(
      child: Center(
        child: Wrap(
          alignment: WrapAlignment.center,
          textDirection: TextDirection.rtl,
          spacing: 14,
          runSpacing: 26,
          children: [
            for (final width in const [92.0, 64.0, 108.0, 76.0, 120.0, 58.0])
              ShimmerBox(width: width, height: 34, borderRadius: AppRadii.smRadius),
          ],
        ),
      ),
    );
  }
}

/// Fills the room there is. In less than it needs -- a narrow phone, large
/// text round it -- its foot is cut off, which a mere shape can bear.
class _Filling extends StatelessWidget {
  final Widget child;
  const _Filling({required this.child});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Loading',
      child: LayoutBuilder(
        builder: (context, room) => SingleChildScrollView(
          physics: const NeverScrollableScrollPhysics(),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: room.maxHeight, minWidth: room.maxWidth),
            child: IntrinsicHeight(child: child),
          ),
        ),
      ),
    );
  }
}
