import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Brand palette, matched to sevahey.com.
class SevaColors {
  static const pearl = Color(0xFFFAF9F7); // page background
  static const snow = Color(0xFFFFFFFF); // cards
  static const ink = Color(0xFF000000); // headings
  static const body = Color(0xFF232529); // body text
  static const slate = Color(0xFF324158); // secondary text
  static const stone = Color(0xFF696F7B); // muted text
  static const rule = Color(0xFFECECEA); // hairlines
  static const ash = Color(0xFFCFCFCF);
  static const rust = Color(0xFF92441F); // links, accents
  static const sunset = Color(0xFFD8723C);
  static const peach = Color(0xFFF7D6BF); // primary pill buttons
  static const sage = Color(0xFFC8D5B9);
  static const sky = Color(0xFF8FC1E3);
}

/// Serif for display text (Source Serif 4), Inter for everything else,
/// like the website. Fonts come from google_fonts and are cached after the
/// first launch; until then the system font is used.
ThemeData buildTheme() {
  final scheme = const ColorScheme(
    brightness: Brightness.light,
    primary: SevaColors.rust,
    onPrimary: SevaColors.snow,
    primaryContainer: SevaColors.peach,
    onPrimaryContainer: SevaColors.ink,
    secondary: SevaColors.slate,
    onSecondary: SevaColors.snow,
    secondaryContainer: Color(0xFFF1EEE9),
    onSecondaryContainer: SevaColors.body,
    tertiary: SevaColors.sunset,
    onTertiary: SevaColors.snow,
    error: Color(0xFFB3261E),
    onError: SevaColors.snow,
    errorContainer: Color(0xFFF9DEDC),
    onErrorContainer: Color(0xFF410E0B),
    surface: SevaColors.pearl,
    onSurface: SevaColors.body,
    onSurfaceVariant: SevaColors.stone,
    surfaceContainerHighest: Color(0xFFF1EEE9),
    outline: SevaColors.ash,
    outlineVariant: SevaColors.rule,
  );

  final inter = GoogleFonts.interTextTheme();
  TextStyle serif(TextStyle? base, {FontWeight weight = FontWeight.w300}) =>
      GoogleFonts.sourceSerif4(
          textStyle: base, fontWeight: weight, color: SevaColors.ink);

  final text = inter
      .copyWith(
        displaySmall: serif(inter.displaySmall),
        headlineLarge: serif(inter.headlineLarge),
        headlineMedium: serif(inter.headlineMedium),
        headlineSmall: serif(inter.headlineSmall),
        titleLarge: serif(inter.titleLarge, weight: FontWeight.w400),
        titleMedium: serif(inter.titleMedium, weight: FontWeight.w400)
            .copyWith(fontSize: 19),
      )
      .apply(bodyColor: SevaColors.body, displayColor: SevaColors.ink);

  final pill = const StadiumBorder();
  final base = ThemeData(colorScheme: scheme, useMaterial3: true, textTheme: text);

  return base.copyWith(
    scaffoldBackgroundColor: SevaColors.pearl,
    splashFactory: InkSparkle.splashFactory,
    appBarTheme: AppBarTheme(
      backgroundColor: SevaColors.pearl,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      foregroundColor: SevaColors.ink,
      titleTextStyle: GoogleFonts.sourceSerif4(
          fontSize: 24, fontWeight: FontWeight.w400, color: SevaColors.ink),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: SevaColors.snow,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: SevaColors.rule),
      ),
    ),
    dividerTheme: const DividerThemeData(color: SevaColors.rule, thickness: 1),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: SevaColors.snow,
      hintStyle: const TextStyle(color: SevaColors.stone),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: SevaColors.rule),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: SevaColors.rule),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: SevaColors.rust, width: 1.5),
      ),
    ),
    // Website CTA: peach pill with black, semi-bold text.
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: SevaColors.peach,
        foregroundColor: SevaColors.ink,
        disabledBackgroundColor: SevaColors.rule,
        minimumSize: const Size(0, 48),
        padding: const EdgeInsets.symmetric(horizontal: 22),
        textStyle: GoogleFonts.inter(fontSize: 16, fontWeight: FontWeight.w600),
        shape: pill,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: SevaColors.ink,
        backgroundColor: SevaColors.snow,
        minimumSize: const Size(0, 44),
        side: const BorderSide(color: SevaColors.rule),
        textStyle: GoogleFonts.inter(fontSize: 15, fontWeight: FontWeight.w500),
        shape: pill,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: SevaColors.rust,
        textStyle: GoogleFonts.inter(fontSize: 15, fontWeight: FontWeight.w600),
        shape: pill,
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: SevaColors.snow,
      selectedColor: SevaColors.peach,
      side: const BorderSide(color: SevaColors.rule),
      shape: pill,
      labelStyle: GoogleFonts.inter(fontSize: 14, color: SevaColors.body),
      showCheckmark: false,
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        backgroundColor: SevaColors.snow,
        selectedBackgroundColor: SevaColors.peach,
        selectedForegroundColor: SevaColors.ink,
        side: const BorderSide(color: SevaColors.rule),
      ),
    ),
    progressIndicatorTheme:
        const ProgressIndicatorThemeData(color: SevaColors.rust),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: SevaColors.body,
      contentTextStyle: GoogleFonts.inter(color: SevaColors.snow),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
  );
}
