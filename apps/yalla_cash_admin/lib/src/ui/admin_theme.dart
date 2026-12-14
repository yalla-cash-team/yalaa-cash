import 'package:flutter/material.dart';
import 'package:yalla_cash_core/yalla_cash_core.dart' show YallaColors;

/// Admin-only Almarai family (300/400/700/800), declared in this app's
/// pubspec. The shared core font (ExtraBold only) is not used here.
const adminFontFamily = 'Almarai';

/// Design tokens of the Admin dashboard. Brand hues come from
/// [YallaColors]; neutrals are tuned for a dense, quiet desktop UI.
@immutable
class AdminPalette extends ThemeExtension<AdminPalette> {
  const AdminPalette({
    required this.background,
    required this.surface,
    required this.surfaceMuted,
    required this.border,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.sidebar,
    required this.sidebarText,
    required this.sidebarMuted,
    required this.sidebarActive,
    required this.chart,
    required this.success,
    required this.successSoft,
    required this.warning,
    required this.warningSoft,
    required this.danger,
    required this.dangerSoft,
    required this.info,
    required this.infoSoft,
    required this.neutralSoft,
  });

  final Color background;
  final Color surface;
  final Color surfaceMuted;
  final Color border;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color sidebar;
  final Color sidebarText;
  final Color sidebarMuted;
  final Color sidebarActive;

  /// Single-series chart hue, validated (dataviz) against this mode's surface.
  final Color chart;
  final Color success;
  final Color successSoft;
  final Color warning;
  final Color warningSoft;
  final Color danger;
  final Color dangerSoft;
  final Color info;
  final Color infoSoft;
  final Color neutralSoft;

  static const light = AdminPalette(
    background: Color(0xFFF4F7FA),
    surface: Colors.white,
    surfaceMuted: Color(0xFFF7F9FB),
    border: Color(0xFFE2E8EF),
    textPrimary: YallaColors.navy,
    textSecondary: Color(0xFF536576),
    textMuted: Color(0xFF8394A4),
    sidebar: YallaColors.navy,
    sidebarText: Color(0xFFE8F1F6),
    sidebarMuted: Color(0xFF8FA6B5),
    sidebarActive: Color(0xFF173E54),
    chart: YallaColors.primaryStrong,
    success: Color(0xFF15805A),
    successSoft: Color(0xFFE5F5EE),
    warning: Color(0xFF9A6410),
    warningSoft: Color(0xFFFDF3E1),
    danger: Color(0xFFC23F3A),
    dangerSoft: Color(0xFFFBEAEA),
    info: YallaColors.primaryStrong,
    infoSoft: Color(0xFFE6F4FB),
    neutralSoft: Color(0xFFEEF2F6),
  );

  static const dark = AdminPalette(
    background: Color(0xFF0A1620),
    surface: Color(0xFF111F2B),
    surfaceMuted: Color(0xFF152634),
    border: Color(0xFF213545),
    textPrimary: Color(0xFFE7EEF4),
    textSecondary: Color(0xFFA2B3C2),
    textMuted: Color(0xFF7A8D9D),
    sidebar: Color(0xFF07111A),
    sidebarText: Color(0xFFE7EEF4),
    sidebarMuted: Color(0xFF7F95A5),
    sidebarActive: Color(0xFF14293A),
    chart: YallaColors.primary,
    success: Color(0xFF4CC995),
    successSoft: Color(0xFF12322A),
    warning: Color(0xFFF0BF62),
    warningSoft: Color(0xFF3A2D14),
    danger: Color(0xFFF2827B),
    dangerSoft: Color(0xFF3B1C1E),
    info: Color(0xFF5CC8F2),
    infoSoft: Color(0xFF12324A),
    neutralSoft: Color(0xFF1B2D3C),
  );

  @override
  AdminPalette copyWith() => this;

  @override
  AdminPalette lerp(ThemeExtension<AdminPalette>? other, double t) =>
      t < .5 || other is! AdminPalette ? this : other;
}

/// Spacing scale (4-point grid) and radii. Corners stay modest on purpose.
abstract final class AdminSpace {
  static const xs = 4.0;
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
  static const xl = 24.0;
  static const xxl = 32.0;
}

abstract final class AdminRadius {
  static const sm = 6.0;
  static const md = 8.0;
  static const lg = 12.0;
}

/// Window-size breakpoints (by available width, never by device type).
abstract final class AdminBreakpoints {
  static const compact = 600.0;
  static const expanded = 1200.0;
}

extension AdminThemeX on BuildContext {
  AdminPalette get palette =>
      Theme.of(this).extension<AdminPalette>() ?? AdminPalette.light;
  TextTheme get text => Theme.of(this).textTheme;
  bool get isCompact =>
      MediaQuery.sizeOf(this).width < AdminBreakpoints.compact;
}

ThemeData? _lightAdminTheme;
ThemeData? _darkAdminTheme;

/// The admin theme for [brightness], built once.
ThemeData adminTheme(Brightness brightness) => brightness == Brightness.dark
    ? (_darkAdminTheme ??= buildAdminTheme(Brightness.dark))
    : (_lightAdminTheme ??= buildAdminTheme(Brightness.light));

/// Applies the admin theme below [child] when an ancestor uses another one
/// (pages and dialogs are also mounted on their own, e.g. in widget tests).
class AdminThemed extends StatelessWidget {
  const AdminThemed({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (theme.extension<AdminPalette>() != null) return child;
    return Theme(data: adminTheme(theme.brightness), child: child);
  }
}

ThemeData buildAdminTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final p = dark ? AdminPalette.dark : AdminPalette.light;
  final primary = dark ? YallaColors.primary : YallaColors.primaryStrong;
  final scheme = ColorScheme.fromSeed(
    seedColor: YallaColors.primary,
    brightness: brightness,
  ).copyWith(
    primary: primary,
    onPrimary: Colors.white,
    primaryContainer: p.infoSoft,
    onPrimaryContainer: p.info,
    secondary: YallaColors.gold,
    surface: p.surface,
    onSurface: p.textPrimary,
    onSurfaceVariant: p.textSecondary,
    surfaceContainerLowest: p.surface,
    surfaceContainerLow: p.surfaceMuted,
    surfaceContainer: p.surfaceMuted,
    surfaceContainerHigh: p.surfaceMuted,
    surfaceContainerHighest: p.neutralSoft,
    outline: p.border,
    outlineVariant: p.border,
    error: p.danger,
    onError: Colors.white,
    errorContainer: p.dangerSoft,
  );

  TextStyle s(double size, FontWeight weight, Color color,
          {double height = 1.45}) =>
      TextStyle(
          fontFamily: adminFontFamily,
          fontSize: size,
          fontWeight: weight,
          color: color,
          height: height);

  final textTheme = TextTheme(
    displaySmall: s(30, FontWeight.w800, p.textPrimary, height: 1.2),
    headlineMedium: s(26, FontWeight.w800, p.textPrimary, height: 1.25),
    headlineSmall: s(22, FontWeight.w800, p.textPrimary, height: 1.3),
    titleLarge: s(18, FontWeight.w700, p.textPrimary, height: 1.35),
    titleMedium: s(16, FontWeight.w700, p.textPrimary),
    titleSmall: s(14, FontWeight.w700, p.textPrimary),
    bodyLarge: s(15, FontWeight.w400, p.textPrimary),
    bodyMedium: s(14, FontWeight.w400, p.textPrimary),
    bodySmall: s(12.5, FontWeight.w400, p.textSecondary),
    labelLarge: s(14, FontWeight.w700, p.textPrimary),
    labelMedium: s(12.5, FontWeight.w700, p.textSecondary),
    labelSmall: s(11.5, FontWeight.w700, p.textMuted),
  );

  final radius = BorderRadius.circular(AdminRadius.md);
  const buttonPadding = EdgeInsets.symmetric(horizontal: 16, vertical: 10);
  const buttonSize = Size(0, 40);
  final buttonText = s(14, FontWeight.w700, p.textPrimary);

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    fontFamily: adminFontFamily,
    colorScheme: scheme,
    textTheme: textTheme,
    scaffoldBackgroundColor: p.background,
    canvasColor: p.surface,
    dividerColor: p.border,
    extensions: [p],
    visualDensity: VisualDensity.standard,
    splashFactory: InkSparkle.splashFactory,
    dividerTheme: DividerThemeData(color: p.border, space: 1, thickness: 1),
    cardTheme: CardThemeData(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: p.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AdminRadius.lg),
        side: BorderSide(color: p.border),
      ),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: p.surface,
      foregroundColor: p.textPrimary,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleTextStyle: textTheme.titleMedium,
      shape: Border(bottom: BorderSide(color: p.border)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: p.surface,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      labelStyle: s(13.5, FontWeight.w400, p.textSecondary),
      floatingLabelStyle: s(13, FontWeight.w700, primary),
      hintStyle: s(13.5, FontWeight.w400, p.textMuted),
      helperStyle: s(12, FontWeight.w400, p.textMuted),
      prefixIconColor: p.textMuted,
      suffixIconColor: p.textMuted,
      border: OutlineInputBorder(
          borderRadius: radius, borderSide: BorderSide(color: p.border)),
      enabledBorder: OutlineInputBorder(
          borderRadius: radius, borderSide: BorderSide(color: p.border)),
      focusedBorder: OutlineInputBorder(
          borderRadius: radius,
          borderSide: BorderSide(color: primary, width: 1.5)),
      errorBorder: OutlineInputBorder(
          borderRadius: radius, borderSide: BorderSide(color: p.danger)),
      focusedErrorBorder: OutlineInputBorder(
          borderRadius: radius,
          borderSide: BorderSide(color: p.danger, width: 1.5)),
      disabledBorder: OutlineInputBorder(
          borderRadius: radius,
          borderSide: BorderSide(color: p.border.withValues(alpha: .6))),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: buttonSize,
        padding: buttonPadding,
        shape: RoundedRectangleBorder(borderRadius: radius),
        textStyle: buttonText,
        elevation: 0,
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        minimumSize: buttonSize,
        padding: buttonPadding,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: radius),
        textStyle: buttonText,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: buttonSize,
        padding: buttonPadding,
        foregroundColor: p.textPrimary,
        side: BorderSide(color: p.border),
        shape: RoundedRectangleBorder(borderRadius: radius),
        textStyle: buttonText,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: buttonSize,
        padding: buttonPadding,
        shape: RoundedRectangleBorder(borderRadius: radius),
        textStyle: buttonText,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        foregroundColor: p.textSecondary,
        shape: RoundedRectangleBorder(borderRadius: radius),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: p.surface,
      selectedColor: p.infoSoft,
      side: BorderSide(color: p.border),
      labelStyle: s(13, FontWeight.w700, p.textSecondary),
      secondaryLabelStyle: s(13, FontWeight.w700, primary),
      shape: RoundedRectangleBorder(borderRadius: radius),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      showCheckmark: false,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: p.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 8,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AdminRadius.lg)),
      titleTextStyle: textTheme.titleLarge,
      contentTextStyle: textTheme.bodyMedium,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: dark ? const Color(0xFF1C3243) : YallaColors.navy,
      contentTextStyle: s(14, FontWeight.w400, Colors.white),
      shape: RoundedRectangleBorder(borderRadius: radius),
      insetPadding: const EdgeInsets.all(16),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: dark ? const Color(0xFF223A4D) : YallaColors.navy,
        borderRadius: BorderRadius.circular(AdminRadius.sm),
      ),
      textStyle: s(12, FontWeight.w400, Colors.white),
      waitDuration: const Duration(milliseconds: 400),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: p.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 6,
      textStyle: textTheme.bodyMedium,
      shape: RoundedRectangleBorder(
          borderRadius: radius, side: BorderSide(color: p.border)),
    ),
    menuTheme: MenuThemeData(
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(p.surface),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        shape: WidgetStatePropertyAll(RoundedRectangleBorder(
            borderRadius: radius, side: BorderSide(color: p.border))),
      ),
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: primary,
      unselectedLabelColor: p.textSecondary,
      labelStyle: s(14, FontWeight.w700, primary),
      unselectedLabelStyle: s(14, FontWeight.w400, p.textSecondary),
      indicatorColor: primary,
      indicatorSize: TabBarIndicatorSize.label,
      dividerColor: p.border,
      tabAlignment: TabAlignment.start,
      overlayColor: WidgetStatePropertyAll(primary.withValues(alpha: .06)),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((states) =>
          states.contains(WidgetState.selected) ? Colors.white : p.textMuted),
      trackColor: WidgetStateProperty.resolveWith((states) =>
          states.contains(WidgetState.selected) ? primary : p.neutralSoft),
      trackOutlineColor: WidgetStateProperty.resolveWith((states) =>
          states.contains(WidgetState.selected) ? primary : p.border),
    ),
    checkboxTheme: CheckboxThemeData(
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AdminRadius.sm / 2)),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: p.textSecondary,
      textColor: p.textPrimary,
      titleTextStyle: textTheme.bodyMedium,
      subtitleTextStyle: textTheme.bodySmall,
      shape: RoundedRectangleBorder(borderRadius: radius),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: primary,
      linearTrackColor: p.infoSoft,
    ),
    dataTableTheme: DataTableThemeData(
      headingTextStyle: s(12.5, FontWeight.w700, p.textSecondary),
      dataTextStyle: s(13.5, FontWeight.w400, p.textPrimary),
      headingRowColor: WidgetStatePropertyAll(p.surfaceMuted),
      dividerThickness: 1,
    ),
    drawerTheme: DrawerThemeData(
      backgroundColor: p.sidebar,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(),
      width: 288,
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: radius)),
        side: WidgetStatePropertyAll(BorderSide(color: p.border)),
      ),
    ),
  );
}
