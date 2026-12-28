import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';

/// Bayangan keras ala pixel (offset, tanpa blur) untuk tombol/kartu kecil.
class HardShadow extends StatelessWidget {
  const HardShadow({
    super.key,
    required this.child,
    this.color = AppColors.border,
    this.offset = AppDecorations.shadowOffset,
    this.borderRadius = const BorderRadius.all(
      Radius.circular(AppDecorations.radius),
    ),
  });

  final Widget child;
  final Color color;
  final Offset offset;
  final BorderRadius borderRadius;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        boxShadow: [
          BoxShadow(
            color: color,
            offset: offset,
            blurRadius: 0,
          ),
        ],
      ),
      child: child,
    );
  }
}
