import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:manyui/manyui.dart';
import 'package:manymath/src/document_view.dart';
import 'package:manymath/src/theme.dart';

import 'support/integration_fixtures.dart';

/// The web build must not reach fonts.gstatic.com: Flutter's engine fetches
/// Roboto from there unless the app declares that family, and fetches Noto
/// glyph fallbacks for any character no bundled font covers.
void main() {
  final pubspec = appFile('pubspec.yaml').readAsStringSync();

  test('Roboto and the symbol fallbacks are bundled with their licences', () {
    for (final (family, asset) in <(String, String)>[
      ('Roboto', 'fonts/roboto/Roboto-Regular.ttf'),
      ('Noto Sans Math', 'fonts/noto/NotoSansMath-Regular.ttf'),
      ('Noto Sans Symbols 2', 'fonts/noto/NotoSansSymbols2-Regular.ttf'),
      ('Noto Serif Scripts', 'fonts/noto/NotoSerif-Scripts.ttf'),
    ]) {
      expect(pubspec, contains('- family: $family\n'));
      expect(pubspec, contains('- asset: $asset\n'));
      expect(appFile(asset).existsSync(), isTrue, reason: asset);
    }
    for (final licence in <String>[
      'fonts/roboto/LICENSE.txt',
      'fonts/noto/OFL.txt',
    ]) {
      expect(pubspec, contains('- $licence\n'));
      expect(appFile(licence).existsSync(), isTrue, reason: licence);
    }
  });

  test(
    'document, source and interface text fall back to the bundled symbol fonts',
    () {
      expect(symbolFontFallback, <String>[
        'Noto Serif Scripts',
        'Noto Sans Math',
        'Noto Sans Symbols 2',
      ]);
      expect(monoFontFallback, containsAll(symbolFontFallback));
      for (final theme in <MThemeData>[
        manyMathLightTheme(),
        manyMathDarkTheme(),
        manyMathTerminalTheme(),
        manyMathNightTheme(),
      ]) {
        final type = theme.typography;
        for (final style in <TextStyle>[
          type.title,
          type.body,
          type.bodySmall,
          type.label,
          type.caption,
          type.code,
        ]) {
          final fallback = style.fontFamilyFallback!;
          expect(fallback, containsAll(symbolFontFallback));
          // Noto Sans Math has Latin letters, so the interface face must
          // come first or the chrome is set in the math font.
          expect(fallback, contains('Roboto'));
          expect(
            fallback.indexOf('Roboto'),
            lessThan(fallback.indexOf(symbolFontFallback.first)),
          );
        }
      }
    },
  );

  test(
    'the web bootstrap keeps CanvasKit and font fallbacks on the origin',
    () {
      final bootstrap = appFile('web/flutter_bootstrap.js').readAsStringSync();
      expect(bootstrap, contains('canvasKitBaseUrl: "canvaskit/"'));
      expect(
        bootstrap,
        contains('fontFallbackBaseUrl: "assets/fonts/fallback/"'),
      );
    },
  );
}
