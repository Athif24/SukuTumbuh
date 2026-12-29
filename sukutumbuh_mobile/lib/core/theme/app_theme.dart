import 'package:flutter/material.dart';

import 'app_colors.dart';

abstract final class AppTheme {
  static ThemeData get light => ThemeData(
        useMaterial3: true,
        fontFamily: AppFonts.body,
        scaffoldBackgroundColor: AppColors.background,
        colorScheme: const ColorScheme.light(
          primary: AppColors.primary,
          onPrimary: AppColors.surface,
          secondary: AppColors.gold,
          onSecondary: AppColors.border,
          surface: AppColors.surface,
          onSurface: AppColors.border,
          error: AppColors.error,
          onError: AppColors.surface,
        ),
        textTheme: const TextTheme(
          displayLarge: TextStyle(
            fontFamily: AppFonts.title,
            fontSize: 20,
            height: 1.5,
            color: AppColors.border,
          ),
          displayMedium: TextStyle(
            fontFamily: AppFonts.title,
            fontSize: 16,
            height: 1.6,
            color: AppColors.border,
          ),
          headlineLarge: TextStyle(
            fontFamily: AppFonts.title,
            fontSize: 14,
            height: 1.7,
            color: AppColors.border,
          ),
          titleLarge: TextStyle(
            fontFamily: AppFonts.title,
            fontSize: 13,
            height: 1.6,
            color: AppColors.border,
          ),
          bodyLarge: TextStyle(color: AppColors.border, fontSize: 15),
          bodyMedium: TextStyle(color: AppColors.border, fontSize: 13),
          bodySmall: TextStyle(color: AppColors.border, fontSize: 12),
          labelLarge: TextStyle(
            fontFamily: AppFonts.body,
            fontWeight: FontWeight.w600,
            fontSize: 14,
          ),
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: AppColors.primary,
          foregroundColor: AppColors.surface,
          titleTextStyle: TextStyle(
            fontFamily: AppFonts.title,
            fontSize: 12,
            color: AppColors.surface,
          ),
          iconTheme: IconThemeData(color: AppColors.surface),
          centerTitle: true,
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: AppColors.surface,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 14,
          ),
          labelStyle: const TextStyle(color: AppColors.border),
          hintStyle: TextStyle(
            color: AppColors.border.withValues(alpha: 0.55),
          ),
          border: AppDecorations.inputBorder(),
          enabledBorder: AppDecorations.inputBorder(),
          focusedBorder: AppDecorations.inputBorder(
            borderColor: AppColors.primary,
          ),
          errorBorder: AppDecorations.inputBorder(
            borderColor: AppColors.error,
          ),
          focusedErrorBorder: AppDecorations.inputBorder(
            borderColor: AppColors.error,
          ),
          errorStyle: const TextStyle(
            color: AppColors.error,
            fontWeight: FontWeight.w500,
          ),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: ButtonStyle(
            backgroundColor: WidgetStateProperty.all(AppColors.primary),
            foregroundColor: WidgetStateProperty.all(AppColors.surface),
            minimumSize: WidgetStateProperty.all(const Size(64, 52)),
            shape: WidgetStateProperty.all(
              RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppDecorations.radius),
                side: const BorderSide(
                  color: AppColors.border,
                  width: AppDecorations.borderWidth,
                ),
              ),
            ),
            textStyle: WidgetStateProperty.all(
              const TextStyle(
                fontFamily: AppFonts.body,
                fontWeight: FontWeight.w700,
                fontSize: 14,
              ),
            ),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: ButtonStyle(
            backgroundColor: WidgetStateProperty.all(AppColors.surface),
            foregroundColor: WidgetStateProperty.all(AppColors.border),
            minimumSize: WidgetStateProperty.all(const Size(64, 48)),
            shape: WidgetStateProperty.all(
              RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppDecorations.radius),
              ),
            ),
            side: WidgetStateProperty.all(
              const BorderSide(
                color: AppColors.border,
                width: AppDecorations.borderWidth,
              ),
            ),
          ),
        ),
        dividerTheme: const DividerThemeData(
          color: AppColors.border,
          thickness: AppDecorations.borderWidth,
        ),
      );
}
