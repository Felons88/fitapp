import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';

import 'tokens.dart';

ThemeData buildTheme() {
  const scheme = ColorScheme.dark(
    surface: Rs.bg,
    primary: Rs.lime,
    onPrimary: Rs.onLime,
    secondary: Rs.lime,
    onSurface: Rs.text,
    surfaceContainerHighest: Rs.surface,
    error: Rs.danger,
    outline: Rs.outline,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: Rs.bg,
    textTheme: Typography.whiteMountainView.apply(
      bodyColor: Rs.text,
      displayColor: Rs.text,
    ),
    pageTransitionsTheme: PageTransitionsTheme(
      builders: const {
        TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
      },
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: Rs.lime,
        foregroundColor: Rs.onLime,
        minimumSize: const Size(Rs.minTarget, Rs.minTarget),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Rs.rLg),
        ),
        textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: Rs.lime,
        minimumSize: const Size(Rs.minTarget, Rs.minTarget),
        textStyle: const TextStyle(fontWeight: FontWeight.w700),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        foregroundColor: Rs.text,
        minimumSize: const Size(Rs.minTarget, Rs.minTarget),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: Rs.surfaceLow,
      indicatorColor: Rs.lime.withValues(alpha: 0.12),
      height: 76,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (s) => TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: s.contains(WidgetState.selected) ? Rs.lime : Rs.textSecondary,
        ),
      ),
      iconTheme: WidgetStateProperty.resolveWith(
        (s) => IconThemeData(
          size: 26,
          color: s.contains(WidgetState.selected) ? Rs.lime : Rs.textSecondary,
        ),
      ),
    ),
  );
}
