import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// Colours the usual [ColorScheme] has no place for.
class PhyleColors extends ThemeExtension<PhyleColors> {
  const PhyleColors({
    required this.sunken,
    required this.track,
    required this.raised,
    required this.faint,
    required this.good,
    required this.goodSoft,
  });

  /// Behind the sidebar and quiet notes.
  final Color sunken;

  /// Behind segmented controls and progress rings.
  final Color track;

  /// The chosen part of a segmented control.
  final Color raised;

  /// Placeholders: clearly lighter than anything typed.
  final Color faint;

  final Color good;
  final Color goodSoft;

  static const light = PhyleColors(
    sunken: Color(0xFFEEF0F4),
    track: Color(0xFFE4E8EF),
    raised: Color(0xFFFFFFFF),
    faint: Color(0xFFA9AFBB),
    good: Color(0xFF15793F),
    goodSoft: Color(0xFFE2F4E9),
  );
  static const dark = PhyleColors(
    sunken: Color(0xFF22262D),
    track: Color(0xFF333945),
    raised: Color(0xFF4F596A),
    faint: Color(0xFF626A78),
    good: Color(0xFF45CE82),
    goodSoft: Color(0xFF173527),
  );

  static PhyleColors of(BuildContext context) =>
      Theme.of(context).extension<PhyleColors>()!;

  @override
  PhyleColors copyWith() => this;

  @override
  PhyleColors lerp(PhyleColors? other, double t) =>
      t < 0.5 || other == null ? this : other;
}

/// One corner radius for cards, one for controls.
const cardRadius = 14.0;
const controlRadius = 11.0;

/// From here on there is room for the sidebar.
const wideLayout = 760.0;

/// Digits and letters of equal width, for codes.
String get codeFont => switch (defaultTargetPlatform) {
  TargetPlatform.windows => 'Consolas',
  TargetPlatform.macOS || TargetPlatform.iOS => 'Menlo',
  _ => 'monospace',
};

ThemeData phyleTheme(Brightness brightness) {
  final light = brightness == Brightness.light;
  final colors = light ? PhyleColors.light : PhyleColors.dark;
  final accent = Color(light ? 0xFF0B66D0 : 0xFF62A3FF);
  final fill = Color(light ? 0xFF0B66D0 : 0xFF1F6FE5);
  final ink = Color(light ? 0xFF171A20 : 0xFFF0F2F6);
  final soft = Color(light ? 0xFF5B6270 : 0xFFA9B0BC);
  final line = Color(light ? 0xFFDDE1E8 : 0xFF353B48);
  final strongLine = Color(light ? 0xFFC3CAD5 : 0xFF4A5363);
  final surface = Color(light ? 0xFFFFFFFF : 0xFF23272F);
  final window = Color(light ? 0xFFF7F8FA : 0xFF1B1E24);
  final accentSoft = Color(light ? 0xFFE3EEFC : 0xFF1D3355);

  final scheme =
      ColorScheme.fromSeed(
        seedColor: const Color(0xFF0B66D0),
        brightness: brightness,
      ).copyWith(
        primary: accent,
        onPrimary: Colors.white,
        primaryContainer: accentSoft,
        onPrimaryContainer: accent,
        secondaryContainer: accentSoft,
        onSecondaryContainer: accent,
        surface: surface,
        onSurface: ink,
        onSurfaceVariant: soft,
        surfaceContainerLowest: surface,
        surfaceContainerLow: surface,
        surfaceContainer: colors.sunken,
        surfaceContainerHigh: surface,
        surfaceContainerHighest: colors.track,
        surfaceTint: Colors.transparent,
        outline: strongLine,
        outlineVariant: line,
        error: Color(light ? 0xFFC53434 : 0xFFFF7B7B),
      );

  // Keyboard focus is always a clear outline.
  WidgetStateProperty<BorderSide?> side(Color focus, [BorderSide? rest]) =>
      WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.focused)
            ? BorderSide(color: focus, width: 2)
            : rest,
      );
  final shape = WidgetStatePropertyAll(
    RoundedRectangleBorder(borderRadius: BorderRadius.circular(controlRadius)),
  );
  // Button and dialog styles replace the usual ones, font included.
  final typography = Typography.material2021(platform: defaultTargetPlatform);
  final base = (light ? typography.black : typography.white).bodyMedium!;
  TextStyle font(double size, FontWeight weight) => TextStyle(
    fontFamily: base.fontFamily,
    fontFamilyFallback: base.fontFamilyFallback,
    fontSize: size,
    fontWeight: weight,
  );
  final label = WidgetStatePropertyAll(font(14, FontWeight.w600));
  const padding = WidgetStatePropertyAll(
    EdgeInsets.symmetric(horizontal: 16, vertical: 12),
  );
  OutlineInputBorder border(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(controlRadius),
        borderSide: BorderSide(color: color, width: width),
      );

  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    extensions: [colors],
    scaffoldBackgroundColor: window,
    splashFactory: defaultTargetPlatform == TargetPlatform.android
        ? null
        : NoSplash.splashFactory,
    filledButtonTheme: FilledButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.disabled) ? colors.track : fill,
        ),
        side: side(ink),
        shape: shape,
        textStyle: label,
        padding: padding,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStatePropertyAll(surface),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.disabled) ? colors.faint : ink,
        ),
        iconColor: WidgetStatePropertyAll(soft),
        side: side(accent, BorderSide(color: line)),
        shape: shape,
        textStyle: label,
        padding: padding,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: ButtonStyle(
        side: side(accent),
        shape: shape,
        textStyle: WidgetStatePropertyAll(font(13, FontWeight.w600)),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(
        iconColor: WidgetStatePropertyAll(soft),
        side: side(accent),
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      hintStyle: TextStyle(color: colors.faint),
      enabledBorder: border(line),
      disabledBorder: border(line),
      focusedBorder: border(accent, 2),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      titleTextStyle: font(19, FontWeight.w700).copyWith(color: ink),
      constraints: const BoxConstraints(minWidth: 280, maxWidth: 460),
    ),
    dividerTheme: DividerThemeData(color: line, space: 1, thickness: 1),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: colors.sunken,
      indicatorColor: accentSoft,
    ),
  );
}
