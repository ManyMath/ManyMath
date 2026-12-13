import 'package:flutter/widgets.dart';
import 'package:manyui/manyui.dart';

const Color manyMathGreen = Color(0xFF2E7D32);
const Color manyMathGreenDark = Color(0xFF78C87C);

/// The phosphor green shared by the app-wide terminal mode and its toggle
/// icon, matching the preview pane's terminal ink.
const Color manyMathTerminalGreen = Color(0xFF33FF33);

/// The red shared by the app-wide night mode and its toggle icon, matching
/// the preview pane's night ink. Saturated reds optically vibrate on black
/// and read poorly even when they pass WCAG contrast, so this is a lighter,
/// desaturated red (8.6:1 on black) rather than a pure #FF3333-style one.
const Color manyMathNightRed = Color(0xFFFF8080);

/// The app-wide color schemes; the document preview follows the same mode,
/// so one header toggle restyles the whole window at once. System only
/// exists as a starting point; the toggle scrolls the explicit
/// light -> dark -> terminal -> night -> light cycle.
enum AppThemeMode { system, light, dark, terminal, night }

extension AppThemeModeCycling on AppThemeMode {
  AppThemeMode get next => switch (this) {
    AppThemeMode.light => AppThemeMode.dark,
    AppThemeMode.dark => AppThemeMode.terminal,
    AppThemeMode.terminal => AppThemeMode.night,
    AppThemeMode.night || AppThemeMode.system => AppThemeMode.light,
  };

  String get label => switch (this) {
    AppThemeMode.system => 'System',
    AppThemeMode.light => 'Light',
    AppThemeMode.dark => 'Dark',
    AppThemeMode.terminal => 'Terminal',
    AppThemeMode.night => 'Night',
  };
}

/// Bundled fonts for the characters the text fonts lack: superscript and
/// subscript digits (footnote marks among them), proof end marks, check
/// marks, arrows and other symbols. Without them the web engine fetches Noto
/// fonts from fonts.gstatic.com, or draws empty boxes when it is kept on the
/// app's own origin.
const List<String> symbolFontFallback = <String>[
  'Noto Serif Scripts',
  'Noto Sans Math',
  'Noto Sans Symbols 2',
];

// Roboto goes ahead of the symbol fonts: on the web none of the workbench
// families exist, and Noto Sans Math has Latin letters of its own, so without
// it the interface would be set in the math font.
TextStyle _withSymbols(TextStyle style) => style.copyWith(
  fontFamilyFallback: <String>[
    ...?style.fontFamilyFallback,
    'Roboto',
    ...symbolFontFallback,
  ],
);

/// ManyUI's workbench type with the symbol fonts behind every slot, so
/// document names, headings in the outline and problem text in the chrome
/// show the same characters as the preview.
final MTypography manyMathTypography = () {
  const base = MTypography.workbench();
  return MTypography(
    displayLarge: _withSymbols(base.displayLarge),
    displaySmall: _withSymbols(base.displaySmall),
    headlineLarge: _withSymbols(base.headlineLarge),
    headlineSmall: _withSymbols(base.headlineSmall),
    title: _withSymbols(base.title),
    body: _withSymbols(base.body),
    bodySmall: _withSymbols(base.bodySmall),
    label: _withSymbols(base.label),
    caption: _withSymbols(base.caption),
    code: _withSymbols(base.code),
  );
}();

MThemeData manyMathLightTheme() {
  return MThemeData.workbenchLight(
    primary: manyMathGreen,
  ).copyWith(typography: manyMathTypography);
}

MThemeData manyMathDarkTheme() {
  return MThemeData.workbenchDark(
    primary: manyMathGreenDark,
    primaryForeground: const Color(0xFF0E1E12),
  ).copyWith(typography: manyMathTypography);
}

/// Green-on-black terminal theme: the same layering as night mode with
/// every text and accent token pulled toward [manyMathTerminalGreen].
MThemeData manyMathTerminalTheme() {
  const Color green = manyMathTerminalGreen;
  return MThemeData(
    colors: MColorScheme(
      background: const Color(0xFF000000),
      foreground: green,
      card: const Color(0xFF0A0A0A),
      cardForeground: green,
      popover: const Color(0xFF0A0A0A),
      popoverForeground: green,
      primary: green,
      primaryForeground: const Color(0xFF000000),
      secondary: const Color(0xFF0F1F0F),
      secondaryForeground: const Color(0xFF66FF66),
      muted: const Color(0xFF0A140A),
      mutedForeground: const Color(0xFF55B355),
      accent: Color.alphaBlend(
        green.withValues(alpha: 0.16),
        const Color(0xFF0A140A),
      ),
      accentForeground: green,
      destructive: const Color(0xFFB94350),
      destructiveForeground: const Color(0xFFFFFFFF),
      border: const Color(0xFF143314),
      input: const Color(0xFF184018),
      ring: green,
    ),
    typography: manyMathTypography,
    radius: 7,
  );
}

/// Red-on-black night theme: the workbench dark layering with every text
/// and accent token pulled toward [manyMathNightRed].
MThemeData manyMathNightTheme() {
  const Color red = manyMathNightRed;
  return MThemeData(
    colors: MColorScheme(
      background: const Color(0xFF000000),
      foreground: red,
      card: const Color(0xFF0A0A0A),
      cardForeground: red,
      popover: const Color(0xFF0A0A0A),
      popoverForeground: red,
      primary: red,
      primaryForeground: const Color(0xFF000000),
      secondary: const Color(0xFF1F0F0F),
      secondaryForeground: const Color(0xFFFF6666),
      muted: const Color(0xFF140A0A),
      // 5.3:1 on the muted surface and 5.7:1 on black (AA for body text).
      mutedForeground: const Color(0xFFC86A6A),
      accent: Color.alphaBlend(
        red.withValues(alpha: 0.16),
        const Color(0xFF140A0A),
      ),
      accentForeground: red,
      destructive: const Color(0xFFB94350),
      destructiveForeground: const Color(0xFFFFFFFF),
      border: const Color(0xFF331414),
      input: const Color(0xFF401818),
      ring: red,
    ),
    typography: manyMathTypography,
    radius: 7,
  );
}
