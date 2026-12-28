import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import 'hard_shadow.dart';

class AppButton extends StatelessWidget {
  const AppButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.isLoading = false,
    this.backgroundColor,
    this.foregroundColor,
    this.icon,
    this.showShadow = true,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool isLoading;
  final Color? backgroundColor;
  final Color? foregroundColor;
  final IconData? icon;
  final bool showShadow;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null && !isLoading;

    final button = FilledButton(
      onPressed: enabled ? onPressed : null,
      style: backgroundColor == null
          ? null
          : FilledButton.styleFrom(
              backgroundColor: backgroundColor,
              foregroundColor: foregroundColor ?? AppColors.surface,
            ),
      child: isLoading
          ? SizedBox(
              height: 20,
              width: 20,
              child: CircularProgressIndicator(
                strokeWidth: 2.5,
                color: foregroundColor ?? AppColors.surface,
              ),
            )
          : Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 18),
                  const SizedBox(width: 8),
                ],
                Flexible(
                  child: Text(
                    label,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
    );

    if (!showShadow) return button;
    return HardShadow(
      borderRadius: BorderRadius.circular(AppDecorations.radius),
      child: button,
    );
  }
}
