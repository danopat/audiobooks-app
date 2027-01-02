import 'package:material_ui/material_ui.dart';

/// The app's colors. Everything on screen uses these.
abstract final class AppColors {
  static const ground = Color(0xFF14161B);
  static const surface = Color(0xFF20232B);
  static const raised = Color(0xFF2B2F39);
  static const track = Color(0xFF3A3E49);
  static const text = Color(0xFFF3F1EC);
  static const muted = Color(0xFFA9ACB6);
  static const accent = Color(0xFFFFB35C);
  static const onAccent = Color(0xFF241400);
}

const gutter = 20.0;

ThemeData appTheme() {
  const scheme = ColorScheme.dark(
    primary: AppColors.accent,
    onPrimary: AppColors.onAccent,
    secondary: AppColors.accent,
    onSecondary: AppColors.onAccent,
    surface: AppColors.ground,
    onSurface: AppColors.text,
    onSurfaceVariant: AppColors.muted,
    surfaceContainerHighest: AppColors.surface,
    error: Color(0xFFFF9B8A),
    onError: Color(0xFF3B0A02),
  );
  TextStyle t(double size, double line, FontWeight w) => TextStyle(
    fontSize: size,
    height: line / size,
    fontWeight: w,
    letterSpacing: 0,
  );
  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: AppColors.ground,
    fontFamily: 'Albert Sans',
    textTheme: TextTheme(
      headlineLarge: t(30, 36, FontWeight.w700),
      headlineSmall: t(26, 30, FontWeight.w700),
      titleLarge: t(22, 26, FontWeight.w700),
      titleMedium: t(18, 24, FontWeight.w600),
      titleSmall: t(16, 20, FontWeight.w600),
      bodyLarge: t(16, 22, FontWeight.w400),
      bodyMedium: t(15, 21, FontWeight.w400),
      bodySmall: t(14, 18, FontWeight.w400),
      labelLarge: t(17, 22, FontWeight.w700),
      labelMedium: t(13, 16, FontWeight.w600),
    ).apply(bodyColor: AppColors.text, displayColor: AppColors.text),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(52),
        textStyle: const TextStyle(
          fontFamily: 'Albert Sans',
          fontSize: 17,
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AppColors.surface,
      hintStyle: const TextStyle(color: AppColors.muted),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide.none,
      ),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: AppColors.surface,
      showDragHandle: true,
    ),
    snackBarTheme: const SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: AppColors.raised,
      contentTextStyle: TextStyle(
        fontFamily: 'Albert Sans',
        fontSize: 15,
        color: AppColors.text,
      ),
    ),
    dialogTheme: const DialogThemeData(backgroundColor: AppColors.surface),
    popupMenuTheme: const PopupMenuThemeData(color: AppColors.raised),
  );
}
