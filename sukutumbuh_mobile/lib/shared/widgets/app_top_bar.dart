import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';

/// Top bar bersama (pengganti AppBar hijau) untuk layar di dalam aplikasi.
class AppTopBar extends StatelessWidget {
  const AppTopBar({
    super.key,
    required this.title,
    this.showBack = false,
    this.backEnabled = true,
    this.onBack,
    this.action,
  });

  final String title;
  final bool showBack;
  final bool backEnabled;
  final VoidCallback? onBack;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppColors.background,
      padding: const EdgeInsets.fromLTRB(4, 8, 8, 8),
      child: SizedBox(
        height: 48,
        child: Row(
          children: [
            if (showBack)
              IconButton(
                onPressed: backEnabled
                    ? (onBack ?? () => Navigator.of(context).maybePop())
                    : null,
                icon: const Icon(Icons.arrow_back),
                color: AppColors.border,
                tooltip: 'Kembali',
              )
            else
              const SizedBox(width: 12),
            Image.asset(
              'assets/images/logo-mark.png',
              width: 40,
              height: 40,
              errorBuilder: (context, error, stackTrace) => const Icon(
                Icons.eco,
                size: 36,
                color: AppColors.primary,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontFamily: AppFonts.title,
                  fontSize: 14,
                  height: 1.4,
                  color: AppColors.border,
                ),
              ),
            ),
            if (action != null) action! else const SizedBox(width: 4),
          ],
        ),
      ),
    );
  }
}
