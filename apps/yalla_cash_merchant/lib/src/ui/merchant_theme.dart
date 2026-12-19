import 'package:flutter/material.dart';
import 'package:yalla_cash_core/yalla_cash_core.dart';

/// The merchant font family (declared in the merchant pubspec).
const merchantFontFamily = 'Almarai';

/// Merchant theme: the shared Yalla Cash theme with the complete Almarai
/// family (Light to ExtraBold instead of ExtraBold only), quieter app bar,
/// calmer inputs and the sign-in design tokens ([YcBrand]).
ThemeData buildMerchantTheme(Brightness brightness) {
  final base = buildYallaTheme(brightness);
  final dark = brightness == Brightness.dark;
  final scheme = base.colorScheme;
  final page = dark ? YcBrand.darkPage : YcBrand.page;
  final surface = dark ? YcBrand.darkSurface : Colors.white;
  final line = dark ? YcBrand.darkLine : YcBrand.line;
  final ink = dark ? Colors.white : YcBrand.ink;
  final text = base.textTheme
      .apply(
        fontFamily: merchantFontFamily,
        bodyColor: ink,
        displayColor: ink,
      )
      .copyWith(
        bodyMedium: base.textTheme.bodyMedium?.copyWith(
          fontFamily: merchantFontFamily,
          color: ink,
          height: 1.5,
        ),
      );
  OutlineInputBorder border(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: color, width: width),
      );
  return base.copyWith(
    textTheme: text,
    primaryTextTheme:
        base.primaryTextTheme.apply(fontFamily: merchantFontFamily),
    scaffoldBackgroundColor: page,
    colorScheme: scheme.copyWith(
      surface: surface,
      outlineVariant: line,
      onSurface: ink,
    ),
    cardTheme: base.cardTheme.copyWith(
      color: surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: line),
      ),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: page,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      foregroundColor: ink,
      titleTextStyle: text.titleMedium?.copyWith(fontWeight: FontWeight.w800),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: dark ? YcBrand.darkRaised : Colors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      hintStyle: TextStyle(
        color: (dark ? Colors.white : YcBrand.inkMuted).withValues(alpha: .6),
        fontWeight: FontWeight.w400,
      ),
      prefixIconColor: WidgetStateColor.resolveWith((states) =>
          states.contains(WidgetState.focused)
              ? (dark ? YcBrand.sky : YcBrand.signal)
              : (dark ? Colors.white60 : YcBrand.inkMuted)),
      suffixIconColor: dark ? Colors.white60 : YcBrand.inkMuted,
      border: border(line),
      enabledBorder: border(line),
      disabledBorder: border(line.withValues(alpha: .5)),
      focusedBorder: border(dark ? YcBrand.sky : YcBrand.signal, 1.6),
      errorBorder: border(scheme.error),
      focusedErrorBorder: border(scheme.error, 1.6),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(54),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: const TextStyle(
          fontFamily: merchantFontFamily,
          fontSize: 16,
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size.fromHeight(50),
        side: BorderSide(color: line),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: const TextStyle(
          fontFamily: merchantFontFamily,
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
    dividerTheme: DividerThemeData(color: line, space: 1, thickness: 1),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: surface,
      surfaceTintColor: Colors.transparent,
    ),
  );
}
