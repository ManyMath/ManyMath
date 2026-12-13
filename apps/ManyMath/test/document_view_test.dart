import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:manymath/src/document_view.dart';
import 'package:manymath/src/latex_document.dart';
import 'package:manymath/src/page_setup.dart';
import 'package:manyui/manyui.dart';

void main() {
  Future<void> pumpView(
    WidgetTester tester,
    Size size,
    DocumentView view,
  ) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MWidgetsApp(
        home: SizedBox(width: size.width, height: size.height, child: view),
      ),
    );
    await tester.pump();
  }

  // The canvas inside the horizontal scroll view: wider than the pane only
  // when the page overflows it.
  double canvasWidth(WidgetTester tester) => tester
      .getSize(
        find
            .descendant(
              of: find.byType(SingleChildScrollView),
              matching: find.byType(SizedBox),
            )
            .first,
      )
      .width;

  const longParagraph = <DocBlock>[
    ParagraphBlock(<DocInline>[
      TextRun(
        'A paragraph long enough to wrap across several lines of the '
        'page, so that its box is as wide as the text column it sits in, '
        'whatever the width of the pane around the page.',
      ),
    ]),
  ];

  testWidgets('the continuous page reflows to fit a narrow pane', (
    tester,
  ) async {
    for (final width in <double>[390, 600, 800]) {
      await pumpView(
        tester,
        Size(width, 800),
        const DocumentView(blocks: longParagraph),
      );
      expect(canvasWidth(tester), width, reason: 'at $width');
      final text = tester.getRect(find.byType(RichText).first);
      expect(text.left, greaterThan(0), reason: 'at $width');
      expect(text.right, lessThan(width), reason: 'at $width');
    }
  });

  testWidgets('a wide pane keeps the reading measure, and zoom widens it', (
    tester,
  ) async {
    Future<double> textWidthAt(double zoom) async {
      await pumpView(
        tester,
        const Size(2400, 800),
        DocumentView(blocks: longParagraph, zoom: zoom),
      );
      return tester.getSize(find.byType(RichText).first).width;
    }

    // 760 px of page less 48 px margins on each side.
    expect(await textWidthAt(1), 760 - 96);
    // Zoom scales the page and its margins together.
    expect(await textWidthAt(1.5), closeTo((760 - 96) * 1.5, 0.01));
  });

  testWidgets('zoom on a narrow pane enlarges the type and keeps it inside', (
    tester,
  ) async {
    await pumpView(
      tester,
      const Size(390, 800),
      const DocumentView(blocks: longParagraph, zoom: 2),
    );
    expect(canvasWidth(tester), 390);
    expect(
      tester
          .widget<DefaultTextStyle>(
            find
                .ancestor(
                  of: find.byType(RichText).first,
                  matching: find.byType(DefaultTextStyle),
                )
                .first,
          )
          .style
          .fontSize,
      32,
    );
    expect(tester.getRect(find.byType(RichText).first).right, lessThan(390));
  });

  testWidgets('a page in pages mode is drawn scaled to fit a narrow pane', (
    tester,
  ) async {
    await pumpView(
      tester,
      const Size(390, 844),
      const DocumentView(blocks: longParagraph, pageSize: PageSize.usLetter),
    );
    await tester.pump();

    expect(canvasWidth(tester), 390);
    final page = tester.getRect(find.bySemanticsLabel('Page 1 of 1'));
    expect(page.left, greaterThanOrEqualTo(0));
    expect(page.right, lessThanOrEqualTo(390));
    // Scaled, not reflowed: the page keeps US Letter's proportions.
    expect(page.height / page.width, closeTo(1056 / 816, 0.01));
  });

  testWidgets('inline math sits on the text baseline', (tester) async {
    await pumpView(
      tester,
      const Size(800, 600),
      const DocumentView(
        blocks: <DocBlock>[
          ParagraphBlock(<DocInline>[
            TextRun('as '),
            InlineMath('x_n'),
            TextRun(' approaches a'),
          ]),
        ],
      ),
    );

    final spans = <WidgetSpan>[];
    tester.widget<RichText>(find.byType(RichText).first).text.visitChildren((
      span,
    ) {
      if (span is WidgetSpan) spans.add(span);
      return true;
    });
    expect(spans, hasLength(1));
    expect(spans.single.alignment, PlaceholderAlignment.baseline);
    expect(spans.single.baseline, TextBaseline.alphabetic);
  });

  testWidgets('a wide display formula shrinks to fit, then scrolls', (
    tester,
  ) async {
    Future<Size> shown(double natural) async {
      await tester.pumpWidget(
        Center(
          child: ShrinkToWidth(
            width: 300,
            minScale: 0.6,
            child: SizedBox(width: natural, height: 40),
          ),
        ),
      );
      return tester.getSize(find.byType(ShrinkToWidth));
    }

    expect(await shown(200), const Size(200, 40));
    expect(await shown(400), const Size(300, 30));
    // Below the smallest scale it keeps that scale and overflows.
    expect(await shown(1000), const Size(600, 24));
  });

  group('packBlocksIntoPages', () {
    test('packs greedily and breaks before a block that does not fit', () {
      expect(
        packBlocksIntoPages(<double>[100, 200, 300, 150], 400),
        <List<int>>[
          <int>[0, 1],
          <int>[2],
          <int>[3],
        ],
      );
    });

    test('an exact fit stays on one page', () {
      expect(packBlocksIntoPages(<double>[250, 250], 500), <List<int>>[
        <int>[0, 1],
      ]);
    });

    test('a block taller than a page gets a page to itself', () {
      expect(packBlocksIntoPages(<double>[100, 900, 100], 500), <List<int>>[
        <int>[0],
        <int>[1],
        <int>[2],
      ]);
    });

    test('empty input yields no pages', () {
      expect(packBlocksIntoPages(const <double>[], 500), isEmpty);
    });
  });

  testWidgets('pages mode splits a long document into page cards', (
    tester,
  ) async {
    // One line of body text is ~37pt with its paragraph spacing; sixty of
    // them overflow Letter's ~960pt content height several times over.
    final blocks = <DocBlock>[
      for (var i = 1; i <= 60; i++)
        ParagraphBlock(<DocInline>[TextRun('Line $i of the document body.')]),
    ];

    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MWidgetsApp(
        home: SizedBox(
          width: 1400,
          height: 1000,
          child: DocumentView(blocks: blocks, pageSize: PageSize.usLetter),
        ),
      ),
    );
    // First frame renders the offstage measure pass; the pages appear after
    // the post-frame measurement lands.
    await tester.pump();
    await tester.pump();

    expect(find.bySemanticsLabel('Page 1 of 3'), findsOneWidget);
    expect(find.bySemanticsLabel('Page 3 of 3'), findsOneWidget);
    expect(find.textContaining('Nothing to show yet'), findsNothing);
  });

  testWidgets('theorem notes and proof titles read as amsthm sets them', (
    tester,
  ) async {
    const blocks = <DocBlock>[
      TheoremBlock(
        noun: 'Theorem',
        number: '1',
        title: <DocInline>[TextRun('Main')],
        body: <DocBlock>[
          ParagraphBlock(<DocInline>[TextRun('Body.')]),
        ],
      ),
      TheoremBlock(
        noun: 'Proof',
        title: <DocInline>[TextRun('Proof of the main theorem')],
        body: <DocBlock>[
          ParagraphBlock(<DocInline>[TextRun('Argument.')]),
        ],
      ),
    ];
    await tester.pumpWidget(
      const MWidgetsApp(
        home: SizedBox(
          width: 800,
          height: 600,
          child: DocumentView(blocks: blocks),
        ),
      ),
    );
    await tester.pump();

    final texts = tester
        .widgetList<RichText>(find.byType(RichText))
        .map((text) => text.text.toPlainText())
        .toList();
    expect(texts, contains('Theorem 1 (Main). Body.'));
    expect(texts, contains('Proof of the main theorem. Argument. ∎'));
  });

  testWidgets('a TikZ diagram renders its nodes and edge labels', (
    tester,
  ) async {
    final blocks = parseLatexDocument(
      '\\begin{tikzpicture}\n'
      r'\node[draw] (a) at (0,0) {Alpha}; \node[draw] (b) at (5,0) {Beta};'
      r'\draw[->] (a) -- node[above] {gamma} (b);'
      '\n\\end{tikzpicture}\n',
    );
    await tester.pumpWidget(
      MWidgetsApp(
        home: SizedBox(
          width: 800,
          height: 600,
          child: DocumentView(blocks: blocks),
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('Alpha', findRichText: true), findsOneWidget);
    expect(find.text('Beta', findRichText: true), findsOneWidget);
    expect(find.text('gamma', findRichText: true), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Semantics &&
            widget.properties.label == 'TikZ diagram: 2 nodes, 1 edges',
      ),
      findsOneWidget,
    );
  });

  testWidgets('select all in pages mode copies the document once', (
    tester,
  ) async {
    const blocks = <DocBlock>[
      ParagraphBlock(<DocInline>[TextRun('First paragraph.')]),
      ParagraphBlock(<DocInline>[TextRun('Second paragraph.')]),
    ];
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

    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MWidgetsApp(
        home: SizedBox(
          width: 1400,
          height: 1000,
          child: DocumentView(blocks: blocks, pageSize: PageSize.usLetter),
        ),
      ),
    );
    // Pages appear after the post-frame measurement; the page text then
    // registers with the selection region over the following frames.
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();

    final region = tester.state<SelectableRegionState>(
      find.descendant(
        of: find.byType(DocumentView),
        matching: find.byType(SelectableRegion),
      ),
    );
    region.selectAll(SelectionChangedCause.keyboard);
    await tester.pump();
    // The copy shortcut and context menu both end in this call.
    // ignore: deprecated_member_use
    region.copySelection(SelectionChangedCause.keyboard);
    await tester.pump();

    // Neither the offstage measurement column nor the page number is text
    // of the document.
    expect(copied, 'First paragraph.Second paragraph.');
  });

  for (final paged in <bool>[false, true]) {
    testWidgets('revealBlock scrolls a far heading to the top '
        '(${paged ? 'pages' : 'continuous'})', (tester) async {
      final blocks = <DocBlock>[
        for (var i = 0; i < 400; i++)
          if (i == 330)
            const HeadingBlock(1, <DocInline>[TextRun('Far heading')])
          else
            ParagraphBlock(<DocInline>[TextRun('Paragraph $i of filler.')]),
      ];
      final key = GlobalKey<DocumentViewState>();
      await pumpView(
        tester,
        const Size(800, 600),
        DocumentView(
          key: key,
          blocks: blocks,
          pageSize: paged ? PageSize.usLetter : null,
        ),
      );
      await tester.pumpAndSettle();
      final before = find.text('Far heading');
      // The continuous list has not built it; the pages have, off screen.
      if (before.evaluate().isNotEmpty) {
        expect(tester.getRect(before).top, greaterThan(600));
      }

      final done = key.currentState!.revealBlock(330);
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      await done;
      final heading = find.text('Far heading');
      expect(heading, findsOneWidget);
      final top = tester.getRect(heading).top;
      expect(top, inInclusiveRange(0, 120));
    });
  }
}
