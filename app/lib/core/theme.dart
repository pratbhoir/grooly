import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Colours, sizes and text styles from section 3 of the plan.
/// Pages are black and controls are white; all other colour comes from artwork.
abstract final class Shade {
  static const page = Color(0xFF000000);
  static const bar = Color(0xFF1D1D1D);
  static const raised = Color(0xFF2C2C2C);
  static const line = Color(0xFF222222);
  static const text = Color(0xFFFFFFFF);
  static const soft = Color(0xFFAAAAAA);
  static const onWhite = Color(0xFF0F0F0F);
  static const chip = Color(0x1AFFFFFF);
  static const neutralTint = Color(0xFF2A2A2E);
}

abstract final class Type {
  static const page = TextStyle(fontSize: 26, height: 32 / 26, fontWeight: FontWeight.w700);
  static const section = TextStyle(fontSize: 21, height: 28 / 21, fontWeight: FontWeight.w700);
  static const title = TextStyle(fontSize: 15, height: 20 / 15, fontWeight: FontWeight.w500);
  static const second = TextStyle(fontSize: 14, height: 19 / 14, color: Shade.soft);
}

const barStyle = SystemUiOverlayStyle(
  statusBarColor: Colors.transparent,
  statusBarIconBrightness: Brightness.light,
  statusBarBrightness: Brightness.dark,
  systemNavigationBarColor: Colors.transparent,
  systemNavigationBarIconBrightness: Brightness.light,
  systemNavigationBarContrastEnforced: false,
);

ThemeData buildTheme() {
  const scheme = ColorScheme.dark(
    primary: Shade.text,
    onPrimary: Shade.onWhite,
    secondary: Shade.text,
    onSecondary: Shade.onWhite,
    surface: Shade.page,
    onSurface: Shade.text,
    onSurfaceVariant: Shade.soft,
    surfaceContainerHighest: Shade.raised,
    error: Color(0xFFFFB4AB),
    onError: Color(0xFF3B0907),
  );
  return ThemeData(
    brightness: Brightness.dark,
    colorScheme: scheme,
    scaffoldBackgroundColor: Shade.page,
    fontFamily: 'Roboto',
    splashFactory: InkSparkle.splashFactory,
    splashColor: Colors.white10,
    highlightColor: Colors.white10,
    dividerColor: Shade.line,
    iconTheme: const IconThemeData(color: Shade.text, size: 24),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        foregroundColor: Shade.text,
        disabledForegroundColor: Colors.white30,
        minimumSize: const Size(48, 48),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: Shade.text,
        foregroundColor: Shade.onWhite,
        disabledBackgroundColor: Colors.white24,
        disabledForegroundColor: Colors.white54,
        minimumSize: const Size(64, 50),
        shape: const StadiumBorder(),
        textStyle: const TextStyle(fontFamily: 'Roboto', fontSize: 16, fontWeight: FontWeight.w600),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: Shade.text,
        minimumSize: const Size(48, 48),
        textStyle: const TextStyle(fontFamily: 'Roboto', fontSize: 14, fontWeight: FontWeight.w600),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: const Color(0xFF242424),
      hintStyle: const TextStyle(color: Shade.soft, fontSize: 16),
      labelStyle: const TextStyle(color: Shade.soft),
      floatingLabelStyle: const TextStyle(color: Shade.text),
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: Colors.white54),
      ),
    ),
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: Shade.raised,
      contentTextStyle: TextStyle(fontFamily: 'Roboto', color: Shade.text, fontSize: 14),
      actionTextColor: Shade.text,
      behavior: SnackBarBehavior.floating,
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Shade.bar,
      surfaceTintColor: Colors.transparent,
      dragHandleColor: Color(0xFF5A5A5A),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    ),
    dialogTheme: const DialogThemeData(backgroundColor: Shade.bar, surfaceTintColor: Colors.transparent),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: Shade.text, linearTrackColor: Color(0xFF333333)),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? Shade.onWhite : Shade.soft,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? Shade.text : const Color(0xFF333333),
      ),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
    ),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {TargetPlatform.android: PredictiveBackPageTransitionsBuilder()},
    ),
  );
}
