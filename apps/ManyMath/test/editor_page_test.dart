import 'dart:async';
import 'dart:ui' show ViewFocusDirection, ViewFocusEvent, ViewFocusState;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:manymath/src/app.dart';
import 'package:manymath/src/branding.dart';
import 'package:manymath/src/document_browser.dart';
import 'package:manymath/src/document_store.dart';
import 'package:manymath/src/document_view.dart';
import 'package:manymath/src/editor_page.dart';
import 'package:manymath/src/file_actions_button.dart';
import 'package:manymath/src/find_replace.dart';
import 'package:manymath/src/formula_check.dart';
import 'package:manymath/src/latex_document.dart';
import 'package:manymath/src/page_setup.dart';
import 'package:manymath/src/papers.dart';
import 'package:manymath/src/preview_theme.dart';
import 'package:manymath/src/tex_files.dart';
import 'package:manymath/src/theme.dart';
import 'package:manyui/manyui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'quota_preferences.dart';
import 'support/integration_fixtures.dart';

void main() {
  Future<void> settleRender(WidgetTester tester) async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pumpAndSettle();
  }

  Future<DocumentStore> pumpEditor(
    WidgetTester tester, {
    Size size = const Size(1280, 800),
    Future<void> Function()? engineInitializer,
    String initialSource = 'Initial document',
    DocumentStore? store,
    List<FormulaIssue> Function(List<DocBlock>)? formulaChecker,
    bool persistentStorage = true,
    AppThemeMode themeMode = AppThemeMode.light,
    Future<ImportedTexDocument?> Function()? openTex,
    SaveTex? saveTex,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final documentStore =
        store ??
        DocumentStore.inMemory(
          documents: <ManyMathDocument>[
            ManyMathDocument(
              id: 'test-document',
              name: 'Test document',
              source: initialSource,
              updatedAt: DateTime.utc(2026),
            ),
          ],
        );
    await tester.pumpWidget(
      ManyMathApp(
        store: documentStore,
        engineInitializer: engineInitializer ?? () async {},
        formulaChecker: formulaChecker ?? (_) => const <FormulaIssue>[],
        initialThemeMode: themeMode,
        persistentStorage: persistentStorage,
        openTex: openTex ?? () async => null,
        saveTex: saveTex ?? (_, _, _) async => null,
      ),
    );
    await tester.pump();
    await tester.pump();
    await settleRender(tester);
    return documentStore;
  }

  testWidgets('file menu button shows the overflow glyph alone', (
    tester,
  ) async {
    await pumpEditor(tester);

    final button = find.byWidgetPredicate(
      (widget) => widget is MButton && widget.semanticLabel == 'More actions',
    );
    expect(button, findsOneWidget);
    final icons = find.descendant(of: button, matching: find.byType(MIcon));
    expect(icons, findsOneWidget);
    expect(tester.widget<MIcon>(icons).icon, MIconData.moreHorizontal);

    // Icon-only buttons name themselves on hover.
    for (final message in <String>[
      'More actions',
      'Document actions',
      'Page setup',
      'Preview font',
      'Use dark theme',
    ]) {
      expect(
        find.byWidgetPredicate(
          (widget) => widget is MTooltip && widget.message == message,
        ),
        findsOneWidget,
        reason: message,
      );
    }

    await tester.tap(button);
    await tester.pump();
    expect(find.text('New document'), findsOneWidget);
    // Printing needs the browser; tests run as a desktop build.
    expect(find.text('Print / PDF…'), findsNothing);
    // Menu rows are labels only: no icon repeats the label.
    expect(
      find.descendant(
        of: find.widgetWithText(MListTile, 'Export .tex'),
        matching: find.byType(MIcon),
      ),
      findsNothing,
    );
  });

  testWidgets('desktop workspace presents resizable source and preview panes', (
    tester,
  ) async {
    await pumpEditor(tester);

    expect(find.byType(MResizable), findsNWidgets(2));
    expect(
      find.byWidgetPredicate(
        (widget) => widget is MSegmentedControl<EditorSurface>,
      ),
      findsNothing,
    );
    expect(find.byType(EditableText), findsOneWidget);
    // An up-to-date preview needs no badge.
    expect(find.text('Rendered'), findsNothing);
    expect(find.bySemanticsLabel(RegExp('^Preview status')), findsNothing);
    expect(find.text('Documents'), findsOneWidget);
    // A saved document needs no badge either.
    expect(find.byType(MBadge), findsNothing);
    expect(find.bySemanticsLabel('LaTeX source editor'), findsOneWidget);
    expect(
      find.bySemanticsLabel('Source and preview pane sizes'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop panes independently minimize, expand, and fullscreen', (
    tester,
  ) async {
    await pumpEditor(tester);

    expect(find.bySemanticsLabel('Minimize documents'), findsOneWidget);
    expect(find.bySemanticsLabel('Minimize source'), findsOneWidget);
    expect(find.bySemanticsLabel('Minimize preview'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Minimize documents'));
    await tester.pump();

    expect(
      find.byKey(const ValueKey<String>('expand-Documents-pane')),
      findsOneWidget,
    );
    expect(find.byType(EditableText), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey<String>('expand-Documents-pane')),
    );
    await tester.pump();

    expect(find.bySemanticsLabel('Minimize documents'), findsOneWidget);
    expect(find.byType(EditableText), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Minimize source'));
    await tester.pump();

    expect(
      find.byKey(const ValueKey<String>('expand-Source-pane')),
      findsOneWidget,
    );
    // A folded pane is its name alone; no glyph repeats it.
    expect(
      find.descendant(
        of: find.byKey(const ValueKey<String>('expand-Source-pane')),
        matching: find.text('Source'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey<String>('expand-Source-pane')),
        matching: find.byType(MIcon),
      ),
      findsNothing,
    );
    expect(find.byType(MResizable), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('expand-Source-pane')));
    await tester.pump();

    expect(find.byType(MResizable), findsNWidgets(2));

    await tester.tap(find.bySemanticsLabel('Minimize preview'));
    await tester.pump();

    expect(
      find.byKey(const ValueKey<String>('expand-Preview-pane')),
      findsOneWidget,
    );
    expect(find.byType(EditableText), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('expand-Preview-pane')));
    await tester.pump();

    expect(find.byType(MResizable), findsNWidgets(2));

    expect(find.bySemanticsLabel('Maximize preview'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Maximize preview'));
    await tester.pump();

    expect(find.byType(MResizable), findsNothing);
    expect(find.byType(EditableText), findsNothing);
    expect(
      find.byKey(const ValueKey<String>('expand-Documents-pane')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('expand-Source-pane')),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('Restore split view'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('expand-Source-pane')));
    await tester.pump();

    expect(find.byType(MResizable), findsOneWidget);
    expect(find.byType(EditableText), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('expand-Documents-pane')),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('Maximize preview'), findsOneWidget);
  });

  testWidgets('documents pane separator drags to resize', (tester) async {
    await pumpEditor(tester);

    final browser = find.byType(DocumentBrowser);
    expect(browser, findsOneWidget);
    final before = tester.getSize(browser).width;

    final resizable = find.bySemanticsLabel('Documents and editor pane sizes');
    expect(resizable, findsOneWidget);
    final rect = tester.getRect(resizable);
    await tester.dragFrom(
      Offset(rect.left + before, rect.center.dy),
      const Offset(80, 0),
    );
    await tester.pump();

    expect(tester.getSize(browser).width, greaterThan(before));
  });

  testWidgets('source maximize minimizes the other panes', (tester) async {
    await pumpEditor(tester);

    expect(find.bySemanticsLabel('Maximize source'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Maximize source'));
    await tester.pump();

    expect(find.byType(MResizable), findsNothing);
    expect(find.byType(EditableText), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('expand-Preview-pane')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('expand-Documents-pane')),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('Restore split view'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Restore split view'));
    await tester.pump();

    expect(find.byType(MResizable), findsNWidgets(2));
    expect(find.bySemanticsLabel('Maximize source'), findsOneWidget);
  });

  testWidgets('compact workspace switches between source and preview', (
    tester,
  ) async {
    await pumpEditor(tester, size: const Size(390, 844));

    final segmentedControl = find.byWidgetPredicate(
      (widget) => widget is MSegmentedControl<EditorSurface>,
    );
    expect(segmentedControl, findsOneWidget);
    // Folding a pane means nothing here, so neither pane offers it.
    expect(find.bySemanticsLabel('Minimize source'), findsNothing);
    expect(find.bySemanticsLabel('Minimize preview'), findsNothing);
    expect(find.byType(MResizable), findsNothing);
    expect(find.text('Documents'), findsNothing);
    expect(find.bySemanticsLabel('Open documents'), findsOneWidget);
    expect(tester.widget<IndexedStack>(find.byType(IndexedStack)).index, 0);

    await tester.tap(
      find.descendant(of: segmentedControl, matching: find.text('Preview')),
    );
    await tester.pump();

    expect(tester.widget<IndexedStack>(find.byType(IndexedStack)).index, 1);
    expect(find.bySemanticsLabel('Rendered document preview'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone landscape keeps the editor usable without overflow', (
    tester,
  ) async {
    await pumpEditor(tester, size: const Size(844, 390));

    expect(find.byType(MResizable), findsOneWidget);
    expect(tester.getSize(find.byType(EditableText)).height, greaterThan(60));
    expect(tester.takeException(), isNull);
  });

  testWidgets('unavailable local storage is clearly disclosed', (tester) async {
    await pumpEditor(tester, persistentStorage: false);

    expect(find.text('Not saved'), findsOneWidget);
    expect(
      find.textContaining('Documents are not being saved'),
      findsOneWidget,
    );
  });

  testWidgets('a save that failed while loading is reported', (tester) async {
    final store = await DocumentStore.load(
      preferences: QuotaPreferences(<String, Object>{}),
    );
    await pumpEditor(tester, store: store);

    expect(
      find.text(
        'Could not save the document on this device. Export it as .tex to keep a copy.',
      ),
      findsOneWidget,
    );
    expect(find.text('Save failed'), findsOneWidget);
    expect(store.documents, hasLength(papers.length));
  });

  testWidgets('a failing save is announced once while typing continues', (
    tester,
  ) async {
    final store = await DocumentStore.load(
      preferences: QuotaPreferences(<String, Object>{}),
    );
    await pumpEditor(tester, store: store);
    expect(
      find.text(
        'Could not save the document on this device. Export it as .tex to keep a copy.',
      ),
      findsOneWidget,
    );

    for (final text in <String>['One', 'One two', 'One two three']) {
      await tester.enterText(
        find.bySemanticsLabel('LaTeX source editor'),
        text,
      );
      await tester.pump();
      await tester.pump();
    }

    // The badge keeps reporting the failure; the toast does not pile up.
    expect(find.text('Save failed'), findsOneWidget);
    expect(
      find.text(
        'Could not save the document on this device. Export it as .tex to keep a copy.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('recovered data can be copied and dismissed', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      DocumentStore.documentsStorageKey: 'not json {',
    });
    final store = await DocumentStore.load(now: () => DateTime.utc(2026));
    expect(store.recoveryPayload, 'not json {');
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map<Object?, Object?>)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await pumpEditor(tester, store: store);

    expect(find.text('Some saved data could not be read'), findsOneWidget);
    await tester.tap(find.text('Copy data'));
    await tester.pump();
    expect(copied, 'not json {');

    await tester.tap(find.text('Dismiss'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pumpAndSettle();
    expect(store.recoveryPayload, isNull);
    expect(find.text('Some saved data could not be read'), findsNothing);
  });

  testWidgets('a narrow window says where to find recovered data', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      DocumentStore.documentsStorageKey: 'not json {',
    });
    final store = await DocumentStore.load(now: () => DateTime.utc(2026));
    await pumpEditor(tester, store: store, size: const Size(390, 844));

    expect(
      find.text(
        'Some saved data could not be read. Open Documents to keep or '
        'delete it.',
      ),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 6));
    expect(
      find.textContaining('Some saved data could not be read.'),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Some saved data could not be read.'),
      findsNothing,
    );
  });

  testWidgets('Enter in the new document name field creates it', (
    tester,
  ) async {
    final store = await pumpEditor(tester);
    await tester.tap(find.bySemanticsLabel('New document').first);
    await tester.pumpAndSettle();

    await tester.enterText(
      find.descendant(
        of: find.byType(MDialogContent),
        matching: find.byType(EditableText),
      ),
      'Week 2',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settleRender(tester);

    expect(find.byType(MDialogContent), findsNothing);
    expect(store.documents.first.name, 'Week 2');
  });

  testWidgets('compact document button opens the local document browser', (
    tester,
  ) async {
    await pumpEditor(tester, size: const Size(390, 844));

    await tester.tap(find.bySemanticsLabel('Open documents'));
    await tester.pumpAndSettle();

    expect(find.text('Documents'), findsOneWidget);
    expect(find.text('Test document'), findsWidgets);
    expect(find.bySemanticsLabel('Close documents'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the documents sheet shares the browser surface in dark mode', (
    tester,
  ) async {
    await pumpEditor(
      tester,
      size: const Size(390, 844),
      themeMode: AppThemeMode.dark,
    );

    await tester.tap(find.bySemanticsLabel('Open documents'));
    await tester.pumpAndSettle();

    final colors = MTheme.of(
      tester.element(find.byType(DocumentBrowser)),
    ).colors;
    expect(colors.card, isNot(colors.popover));
    // ManyUI's sheet paints the card surface the browser uses as a pane.
    final surfaces = tester
        .widgetList<DecoratedBox>(
          find.descendant(
            of: find.byType(MSheet),
            matching: find.byType(DecoratedBox),
          ),
        )
        .map((box) => box.decoration)
        .whereType<BoxDecoration>()
        .map((decoration) => decoration.color);
    expect(surfaces.first, colors.card);
    expect(surfaces, isNot(contains(colors.popover)));
  });

  testWidgets('compact document actions close the browser sheet first', (
    tester,
  ) async {
    await pumpEditor(tester, size: const Size(390, 844));

    await tester.tap(find.bySemanticsLabel('Open documents'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('New document'));
    await tester.pumpAndSettle();

    expect(find.bySemanticsLabel('Close documents'), findsNothing);
    expect(find.text('New document'), findsOneWidget);
    expect(find.text('Template'), findsOneWidget);
    expect(find.text('Create'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('app and document headings expose a useful hierarchy', (
    tester,
  ) async {
    await pumpEditor(
      tester,
      initialSource: r'''
\title{Structured document}
\begin{document}
\maketitle
\section{First section}
Content.
\end{document}
''',
    );

    final preview = find.byType(DocumentView);
    final documentTitle = find.descendant(
      of: preview,
      matching: find.text('Structured document'),
    );
    final sectionTitle = find.descendant(
      of: preview,
      matching: find.text('First section'),
    );

    expect(tester.getSemantics(find.text('ManyMath')).headingLevel, 1);
    expect(tester.getSemantics(documentTitle).headingLevel, 2);
    expect(tester.getSemantics(sectionTitle).headingLevel, 3);
  });

  testWidgets('preview lazily builds only visible document blocks', (
    tester,
  ) async {
    final source = List<String>.generate(
      300,
      (index) => 'Paragraph $index',
    ).join('\n\n');
    await pumpEditor(tester, initialSource: source);

    // Native compute can finish after pumpAndSettle finds no scheduled frames.
    // Wait for the mounted parsed model, rather than the early Rendered label.
    final parsing = Stopwatch()..start();
    while (true) {
      final previews = tester.widgetList<DocumentView>(
        find.byType(DocumentView),
      );
      if (previews.length == 1 && previews.single.blocks.length == 300) break;
      if (parsing.elapsed >= const Duration(seconds: 10)) {
        fail(
          'Timed out waiting for the mounted preview to contain 300 blocks.',
        );
      }
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();

    expect(find.text('Paragraph 0'), findsOneWidget);
    expect(find.text('Paragraph 299'), findsNothing);
    expect(
      find.descendant(
        of: find.byType(DocumentView),
        matching: find.byType(CustomScrollView),
      ),
      findsOneWidget,
    );
  });

  testWidgets('editing marks the preview pending until an explicit render', (
    tester,
  ) async {
    await pumpEditor(tester, initialSource: 'Original document');

    expect(find.text('Original document'), findsNWidgets(2));
    await tester.enterText(
      find.bySemanticsLabel('LaTeX source editor'),
      'Updated document',
    );
    await tester.pump();

    expect(find.text('Preview out of date'), findsOneWidget);
    expect(find.text('Original document'), findsOneWidget);
    expect(find.text('Updated document'), findsOneWidget);

    await tester.enterText(
      find.bySemanticsLabel('LaTeX source editor'),
      'Second edit is longer',
    );
    await tester.pump();

    // The word count describes the rendered document, not the pending edit.
    expect(find.text('2 words'), findsOneWidget);
    expect(find.text('Original document'), findsOneWidget);

    await tester.tap(find.text('Auto render'));
    await settleRender(tester);

    expect(find.text('Preview out of date'), findsNothing);
    expect(find.bySemanticsLabel(RegExp('^Preview status')), findsNothing);
    expect(find.text('4 words'), findsOneWidget);
    expect(find.text('Second edit is longer'), findsNWidgets(2));
    expect(find.text('Original document'), findsNothing);
  });

  testWidgets('the status bar counts words and nothing else', (tester) async {
    await pumpEditor(tester, initialSource: r'One $x$');
    expect(find.text('1 word'), findsOneWidget);
    expect(find.textContaining('formula'), findsNothing);
    expect(find.textContaining('character'), findsNothing);
    expect(find.textContaining('parsed in'), findsNothing);
  });

  testWidgets('the auto render button toggles automatic rendering on and off', (
    tester,
  ) async {
    var formulaChecks = 0;
    await pumpEditor(
      tester,
      initialSource: 'Original document',
      formulaChecker: (_) {
        formulaChecks += 1;
        return const <FormulaIssue>[];
      },
    );
    expect(formulaChecks, 1);

    final toggle = find.byWidgetPredicate(
      (widget) =>
          widget is MButton &&
          (widget.semanticLabel ?? '').startsWith('Auto render:'),
    );
    expect(tester.widget<MButton>(toggle).semanticLabel, contains('off'));

    await tester.tap(find.text('Auto render'));
    await tester.pump();
    expect(tester.widget<MButton>(toggle).semanticLabel, contains('on'));

    await tester.enterText(
      find.bySemanticsLabel('LaTeX source editor'),
      'First automatic draft',
    );
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Preview out of date'), findsOneWidget);
    expect(find.text('Original document'), findsOneWidget);

    await tester.enterText(
      find.bySemanticsLabel('LaTeX source editor'),
      'Rendered automatically',
    );
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Preview out of date'), findsOneWidget);
    expect(find.text('Original document'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 50));
    await settleRender(tester);

    expect(find.text('Preview out of date'), findsNothing);
    expect(find.text('Rendered automatically'), findsNWidgets(2));
    expect(formulaChecks, 1);

    await tester.tap(find.text('Auto render'));
    await tester.pump();
    expect(tester.widget<MButton>(toggle).semanticLabel, contains('off'));

    await tester.enterText(
      find.bySemanticsLabel('LaTeX source editor'),
      'Never rendered draft',
    );
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Preview out of date'), findsOneWidget);
  });

  testWidgets('an engine failure shows one plain screen with Try again', (
    tester,
  ) async {
    var attempts = 0;
    Future<void> initialize() async {
      attempts += 1;
      if (attempts == 1) throw StateError('renderer did not start');
    }

    await pumpEditor(tester, engineInitializer: initialize);

    expect(attempts, 1);
    expect(find.text('ManyMath could not start'), findsOneWidget);
    expect(
      find.text('Your documents are still saved on this device.'),
      findsOneWidget,
    );
    // The reader gets a plain sentence, not the engine's exception text,
    // and the editor is not drawn behind it.
    expect(find.textContaining('renderer did not start'), findsNothing);
    expect(find.bySemanticsLabel('LaTeX source editor'), findsNothing);

    // Off the web, there is no page to reload: the button starts the engine
    // again and needs no advice about connections or browsers.
    expect(find.textContaining('reload the page'), findsNothing);
    await tester.tap(find.text('Try again'));
    await tester.pump();
    await settleRender(tester);

    expect(attempts, 2);
    expect(find.text('ManyMath could not start'), findsNothing);
    expect(find.bySemanticsLabel('LaTeX source editor'), findsOneWidget);
  });

  testWidgets('the failure screen does not promise saved documents when '
      'nothing is stored', (tester) async {
    await pumpEditor(
      tester,
      persistentStorage: false,
      engineInitializer: () async => throw StateError('no engine'),
    );

    expect(find.text('ManyMath could not start'), findsOneWidget);
    expect(
      find.text('Your documents are still saved on this device.'),
      findsNothing,
    );
  });

  testWidgets('an engine that never answers gives up after its timeout', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final never = Completer<void>();
    await tester.pumpWidget(
      ManyMathApp(
        store: DocumentStore.inMemory(
          documents: <ManyMathDocument>[
            ManyMathDocument(
              id: 'a',
              name: 'Waiting',
              source: 'A',
              updatedAt: DateTime.utc(2026),
            ),
          ],
        ),
        engineInitializer: () => never.future,
        formulaChecker: (_) => const <FormulaIssue>[],
        initialThemeMode: AppThemeMode.light,
        persistentStorage: true,
        openTex: () async => null,
        saveTex: (_, _, _) async => null,
      ),
    );
    await tester.pump(const Duration(seconds: 29));
    expect(find.text('ManyMath could not start'), findsNothing);
    expect(find.text('Loading the preview'), findsOneWidget);

    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(find.text('ManyMath could not start'), findsOneWidget);
  });

  testWidgets('Control Enter renders while the source editor is focused', (
    tester,
  ) async {
    await pumpEditor(tester, initialSource: 'Original document');

    await tester.enterText(
      find.bySemanticsLabel('LaTeX source editor'),
      'Keyboard render',
    );
    await tester.pump();
    expect(find.text('Preview out of date'), findsOneWidget);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settleRender(tester);

    expect(find.text('Preview out of date'), findsNothing);
    expect(find.text('Keyboard render'), findsNWidgets(2));
  });

  testWidgets('a menu button\'s hover name never sits over its open menu', (
    tester,
  ) async {
    await pumpEditor(tester);

    final button = find.descendant(
      of: find.byType(MAppHeader),
      matching: find.byType(FileActionsButton),
    );
    bool tooltipShown() => find.text('More actions').evaluate().isNotEmpty;
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);

    // Resting on the button names it.
    await mouse.moveTo(tester.getCenter(button));
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(tooltipShown(), isTrue);

    // Opening the menu clears the name, and it does not come back while
    // the pointer stays where it clicked.
    await mouse.down(tester.getCenter(button));
    await mouse.up();
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Export .tex'), findsOneWidget);
    expect(tooltipShown(), isFalse);

    // One Escape still closes the menu, and the name stays away while the
    // pointer rests where it was.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Export .tex'), findsNothing);
    expect(tooltipShown(), isFalse);

    // Leaving and coming back names the button again.
    await mouse.moveTo(Offset.zero);
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(tooltipShown(), isFalse);
    await mouse.moveTo(tester.getCenter(button));
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(tooltipShown(), isTrue);

    // A quick click, before the name has appeared, opens a clean menu too.
    await mouse.moveTo(Offset.zero);
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    await mouse.moveTo(tester.getCenter(button));
    await tester.pump();
    await mouse.down(tester.getCenter(button));
    await mouse.up();
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Export .tex'), findsOneWidget);
    expect(tooltipShown(), isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Export .tex'), findsNothing);
    // Tooltips follow the pointer only on a mouse platform.
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets(
    'Escape closes a clicked menu after the browser focuses the page',
    (tester) async {
      await pumpEditor(tester);

      final button = find.descendant(
        of: find.byType(MAppHeader),
        matching: find.byType(FileActionsButton),
      );
      await tester.tap(button);
      await tester.pump();
      await tester.pump();
      expect(find.text('Export .tex'), findsOneWidget);

      // On the web, the menu taking focus makes Flutter ask the browser to
      // focus the page, and the browser's answer arrives as a fresh focus
      // event for the view.
      tester.binding.handleViewFocusChanged(
        ViewFocusEvent(
          viewId: tester.view.viewId,
          state: ViewFocusState.focused,
          direction: ViewFocusDirection.forward,
        ),
      );
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Export .tex'), findsNothing);
    },
  );

  testWidgets('an export over an existing file asks before replacing it', (
    tester,
  ) async {
    final answers = <bool>[];
    await pumpEditor(
      tester,
      saveTex: (name, source, confirmReplace) async {
        answers.add(await confirmReplace('/home/someone/notes.tex'));
        return null;
      },
    );

    Future<void> export() async {
      await tester.tap(
        find.descendant(
          of: find.byType(MAppHeader),
          matching: find.byType(FileActionsButton),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('Export .tex'));
      await tester.pumpAndSettle();
    }

    await export();
    expect(find.text('Replace "notes.tex"?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await export();
    await tester.tap(find.text('Replace'));
    await tester.pumpAndSettle();
    expect(answers, <bool>[false, true]);
  });

  testWidgets('a failed import or export says so without the error text', (
    tester,
  ) async {
    await pumpEditor(
      tester,
      openTex: () async => throw const FileSystemLikeError(
        'PathAccessException: /home/someone/private/notes.tex (errno 13)',
      ),
      saveTex: (_, _, _) async => throw StateError('NotAllowedError: denied'),
    );

    Future<void> choose(String item) async {
      await tester.tap(
        find.descendant(
          of: find.byType(MAppHeader),
          matching: find.byType(FileActionsButton),
        ),
      );
      await tester.pump();
      await tester.tap(find.text(item));
      await settleRender(tester);
    }

    await choose('Import .tex');
    expect(
      find.text(
        'Could not import that file. Choose a .tex file saved as plain text.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('errno'), findsNothing);
    expect(find.textContaining('/home/someone'), findsNothing);

    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    await choose('Export .tex');
    expect(
      find.text(
        'Could not export the document. Try again, or use Copy source.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('NotAllowedError'), findsNothing);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
  });

  testWidgets('import opens the file as a new document', (tester) async {
    final store = await pumpEditor(
      tester,
      openTex: () async =>
          (name: 'Homework', contents: r'\section{One} Text $x$.'),
    );
    await tester.tap(
      find.descendant(
        of: find.byType(MAppHeader),
        matching: find.byType(FileActionsButton),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Import .tex'));
    await settleRender(tester);

    expect(store.documents.map((d) => d.name), contains('Homework'));
    expect(find.text('Imported Homework'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
  });

  testWidgets('theme action is labeled by the result it produces', (
    tester,
  ) async {
    await pumpEditor(tester);

    // The glyph, like the label, shows the theme the button switches to.
    MIcon themeIcon() => tester.widget<MIcon>(
      find.descendant(
        of: find.byWidgetPredicate(
          (widget) =>
              widget is MButton &&
              (widget.semanticLabel ?? '').endsWith(' theme'),
        ),
        matching: find.byType(MIcon),
      ),
    );

    expect(find.bySemanticsLabel('Use dark theme'), findsOneWidget);
    expect(themeIcon().icon, MIconData.moon);
    await tester.tap(find.bySemanticsLabel('Use dark theme'));
    await tester.pump();

    expect(find.bySemanticsLabel('Use terminal theme'), findsOneWidget);
    expect(themeIcon().color, manyMathTerminalGreen);
    await tester.tap(find.bySemanticsLabel('Use terminal theme'));
    await tester.pump();

    expect(find.bySemanticsLabel('Use night theme'), findsOneWidget);
    expect(themeIcon().color, manyMathNightRed);
    await tester.tap(find.bySemanticsLabel('Use night theme'));
    await tester.pump();

    expect(find.bySemanticsLabel('Use light theme'), findsOneWidget);
    expect(themeIcon().icon, MIconData.sun);
  });

  testWidgets('an edit reaches the document store without a debounce window', (
    tester,
  ) async {
    final store = DocumentStore.inMemory(
      documents: <ManyMathDocument>[
        ManyMathDocument(
          id: 'persisted',
          name: 'Persisted',
          source: 'Before',
          updatedAt: DateTime.utc(2026),
        ),
      ],
    );
    await pumpEditor(tester, store: store);

    await tester.enterText(
      find.bySemanticsLabel('LaTeX source editor'),
      'Most recent edit',
    );
    await tester.pump();

    expect(store.byId('persisted')?.source, 'Most recent edit');
    // Saving is the normal state and has no badge, even mid-save.
    expect(find.text('Saving'), findsNothing);
    await store.flush();
    await tester.pump();
    expect(find.text('Saving'), findsNothing);
    expect(find.text('Save failed'), findsNothing);
  });

  testWidgets('undo returns to the text as loaded after a quick first edit', (
    tester,
  ) async {
    await pumpEditor(tester, initialSource: 'Loaded text');
    await tester.pump(const Duration(seconds: 1));
    final editor = find.byType(EditableText);
    final controller = tester.widget<EditableText>(editor).controller;
    await tester.tap(editor);
    await tester.pump();
    // Typed straight after the click, inside the history's half second.
    await tester.enterText(editor, 'Loaded text, edited');
    await tester.pump(const Duration(seconds: 1));

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(controller.text, 'Loaded text');
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('undo after switching documents stays within the new one', (
    tester,
  ) async {
    final store = DocumentStore.inMemory(
      documents: <ManyMathDocument>[
        ManyMathDocument(
          id: 'a',
          name: 'Alpha doc',
          source: 'ALPHA SOURCE',
          updatedAt: DateTime.utc(2026),
        ),
        ManyMathDocument(
          id: 'b',
          name: 'Beta doc',
          source: 'BETA SOURCE',
          updatedAt: DateTime.utc(2026),
        ),
      ],
    );
    await pumpEditor(tester, store: store);
    final editor = find.bySemanticsLabel('LaTeX source editor');
    String text() =>
        tester.widget<EditableText>(find.byType(EditableText)).controller.text;
    expect(text(), 'ALPHA SOURCE');

    await tester.enterText(editor, 'ALPHA EDITED');
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Beta doc').last);
    await tester.pumpAndSettle();
    expect(text(), 'BETA SOURCE');

    // The editor keeps an undo history per EditableText; it must not reach
    // back into the previous document's buffer.
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(editor);
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();

    expect(text(), 'BETA SOURCE');
    expect(store.byId('b')?.source, 'BETA SOURCE');
    expect(store.byId('a')?.source, 'ALPHA EDITED');
  });

  testWidgets('formatting shortcuts only edit a focused source editor', (
    tester,
  ) async {
    final store = await pumpEditor(
      tester,
      size: const Size(700, 900),
      initialSource: 'hello world',
    );
    Future<void> controlB() async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
    }

    final surfaces = find.byWidgetPredicate(
      (widget) => widget is MSegmentedControl<EditorSurface>,
    );
    // The compact layout is showing the preview; the source is hidden.
    await tester.tap(
      find.descendant(of: surfaces, matching: find.text('Preview')),
    );
    await tester.pump();
    await controlB();
    expect(store.documents.single.source, 'hello world');

    await tester.tap(
      find.descendant(of: surfaces, matching: find.text('Source')),
    );
    await tester.pump();
    await tester.tap(find.byType(EditableText));
    await tester.pump();
    final editable = tester.widget<EditableText>(find.byType(EditableText));
    editable.controller.selection = const TextSelection(
      baseOffset: 0,
      extentOffset: 5,
    );
    await tester.pump();
    await controlB();
    expect(store.documents.single.source, r'\textbf{hello} world');
  });

  testWidgets('formatting snippets wrap the current editor selection', (
    tester,
  ) async {
    final store = await pumpEditor(tester, initialSource: 'hello world');
    final editable = tester.widget<EditableText>(find.byType(EditableText));
    editable.controller.selection = const TextSelection(
      baseOffset: 0,
      extentOffset: 5,
    );

    await tester.tap(find.bySemanticsLabel('Bold'));
    await tester.pump();

    expect(editable.controller.text, r'\textbf{hello} world');
    expect(store.documents.single.source, r'\textbf{hello} world');
  });

  testWidgets('an outline without headings says how to add one', (
    tester,
  ) async {
    await pumpEditor(tester, initialSource: 'Just a paragraph.');
    await tester.tap(find.bySemanticsLabel('Outline').first);
    await tester.pump();

    expect(
      find.text(
        r'No section headings yet. Add \section{...} to the source to list '
        'it here.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('the outline shows a heading in the source and the preview', (
    tester,
  ) async {
    final filler = List.filled(120, 'Filler line.').join('\n\n');
    final source =
        '\\section{First part}\n$filler\n\\section{Second part}\n$filler';
    await pumpEditor(tester, initialSource: source);
    // The render parses in an isolate; wait for it rather than a fixed time.
    final preview = find.bySemanticsLabel('Rendered document preview');
    for (var i = 0; i < 100; i++) {
      await settleRender(tester);
      if (find
          .descendant(of: preview, matching: find.text('First part'))
          .evaluate()
          .isNotEmpty) {
        break;
      }
    }

    await tester.tap(find.bySemanticsLabel('Outline').first);
    await tester.pump();
    expect(find.text('First part'), findsWidgets);
    await tester.tap(
      find.descendant(
        of: find.byType(MListTile),
        matching: find.text('Second part'),
      ),
    );
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }

    final editor = tester.widget<EditableText>(find.byType(EditableText));
    expect(
      editor.controller.selection,
      TextSelection.collapsed(offset: source.indexOf(r'\section{Second')),
    );
    expect(editor.focusNode.hasFocus, isTrue);
    expect(editor.scrollController!.offset, greaterThan(500));

    final heading = find.descendant(
      of: preview,
      matching: find.text('Second part'),
    );
    expect(heading, findsOneWidget);
    final previewTop = tester.getRect(preview).top;
    expect(tester.getRect(heading).top - previewTop, inInclusiveRange(0, 120));
  });

  testWidgets('the file menu lists the keyboard shortcuts for the platform', (
    tester,
  ) async {
    await pumpEditor(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(MAppHeader),
        matching: find.byType(FileActionsButton),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Keyboard shortcuts'));
    await tester.pumpAndSettle();

    expect(find.text('Ctrl+F'), findsOneWidget);
    expect(find.text('Ctrl+H'), findsOneWidget);
    expect(find.text('Ctrl+Enter'), findsOneWidget);
    expect(find.text('Cmd+F'), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Keyboard shortcuts'), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('the Mac shortcuts list uses Cmd', (tester) async {
    await pumpEditor(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(MAppHeader),
        matching: find.byType(FileActionsButton),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Keyboard shortcuts'));
    await tester.pumpAndSettle();
    expect(find.text('Cmd+F'), findsOneWidget);
    expect(find.text('Option+Cmd+F'), findsOneWidget);
    expect(find.text('Ctrl+H'), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('deleting a document is quiet in the menu and named in the '
      'confirmation', (tester) async {
    final store = DocumentStore.inMemory(
      documents: <ManyMathDocument>[
        ManyMathDocument(
          id: 'a',
          name: 'Week 1',
          source: 'A',
          updatedAt: DateTime.utc(2026),
        ),
        ManyMathDocument(
          id: 'b',
          name: 'Week 2',
          source: 'B',
          updatedAt: DateTime.utc(2026),
        ),
      ],
    );
    await pumpEditor(tester, store: store);
    await tester.tap(find.bySemanticsLabel('Actions for Week 2').last);
    await tester.pump();

    final delete = find.widgetWithText(MButton, 'Delete');
    expect(
      tester.widget<MButton>(delete).variant,
      MButtonVariant.destructiveGhost,
    );
    await tester.tap(delete);
    await tester.pumpAndSettle();

    expect(find.text('Delete "Week 2"?'), findsOneWidget);
    expect(
      find.text(
        'The document is removed from this device. This cannot be undone.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(MButton, 'Delete').last);
    await tester.pumpAndSettle();
    expect(store.byId('b'), isNull);
    expect(store.byId('a'), isNotNull);
  });

  group('find and replace', () {
    const source = r'Let $x$ be real. Then X and x agree.';

    Future<DocumentStore> openFind(
      WidgetTester tester, {
      bool replace = false,
    }) async {
      final store = await pumpEditor(tester, initialSource: source);
      await tester.tap(find.byType(EditableText).first);
      await tester.pump();
      if (replace) {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyH);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      } else {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      }
      await tester.pump();
      await tester.pump();
      return store;
    }

    TextEditingController sourceController(WidgetTester tester) => tester
        .widget<EditableText>(
          find.byWidgetPredicate(
            (w) =>
                w is EditableText &&
                w.focusNode.debugLabel == 'LaTeX source editor',
          ),
        )
        .controller;

    Finder field(String label) => find.descendant(
      of: find.byType(FindBar),
      matching: find.byWidgetPredicate(
        (w) => w is MTextField && w.semanticLabel == label,
      ),
    );

    Future<void> typeIn(WidgetTester tester, String label, String text) async {
      await tester.enterText(
        find.descendant(of: field(label), matching: find.byType(EditableText)),
        text,
      );
      await tester.pump();
    }

    Future<void> press(
      WidgetTester tester,
      LogicalKeyboardKey key, {
      bool shift = false,
    }) async {
      if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(key);
      if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
    }

    testWidgets('Ctrl+F finds, steps through and closes', (tester) async {
      await openFind(tester);
      expect(field('Find'), findsOneWidget);
      expect(field('Replace with'), findsNothing);

      await typeIn(tester, 'Find', 'x');
      expect(find.text('1 of 3'), findsOneWidget);
      expect(
        sourceController(tester).selection,
        const TextSelection(baseOffset: 5, extentOffset: 6),
      );

      await press(tester, LogicalKeyboardKey.enter);
      expect(find.text('2 of 3'), findsOneWidget);
      expect(sourceController(tester).selection.start, 22);

      await press(tester, LogicalKeyboardKey.enter, shift: true);
      await press(tester, LogicalKeyboardKey.enter, shift: true);
      expect(find.text('3 of 3'), findsOneWidget);
      expect(sourceController(tester).selection.start, 28);

      await tester.tap(find.bySemanticsLabel(RegExp('^Match case: off')));
      await tester.pump();
      expect(find.text('2 of 2'), findsOneWidget);

      await press(tester, LogicalKeyboardKey.escape);
      expect(find.byType(FindBar), findsNothing);
      final editor = tester.widget<EditableText>(find.byType(EditableText));
      expect(editor.focusNode.hasFocus, isTrue);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('Ctrl+F starts from the selected text', (tester) async {
      await pumpEditor(tester, initialSource: source);
      await tester.tap(find.byType(EditableText).first);
      await tester.pump();
      sourceController(tester).selection = const TextSelection(
        baseOffset: 11,
        extentOffset: 15,
      );
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      await tester.pump();
      expect(find.text('1 of 1'), findsOneWidget);
      expect(
        tester
            .widget<EditableText>(
              find.descendant(
                of: field('Find'),
                matching: find.byType(EditableText),
              ),
            )
            .controller
            .text,
        'real',
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('replace changes one match, replace all the rest, and undo '
        'brings them back', (tester) async {
      final store = await openFind(tester, replace: true);
      expect(field('Replace with'), findsOneWidget);
      await typeIn(tester, 'Find', 'x');
      await typeIn(tester, 'Replace with', 'y');
      // Undo history groups changes less than half a second apart.
      await tester.pump(const Duration(seconds: 1));

      await tester.tap(find.text('Replace'));
      await tester.pump();
      expect(
        sourceController(tester).text,
        r'Let $y$ be real. Then X and x agree.',
      );
      expect(find.text('1 of 2'), findsOneWidget);
      // The replacement goes through the editor's own change handling.
      expect(store.documents.single.source, sourceController(tester).text);
      expect(find.text('Preview out of date'), findsOneWidget);

      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text('Replace all'));
      await tester.pump();
      expect(
        sourceController(tester).text,
        r'Let $y$ be real. Then y and y agree.',
      );
      expect(find.text('Replaced 2'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));

      await press(tester, LogicalKeyboardKey.escape);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(
        sourceController(tester).text,
        r'Let $y$ be real. Then X and x agree.',
      );
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(sourceController(tester).text, source);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('Ctrl+H from an open find bar goes to the replacement', (
      tester,
    ) async {
      await openFind(tester);
      await typeIn(tester, 'Find', 'x');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyH);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      await tester.pump();
      FocusNode focusOf(String label) => tester
          .widget<EditableText>(
            find.descendant(
              of: field(label),
              matching: find.byType(EditableText),
            ),
          )
          .focusNode;
      expect(focusOf('Replace with').hasFocus, isTrue);
      expect(find.text('1 of 3'), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('a match below the fold scrolls into view', (tester) async {
      await pumpEditor(
        tester,
        initialSource: '${List.filled(200, 'line').join('\n')}\nneedle',
      );
      await tester.tap(find.byType(EditableText).first);
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      await tester.pump();
      await typeIn(tester, 'Find', 'needle');
      await tester.pump();
      final scrollable = tester.state<ScrollableState>(
        find.descendant(
          of: find.byWidgetPredicate(
            (w) =>
                w is EditableText &&
                w.focusNode.debugLabel == 'LaTeX source editor',
          ),
          matching: find.byType(Scrollable),
        ),
      );
      expect(scrollable.position.pixels, greaterThan(1000));
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('the Mac opens replace with Option-Command-F', (tester) async {
      await pumpEditor(tester, initialSource: source);
      await tester.tap(find.byType(EditableText).first);
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();
      await tester.pump();
      expect(field('Replace with'), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('the find bar fits a phone', (tester) async {
      await pumpEditor(
        tester,
        initialSource: source,
        size: const Size(390, 844),
      );
      await tester.tap(find.bySemanticsLabel('Find and replace'));
      await tester.pump();
      await tester.tap(find.bySemanticsLabel('Show replace'));
      await tester.pump();
      expect(field('Replace with'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets(
    'a phone header keeps the name and a short badge whole',
    (tester) async {
      bool cut(Finder text) => tester
          .renderObject<RenderParagraph>(
            find.descendant(of: text, matching: find.byType(RichText)).first,
          )
          .didExceedMaxLines;

      // Lay the header out in the face it uses on the web, Roboto; the test
      // font's square glyphs are far wider. Flutter tests map every unknown
      // family to the test font before any fallback, so Roboto is loaded under
      // the workbench type's first family.
      final roboto = FontLoader('Avenir Next')
        ..addFont(
          Future<ByteData>.value(
            ByteData.sublistView(
              appFile('fonts/roboto/Roboto-Regular.ttf').readAsBytesSync(),
            ),
          ),
        );
      await tester.runAsync(roboto.load);

      for (final width in <double>[390, 320]) {
        for (final status in <String>['1 problem', 'Preview out of date']) {
          await tester.pumpWidget(const SizedBox());
          await pumpEditor(
            tester,
            size: Size(width, 844),
            initialSource: r'Before $broken$ after',
            formulaChecker: (_) => const <FormulaIssue>[
              FormulaIssue(
                latex: 'broken',
                message: 'Unknown command',
                displayMode: false,
                errorStart: 8,
                errorEnd: 14,
              ),
            ],
          );
          if (status == 'Preview out of date') {
            await tester.enterText(find.byType(EditableText), 'Edited');
            await tester.pump();
          }
          final reason = '$status at $width px';

          // Only the badge on screen is in the semantics tree; it reads whole
          // (the short form when the full one does not fit), and so does the
          // product name, which stays the heading.
          final badge = find.bySemanticsLabel('Preview status: $status');
          expect(badge, findsOneWidget, reason: reason);
          expect(cut(badge), isFalse, reason: reason);
          final title = find.bySemanticsLabel('ManyMath');
          expect(cut(title), isFalse, reason: reason);
          expect(tester.getSemantics(title).headingLevel, 1);

          final menu = find.byType(FileActionsButton);
          expect(tester.getRect(menu).right, lessThanOrEqualTo(width));
          if (width >= 390) {
            // One row: the mark, the badge and the actions share a centre line.
            final mark = find.byType(ManyMathMark);
            final row = tester.getCenter(menu).dy;
            expect(
              tester.getCenter(badge).dy,
              moreOrLessEquals(row, epsilon: 1),
              reason: reason,
            );
            expect(
              tester.getCenter(mark).dy,
              moreOrLessEquals(row, epsilon: 1),
            );
          }
          expect(tester.takeException(), isNull, reason: reason);
        }
      }
    },
    variant: const TargetPlatformVariant(<TargetPlatform>{
      TargetPlatform.linux,
      TargetPlatform.android,
    }),
  );

  testWidgets(
    'a phone header gives the document name the room of the view toggles',
    (tester) async {
      // The web face, Roboto, as in the test above.
      final roboto = FontLoader('Avenir Next')
        ..addFont(
          Future<ByteData>.value(
            ByteData.sublistView(
              appFile('fonts/roboto/Roboto-Regular.ttf').readAsBytesSync(),
            ),
          ),
        );
      await tester.runAsync(roboto.load);
      await pumpEditor(
        tester,
        size: const Size(390, 844),
        store: DocumentStore.inMemory(
          documents: <ManyMathDocument>[
            ManyMathDocument(
              id: 'lecture',
              name: 'Lecture 4: Continuity',
              source: 'Text',
              updatedAt: DateTime.utc(2026),
            ),
          ],
        ),
      );

      final name = find.text('Lecture 4: Continuity');
      expect(
        tester
            .renderObject<RenderParagraph>(
              find.descendant(of: name, matching: find.byType(RichText)).first,
            )
            .didExceedMaxLines,
        isFalse,
      );
      expect(find.bySemanticsLabel('Use dark theme'), findsNothing);
      expect(find.bySemanticsLabel(RegExp('^Auto render: off')), findsNothing);

      // The toggles are in the actions menu instead.
      await tester.tap(find.bySemanticsLabel('More actions'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel(RegExp('^Auto render: off')));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('More actions'));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel(RegExp('^Auto render: on')), findsOneWidget);
      await tester.tap(find.text('Use dark theme'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<DocumentView>(
              find.byType(DocumentView, skipOffstage: false),
            )
            .previewTheme,
        PreviewTheme.dark,
      );
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant(<TargetPlatform>{
      TargetPlatform.android,
    }),
  );

  testWidgets('a formula problem selects its exact source range', (
    tester,
  ) async {
    await pumpEditor(
      tester,
      initialSource: r'Before $broken$ after',
      formulaChecker: (_) => const <FormulaIssue>[
        FormulaIssue(
          latex: 'broken',
          message: 'Unknown command',
          displayMode: false,
          errorStart: 8,
          errorEnd: 14,
        ),
      ],
    );

    expect(find.bySemanticsLabel('Preview status: 1 problem'), findsOneWidget);
    await tester.tap(
      find.bySemanticsLabel(
        'Jump to problem: Unknown command. Formula: broken',
      ),
    );
    await tester.pump();

    final editable = tester.widget<EditableText>(find.byType(EditableText));
    expect(
      editable.controller.selection,
      const TextSelection(baseOffset: 8, extentOffset: 14),
    );
    expect(editable.focusNode.hasFocus, isTrue);
  });

  testWidgets('editing clears formula problems with now-stale offsets', (
    tester,
  ) async {
    await pumpEditor(
      tester,
      initialSource: r'Before $broken$ after',
      formulaChecker: (_) => const <FormulaIssue>[
        FormulaIssue(
          latex: 'broken',
          message: 'Unknown command',
          displayMode: false,
          errorStart: 8,
          errorEnd: 14,
        ),
      ],
    );
    expect(
      find.bySemanticsLabel(
        'Jump to problem: Unknown command. Formula: broken',
      ),
      findsOneWidget,
    );

    await tester.enterText(
      find.bySemanticsLabel('LaTeX source editor'),
      'Entirely different source',
    );
    await tester.pump();

    expect(find.text('Preview out of date'), findsOneWidget);
    expect(
      find.bySemanticsLabel(
        'Jump to problem: Unknown command. Formula: broken',
      ),
      findsNothing,
    );
  });

  testWidgets('a collapsed problems panel stays collapsed across renders', (
    tester,
  ) async {
    var broken = true;
    await pumpEditor(
      tester,
      initialSource: r'Before $broken$ after',
      formulaChecker: (_) => broken
          ? const <FormulaIssue>[
              FormulaIssue(
                latex: 'broken',
                message: 'Unknown command',
                displayMode: false,
                errorStart: 8,
                errorEnd: 14,
              ),
            ]
          : const <FormulaIssue>[],
    );
    final jump = find.bySemanticsLabel(
      'Jump to problem: Unknown command. Formula: broken',
    );
    expect(jump, findsOneWidget, reason: 'new problems open the panel');

    Future<void> editAndRender(String source) async {
      await tester.enterText(
        find.bySemanticsLabel('LaTeX source editor'),
        source,
      );
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settleRender(tester);
    }

    await tester.tap(find.bySemanticsLabel('Problems panel, 1 problems'));
    await tester.pump();
    expect(jump, findsNothing);
    await editAndRender(r'Before $broken$ still');
    expect(jump, findsNothing, reason: 'the reader collapsed it');

    broken = false;
    await editAndRender('Fixed');
    // No problems left: the panel goes away rather than saying so.
    expect(find.bySemanticsLabel(RegExp('^Problems panel')), findsNothing);
    expect(find.text('No problems'), findsNothing);
    broken = true;
    await editAndRender(r'Broken $broken$ again');
    expect(jump, findsOneWidget, reason: 'problems are new again');
  });

  PreviewTheme previewTheme(WidgetTester tester) =>
      tester.widget<DocumentView>(find.byType(DocumentView)).previewTheme;

  Future<void> tapAppThemeToggle(WidgetTester tester, String label) async {
    await tester.tap(find.bySemanticsLabel(label));
    await tester.pump();
  }

  testWidgets('app theme toggle restyles the app and preview together', (
    tester,
  ) async {
    await pumpEditor(tester);
    expect(previewTheme(tester), PreviewTheme.light);

    await tapAppThemeToggle(tester, 'Use dark theme');
    expect(previewTheme(tester), PreviewTheme.dark);
    await tapAppThemeToggle(tester, 'Use terminal theme');
    expect(previewTheme(tester), PreviewTheme.terminal);
    await tapAppThemeToggle(tester, 'Use night theme');
    expect(previewTheme(tester), PreviewTheme.night);
    await tapAppThemeToggle(tester, 'Use light theme');
    expect(previewTheme(tester), PreviewTheme.light);

    // The preview pane has no toggle of its own left behind.
    expect(find.bySemanticsLabel(RegExp('Preview theme:')), findsNothing);
  });

  testWidgets('the first press changes the theme while following the system', (
    tester,
  ) async {
    await pumpEditor(tester, themeMode: AppThemeMode.system);
    expect(previewTheme(tester), PreviewTheme.light);

    await tapAppThemeToggle(tester, 'Use dark theme');
    expect(previewTheme(tester), PreviewTheme.dark);
  });

  testWidgets('app theme toggle cycles light, dark, terminal, and night', (
    tester,
  ) async {
    await pumpEditor(tester);
    MWidgetsApp app() => tester.widget<MWidgetsApp>(find.byType(MWidgetsApp));

    Future<void> tap(String label) async {
      await tester.tap(find.bySemanticsLabel(label));
      await tester.pump();
    }

    expect(app().themeMode, MThemeMode.light);

    await tap('Use dark theme');
    expect(app().themeMode, MThemeMode.dark);

    await tap('Use terminal theme');
    expect(app().themeMode, MThemeMode.light);
    expect(app().theme?.colors.foreground, manyMathTerminalGreen);

    await tap('Use night theme');
    expect(app().themeMode, MThemeMode.light);
    expect(app().theme?.colors.foreground, manyMathNightRed);

    await tap('Use light theme');
    expect(app().themeMode, MThemeMode.light);
    expect(app().theme?.colors.foreground, isNot(manyMathNightRed));
    expect(app().theme?.colors.foreground, isNot(manyMathTerminalGreen));
  });

  testWidgets('source and preview fonts change independently', (tester) async {
    await pumpEditor(tester);

    DocumentView documentView() =>
        tester.widget<DocumentView>(find.byType(DocumentView));
    EditableText editor() =>
        tester.widget<EditableText>(find.byType(EditableText));

    expect(documentView().fontFamily, 'Latin Modern Roman');
    expect(editor().style.fontFamily, 'JetBrains Mono');

    await tester.tap(find.bySemanticsLabel(RegExp('Preview font:')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Georgia'));
    await tester.pumpAndSettle();

    expect(documentView().fontFamily, 'Georgia');
    expect(editor().style.fontFamily, 'JetBrains Mono');

    await tester.tap(find.byType(MSelect<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Menlo').last);
    await tester.pumpAndSettle();

    expect(editor().style.fontFamily, 'Menlo');
    expect(documentView().fontFamily, 'Georgia');
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('a generic host font is named in words', (tester) async {
    await pumpEditor(tester);

    await tester.tap(find.byType(MSelect<String>));
    await tester.pumpAndSettle();
    expect(find.text('System monospace'), findsOneWidget);
    expect(find.text('monospace'), findsNothing);
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();

    await tester.tap(find.bySemanticsLabel(RegExp('Preview font:')));
    await tester.pumpAndSettle();
    expect(find.text('System serif'), findsOneWidget);
    expect(find.text('serif'), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  test('font menus offer only faces the platform can draw', () {
    // The web build draws text only with the app's bundled fonts.
    expect(sourceFontFamiliesFor(TargetPlatform.macOS, web: true), <String>[
      'JetBrains Mono',
    ]);
    expect(previewFontFamiliesFor(TargetPlatform.windows, web: true), <String>[
      'Latin Modern Roman',
      'JetBrains Mono',
    ]);
    // Native builds add the faces each host ships.
    expect(
      sourceFontFamiliesFor(TargetPlatform.windows, web: false),
      allOf(contains('Consolas'), isNot(contains('Menlo'))),
    );
    expect(
      sourceFontFamiliesFor(TargetPlatform.macOS, web: false),
      allOf(contains('Menlo'), isNot(contains('Consolas'))),
    );
    expect(
      previewFontFamiliesFor(TargetPlatform.linux, web: false),
      isNot(contains('Georgia')),
    );
    for (final platform in TargetPlatform.values) {
      for (final web in <bool>[true, false]) {
        expect(sourceFontFamiliesFor(platform, web: web).first, monoFontFamily);
        expect(
          previewFontFamiliesFor(platform, web: web).first,
          'Latin Modern Roman',
        );
      }
    }
  });

  testWidgets('preview zoom tops out at 300 percent', (tester) async {
    await pumpEditor(tester);

    Future<void> zoomIn() async {
      await tester.tap(find.bySemanticsLabel('Zoom in'));
      await tester.pump();
    }

    for (var i = 0; i < 25; i++) {
      await zoomIn();
    }
    expect(find.text('300%'), findsOneWidget);

    // The button disables at the ceiling: another tap changes nothing.
    await zoomIn();
    expect(find.text('300%'), findsOneWidget);
  });

  testWidgets('preview zoom bottoms out at 70 percent without a dead tap', (
    tester,
  ) async {
    await pumpEditor(tester);

    for (var i = 0; i < 3; i++) {
      await tester.tap(find.bySemanticsLabel('Zoom out'));
      await tester.pump();
    }
    expect(find.text('70%'), findsOneWidget);
    // Three 0.1 steps accumulate float error; the limit must still disable
    // the button rather than leave a tap that only clamps.
    final button = tester.widget<MButton>(
      find.ancestor(
        of: find.bySemanticsLabel('Zoom out'),
        matching: find.byType(MButton),
      ),
    );
    expect(button.onPressed, isNull);
  });

  testWidgets('maximizing leaves a hidden Documents pane alone', (
    tester,
  ) async {
    // Below the Documents breakpoint the pane is not in the layout.
    await pumpEditor(tester, size: const Size(1000, 800));
    expect(find.text('Documents'), findsNothing);

    await tester.tap(find.bySemanticsLabel('Maximize source'));
    await tester.pump();
    expect(find.bySemanticsLabel('Restore split view'), findsOneWidget);

    // Widening brings the Documents pane in open, not as a minimized strip
    // the user never asked for; only the preview stays minimized.
    tester.view.physicalSize = const Size(1280, 800);
    await tester.pump();
    await tester.pump();
    expect(find.text('Documents'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('expand-Documents-pane')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey<String>('expand-Preview-pane')),
      findsOneWidget,
    );
  });

  testWidgets('page setup switches the preview between scroll and pages', (
    tester,
  ) async {
    await pumpEditor(tester);
    DocumentView documentView() =>
        tester.widget<DocumentView>(find.byType(DocumentView));

    // Continuous by default: no page size, and US Letter preselected. The
    // default layout is not captioned, and neither is the source pane.
    expect(documentView().pageSize, isNull);
    expect(find.text('Continuous scroll'), findsNothing);
    expect(find.text('Test document.tex'), findsNothing);
    expect(
      find.bySemanticsLabel('Page setup: Continuous layout, US Letter'),
      findsOneWidget,
    );

    await tester.tap(
      find.bySemanticsLabel(RegExp('Page setup: Continuous layout')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pages'));
    await tester.pump();
    await tester.pump();
    await tester.pump();

    expect(documentView().pageSize, PageSize.usLetter);
    expect(find.text('US Letter pages'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Page 1 of ')), findsOneWidget);

    await tester.tap(find.bySemanticsLabel(RegExp('Page setup: Pages')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continuous'));
    await tester.pumpAndSettle();

    expect(documentView().pageSize, isNull);
  });
}

class FileSystemLikeError implements Exception {
  const FileSystemLikeError(this.message);

  final String message;

  @override
  String toString() => message;
}
