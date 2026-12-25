import 'package:flutter/material.dart';

abstract final class AppColors {
  static const Color background = Color(0xFFF7F2E7);
  static const Color surface = Color(0xFFFFFDF9);
  static const Color border = Color(0xFF3B281E);
  static const Color primary = Color(0xFF1B4D2E);
  static const Color gold = Color(0xFFD98A2B);
  static const Color goldLight = Color(0xFFFDF3E1);
  static const Color error = Color(0xFFC84B31);
}

abstract final class AppFonts {
  static const String body = 'Poppins';
  static const String title = 'PressStart2P';
}

abstract final class AppDecorations {
  static const double borderWidth = 2;
  static const double radius = 4;
  static const Offset shadowOffset = Offset(3, 3);

  static BoxDecoration card({Color color = AppColors.surface}) => BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: AppColors.border, width: borderWidth),
        boxShadow: const [
          BoxShadow(
            color: AppColors.border,
            offset: shadowOffset,
            blurRadius: 0,
          ),
        ],
      );

  static OutlineInputBorder inputBorder({Color? borderColor}) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(radius),
        borderSide: BorderSide(
          color: borderColor ?? AppColors.border,
          width: borderWidth,
        ),
      );
}
