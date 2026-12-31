import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../motion/app_motion.dart';
import 'app_card.dart';

/// Placeholder kartu dengan sapuan shimmer halus yang berulang ~30 detik
/// (finite) lalu diam. Reduce motion menampilkan placeholder statis tanpa
/// animasi. Pemakaian: [transactionCards], [targetCards], [statisticCards].
class SkeletonShimmer extends StatefulWidget {
  const SkeletonShimmer({super.key, required this.builder});

  final Widget Function(BuildContext context, double? progress) builder;

  static Widget bar(
    double? progress, {
    double height = 12,
    double? width,
    Color? baseColor,
    Color? highlightColor,
  }) {
    final base = baseColor ?? AppColors.background;
    final highlight = highlightColor ?? AppColors.goldLight;
    return Container(
      height: height,
      width: width,
      decoration: BoxDecoration(
        color: base,
        borderRadius: BorderRadius.circular(2),
        gradient: progress == null
            ? null
            : LinearGradient(
                begin: Alignment(-1 + 2 * progress, 0),
                end: Alignment(0.2 + 2 * progress, 0),
                colors: [base, highlight, base],
              ),
      ),
    );
  }

  /// Bar dengan kontras lebih tinggi untuk kartu berlatar [AppColors.goldLight]:
  /// dasar emas transparan + sapuan [AppColors.surface] yang terang.
  static Widget goldBar(
    double? progress, {
    double height = 12,
    double? width,
  }) =>
      bar(
        progress,
        height: height,
        width: width,
        baseColor: AppColors.gold.withValues(alpha: 0.3),
        highlightColor: AppColors.surface,
      );

  /// Beberapa kartu dengan jarak yang sama seperti daftar asli.
  static Widget cards(List<Widget> items, {double spacing = 12}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < items.length; i++) ...[
          if (i > 0) SizedBox(height: spacing),
          items[i],
        ],
      ],
    );
  }

  static Widget transactionCards({int count = 3}) => cards([
        for (var i = 0; i < count; i++) const _TransactionSkeleton(),
      ]);

  static Widget targetCards({int count = 2}) => cards([
        for (var i = 0; i < count; i++) const _TargetSkeleton(),
      ]);

  static Widget statisticCards() => cards(const [
        _AverageSkeleton(),
        _AverageSkeleton(),
        _NetSkeleton(),
        _TopExpensesSkeleton(),
      ]);

  @override
  State<SkeletonShimmer> createState() => _SkeletonShimmerState();
}

class _SkeletonShimmerState extends State<SkeletonShimmer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: AppMotion.shimmerCycle,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduceMotion = AppMotion.reduceMotion(context);
    if (reduceMotion) {
      _controller.stop();
      return;
    }
    if (!_started) {
      _started = true;
      // ~30 detik lalu berhenti: cukup lama untuk menunggu data, tetap finite
      // agar pumpAndSettle selalu bisa selesai.
      _controller.repeat(count: AppMotion.shimmerCycles);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final progress =
        AppMotion.reduceMotion(context) ? null : _controller.value;
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) => widget.builder(context, progress),
    );
  }
}

class _TransactionSkeleton extends StatelessWidget {
  const _TransactionSkeleton();

  @override
  Widget build(BuildContext context) {
    return SkeletonShimmer(
      builder: (context, progress) => AppCard(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SkeletonShimmer.bar(progress, height: 14, width: 140),
                    const SizedBox(height: 6),
                    SkeletonShimmer.bar(progress, height: 10, width: 90),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              SkeletonShimmer.bar(progress, height: 12, width: 72),
            ],
          ),
        ),
      ),
    );
  }
}

class _TargetSkeleton extends StatelessWidget {
  const _TargetSkeleton();

  @override
  Widget build(BuildContext context) {
    return SkeletonShimmer(
      builder: (context, progress) => AppCard(
        padding: const EdgeInsets.all(12),
        color: AppColors.goldLight,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: SkeletonShimmer.goldBar(progress, height: 20, width: 150),
                ),
                const SizedBox(width: 8),
                SkeletonShimmer.goldBar(progress, height: 14, width: 36),
              ],
            ),
            const SizedBox(height: 12),
            Container(
              height: 16,
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(2),
                border: Border.all(
                  color: AppColors.border,
                  width: AppDecorations.borderWidth,
                ),
              ),
            ),
            const SizedBox(height: 10),
            SkeletonShimmer.goldBar(progress, height: 12, width: 180),
          ],
        ),
      ),
    );
  }
}

class _AverageSkeleton extends StatelessWidget {
  const _AverageSkeleton();

  @override
  Widget build(BuildContext context) {
    return SkeletonShimmer(
      builder: (context, progress) => AppCard(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SkeletonShimmer.bar(progress, height: 14, width: 130),
            const SizedBox(height: 6),
            SkeletonShimmer.bar(progress, height: 18, width: 120),
          ],
        ),
      ),
    );
  }
}

class _NetSkeleton extends StatelessWidget {
  const _NetSkeleton();

  @override
  Widget build(BuildContext context) {
    return SkeletonShimmer(
      builder: (context, progress) => AppCard(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            Expanded(
              child: SkeletonShimmer.bar(progress, height: 14, width: 130),
            ),
            const SizedBox(width: 8),
            SkeletonShimmer.bar(progress, height: 14, width: 80),
          ],
        ),
      ),
    );
  }
}

class _TopExpensesSkeleton extends StatelessWidget {
  const _TopExpensesSkeleton();

  @override
  Widget build(BuildContext context) {
    return SkeletonShimmer(
      builder: (context, progress) => AppCard(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SkeletonShimmer.bar(progress, height: 12, width: 130),
            const SizedBox(height: 12),
            for (var i = 0; i < 3; i++) ...[
              SkeletonShimmer.bar(progress, height: 14, width: 160),
              const SizedBox(height: 4),
              SkeletonShimmer.bar(progress, height: 10, width: 80),
              const SizedBox(height: 6),
              SkeletonShimmer.bar(progress, height: 6),
              if (i < 2) const SizedBox(height: 12),
            ],
          ],
        ),
      ),
    );
  }
}
