import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../motion/app_motion.dart';

/// Garis loading tipis (4 px) bergaya blok pixel di bawah status bar.
/// Ditumpuk di atas [child] tanpa menggeser layout dan tanpa menangkap ketukan.
/// Indeterminate finite ~30 detik; reduce motion menampilkan garis diam.
class TopLoadingBar extends StatelessWidget {
  const TopLoadingBar({
    super.key,
    required this.active,
    required this.child,
  });

  final bool active;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        child,
        if (active)
          Positioned.fill(
            child: SafeArea(
              top: true,
              bottom: false,
              left: false,
              right: false,
              child: IgnorePointer(
                child: Align(
                  alignment: Alignment.topCenter,
                  child: _PixelLoadingLine(),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _PixelLoadingLine extends StatefulWidget {
  const _PixelLoadingLine();

  @override
  State<_PixelLoadingLine> createState() => _PixelLoadingLineState();
}

class _PixelLoadingLineState extends State<_PixelLoadingLine>
    with SingleTickerProviderStateMixin {
  static const double height = 4;
  static const double blockWidth = 24;
  static const double gap = 8;
  static const double period = blockWidth + gap;
  static const int steps = 8;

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
    if (AppMotion.reduceMotion(context)) {
      _controller.stop();
      return;
    }
    if (!_started) {
      _started = true;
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
    final progress = AppMotion.reduceMotion(context) ? null : _controller.value;
    if (progress == null) {
      return const SizedBox(
        height: height,
        width: double.infinity,
        child: ColoredBox(color: AppColors.primary),
      );
    }

    // Gerak diskrit per blok: terasa seperti pixel, bukan sapuan mulus.
    final step = (progress * steps).floor() / steps;
    return SizedBox(
      height: height,
      width: double.infinity,
      child: CustomPaint(
        painter: _PixelLoadingPainter(step * period - period),
      ),
    );
  }
}

class _PixelLoadingPainter extends CustomPainter {
  _PixelLoadingPainter(this.offset);

  final double offset;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = AppColors.goldLight,
    );
    final block = Paint()..color = AppColors.primary;
    for (var x = offset; x < size.width + _PixelLoadingLineState.period;
        x += _PixelLoadingLineState.period) {
      canvas.drawRect(
        Rect.fromLTWH(
          x,
          0,
          _PixelLoadingLineState.blockWidth,
          size.height,
        ),
        block,
      );
    }
  }

  @override
  bool shouldRepaint(_PixelLoadingPainter oldDelegate) =>
      oldDelegate.offset != offset;
}
