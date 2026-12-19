import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:manyui/manyui.dart';
import 'package:ratex/ratex.dart';

import 'branding.dart';
import 'document_browser.dart';
import 'document_store.dart';
import 'document_view.dart';
import 'editor_toolbar.dart';
import 'engine_failure.dart';
import 'error_panel.dart';
import 'find_replace.dart';
import 'file_actions_button.dart';
import 'formula_check.dart';
import 'latex_document.dart';
import 'page_setup.dart';
import 'preview_theme.dart';
import 'print.dart';
import 'print_document.dart';
import 'reload.dart';
import 'shortcuts_help.dart';
import 'templates.dart';
import 'tex_files.dart';
import 'theme.dart';

const double editorCompactBreakpoint = 780;
const double documentBrowserBreakpoint = 1100;

/// Preview zoom range: 70% fits wide tables and TikZ diagrams on narrow
/// windows; 300% is a readability ceiling, not a layout target.
const double minPreviewZoom = 0.7;
const double maxPreviewZoom = 3.0;

/// The source font choices that render on [platform]: the bundled brand
/// code face, which looks the same everywhere, then faces the host ships.
/// A web build draws text only with the fonts bundled in the app, so it
/// offers no host faces at all.
List<String> sourceFontFamiliesFor(
  TargetPlatform platform, {
  required bool web,
}) {
  if (web) return const <String>[monoFontFamily];
  return switch (platform) {
    TargetPlatform.macOS || TargetPlatform.iOS => const <String>[
      monoFontFamily,
      'Menlo',
      'Courier New',
    ],
    TargetPlatform.windows => const <String>[
      monoFontFamily,
      'Consolas',
      'Courier New',
    ],
    _ => const <String>[monoFontFamily, systemMonospaceFamily],
  };
}

/// The generic family the host resolves to its own monospace face. It is a
/// keyword rather than a face name, so the menu shows [fontLabel]. Only
/// fontconfig (Linux) and Android resolve it; elsewhere it would fall back.
const String systemMonospaceFamily = 'monospace';

/// The generic serif family, resolved the same way as
/// [systemMonospaceFamily].
const String systemSerifFamily = 'serif';

/// The menu label for a font family.
String fontLabel(String family) => switch (family) {
  systemMonospaceFamily => 'System monospace',
  systemSerifFamily => 'System serif',
  _ => family,
};

/// The preview font choices that render on [platform]. Latin Modern Roman
/// and JetBrains Mono are bundled, so they render the same everywhere;
/// host faces are offered only where the host ships them, and never on the
/// web, where the app cannot reach them.
List<String> previewFontFamiliesFor(
  TargetPlatform platform, {
  required bool web,
}) {
  if (web) return const <String>['Latin Modern Roman', monoFontFamily];
  return switch (platform) {
    TargetPlatform.macOS ||
    TargetPlatform.iOS ||
    TargetPlatform.windows => const <String>[
      'Latin Modern Roman',
      'Georgia',
      'Times New Roman',
      monoFontFamily,
    ],
    _ => const <String>[
      'Latin Modern Roman',
      systemSerifFamily,
      monoFontFamily,
    ],
  };
}

const Duration autoRenderDelay = Duration(milliseconds: 350);

typedef _ParsedDocument = ({
  List<DocBlock> blocks,
  String macroPreamble,
  int words,
});

_ParsedDocument _parseDocument(String source) {
  final blocks = parseLatexDocument(source);
  return (
    blocks: blocks,
    macroPreamble: extractMacroPreamble(source),
    words: countDocument(blocks).words,
  );
}

enum EditorSurface { source, preview }

class EditorPage extends StatefulWidget {
  const EditorPage({
    required this.store,
    required this.themeMode,
    required this.onCycleTheme,
    this.engineInitializer,
    this.formulaChecker,
    this.persistentStorage = true,
    this.engineTimeout = const Duration(seconds: 30),
    this.openTex = openTexFile,
    this.saveTex = saveTexFile,
    super.key,
  });

  final DocumentStore store;
  final AppThemeMode themeMode;
  final VoidCallback onCycleTheme;
  final Future<void> Function()? engineInitializer;
  final List<FormulaIssue> Function(List<DocBlock>)? formulaChecker;
  final bool persistentStorage;

  /// How long the engine may take to start before the editor gives up on it.
  final Duration engineTimeout;

  /// Picks and reads a `.tex` file; null when the reader cancels.
  final Future<ImportedTexDocument?> Function() openTex;

  /// Saves a document's source as a `.tex` file and returns where it went,
  /// or null when the reader cancels.
  final Future<String?> Function(String name, String source) saveTex;

  @override
  State<EditorPage> createState() => _EditorPageState();
}

class _EditorPageState extends State<EditorPage>
    implements TextSelectionGestureDetectorBuilderDelegate {
  late ManyMathDocument _document;
  late final HighlightingTextController _source;
  final FocusNode _sourceFocus = FocusNode(debugLabel: 'LaTeX source editor');

  /// Replaced on every document switch: EditableText keeps its undo history
  /// in its own state, and a global key would carry that element, and so the
  /// previous document's undo stack, across the switch.
  @override
  GlobalKey<EditableTextState> editableTextKey = GlobalKey<EditableTextState>();
  @override
  bool get forcePressEnabled => false;
  @override
  bool get selectionEnabled => true;
  late final TextSelectionGestureDetectorBuilder _selectionGestures =
      TextSelectionGestureDetectorBuilder(delegate: this);

  List<DocBlock> _blocks = const <DocBlock>[];
  String _macroPreamble = '';
  List<FormulaIssue> _issues = const <FormulaIssue>[];

  /// Words in the rendered document; null until the first render.
  int? _wordCount;
  EditorSurface _compactSurface = EditorSurface.source;
  bool _engineLoading = true;
  bool _engineReady = false;
  bool _autoRender = false;
  bool _changesPending = false;
  bool _documentsVisible = true;
  bool _problemsExpanded = false;
  bool _findOpen = false;
  bool _replaceOpen = false;
  final GlobalKey<FindBarState> _findBar = GlobalKey<FindBarState>();
  final GlobalKey<DocumentViewState> _documentView =
      GlobalKey<DocumentViewState>();
  final ScrollController _sourceScroll = ScrollController();
  List<OutlineEntry> _outline = const <OutlineEntry>[];

  /// Problems the last completed render found; edits clear [_issues] (their
  /// offsets go stale) but not this.
  int _renderedIssueCount = 0;
  bool _saving = false;
  bool _printing = false;
  bool _engineFailed = false;
  String? _saveError;

  /// Whether the current run of failed saves has had its toast. Typing
  /// retries the save on every keystroke; the status bar badge stays up
  /// throughout, so one toast per run is enough.
  bool _saveFailureAnnounced = false;
  double _previewZoom = 1;
  PreviewLayout _previewLayout = PreviewLayout.continuous;
  PageSize _pageSize = PageSize.usLetter;
  final List<String> _sourceFonts = sourceFontFamiliesFor(
    defaultTargetPlatform,
    web: kIsWeb,
  );
  final List<String> _previewFonts = previewFontFamiliesFor(
    defaultTargetPlatform,
    web: kIsWeb,
  );
  late String _sourceFontFamily = _sourceFonts.first;
  late String _previewFontFamily = _previewFonts.first;
  bool _documentsMinimized = false;
  bool _sourceMinimized = false;
  bool _previewMinimized = false;
  final GlobalKey _previewPaneKey = GlobalKey();
  Timer? _autoRenderTimer;
  int _renderGeneration = 0;
  var _saveRevision = 0;

  DocumentStore get store => widget.store;

  bool get _isApple =>
      defaultTargetPlatform == TargetPlatform.macOS ||
      defaultTargetPlatform == TargetPlatform.iOS;

  /// Whether the Documents pane is part of the current layout; recorded by
  /// the layout builder so maximizing only folds panes that are shown.
  bool _documentsShown = true;

  /// The Documents pane state to return to when a maximized pane restores.
  bool? _documentsMinimizedBeforeMaximize;

  bool get _previewMaximized =>
      (!_documentsShown || _documentsMinimized) &&
      _sourceMinimized &&
      !_previewMinimized;

  bool get _sourceMaximized =>
      (!_documentsShown || _documentsMinimized) &&
      _previewMinimized &&
      !_sourceMinimized;

  @override
  void initState() {
    super.initState();
    final documents = store.documents;
    _document =
        store.byId(store.lastOpenedId ?? '') ??
        (documents.isNotEmpty
            ? documents.first
            : store.create(name: 'Untitled', source: blankTemplate.source));
    store.lastOpenedId = _document.id;
    // A valid selection lets the editor's undo history record the text as
    // loaded; without one the first edit has nothing to return to.
    _source = HighlightingTextController(text: _document.source)
      ..selection = const TextSelection.collapsed(offset: 0);
    store.onPersistError = _handlePersistError;
    final loadError = store.takeLoadError();
    if (loadError != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _handlePersistError(loadError, StackTrace.empty),
      );
    }
    if (store.recoveryPayload != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        // A wide window shows the notice at the top of the Documents pane;
        // a narrower one keeps that pane in a sheet the reader may never
        // open, so it says where to look.
        if (!mounted ||
            MediaQuery.sizeOf(context).width >= documentBrowserBreakpoint) {
          return;
        }
        showMToast(
          context,
          semanticLabel: 'Local data recovered',
          duration: const Duration(seconds: 10),
          builder: (_) => const Text(
            'A damaged record was skipped. Open Documents to keep or delete '
            'it.',
          ),
        );
      });
    }
    if (!widget.persistentStorage) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        showMToast(
          context,
          semanticLabel: 'Local storage is unavailable',
          builder: (_) => const Text(
            'Local storage is unavailable. This is a temporary session.',
          ),
        );
      });
    }
    _initializeEngine();
  }

  @override
  void dispose() {
    _autoRenderTimer?.cancel();
    if (store.onPersistError == _handlePersistError) {
      store.onPersistError = null;
    }
    store.updateSource(_document.id, _source.text);
    unawaited(store.flush().catchError((_) {}));
    _source.dispose();
    _sourceFocus.dispose();
    _sourceScroll.dispose();
    super.dispose();
  }

  void _handlePersistError(DocumentPersistenceException error, StackTrace _) {
    if (!mounted) return;
    setState(() {
      _saving = false;
      _saveError = error.toString();
    });
    if (_saveFailureAnnounced) return;
    _saveFailureAnnounced = true;
    showMToast(
      context,
      semanticLabel: 'Document could not be saved',
      builder: (_) => const Text(
        'Could not save the document on this device. Export it as .tex to keep a copy.',
      ),
    );
  }

  Future<void> _initializeEngine() async {
    setState(() {
      _engineLoading = true;
      _engineFailed = false;
    });
    try {
      await (widget.engineInitializer ?? RatexFlutter.ensureInitialized)()
          .timeout(widget.engineTimeout);
      if (!mounted) return;
      setState(() {
        _engineLoading = false;
        _engineReady = true;
      });
      unawaited(_render());
    } on Object catch (error) {
      // The engine's own message is written for whoever builds the app, so
      // it goes to the log and the preview states the failure plainly.
      debugPrint('ManyMath: the typesetting engine failed to load: $error');
      if (!mounted) return;
      setState(() {
        _engineLoading = false;
        _engineReady = false;
        _engineFailed = true;
      });
    }
  }

  /// The failure screen's Reload: a fresh page on the web, where the engine
  /// is fetched again, and another start elsewhere.
  void _reloadAfterFailure() {
    if (canReloadPage) {
      reloadPage();
    } else {
      unawaited(_initializeEngine());
    }
  }

  void _sourceChanged(String source) {
    store.updateSource(_document.id, source);
    _document = store.byId(_document.id) ?? _document;
    final revision = ++_saveRevision;
    setState(() {
      _changesPending = true;
      _issues = const <FormulaIssue>[];
      _saving = true;
      _saveError = null;
    });
    if (_autoRender) _scheduleAutoRender();
    unawaited(_confirmSaved(revision));
  }

  Future<void> _confirmSaved(int revision) async {
    try {
      await store.flush();
    } on DocumentPersistenceException {
      return;
    }
    _saveFailureAnnounced = false;
    if (!mounted || revision != _saveRevision) return;
    setState(() => _saving = false);
  }

  void _scheduleAutoRender() {
    _autoRenderTimer?.cancel();
    _autoRenderTimer = Timer(autoRenderDelay, () {
      _autoRenderTimer = null;
      unawaited(_render(validateFormulas: false));
    });
  }

  void _renderManually() {
    if (!_autoRender) unawaited(_render());
  }

  void _setAutoRender(bool enabled) {
    setState(() => _autoRender = enabled);
    if (enabled && _changesPending) {
      // Toggling on is a deliberate action: render pending changes right
      // away rather than after the typing debounce.
      unawaited(_render());
    } else if (!enabled) {
      _autoRenderTimer?.cancel();
      _autoRenderTimer = null;
      _renderGeneration += 1;
    }
  }

  Future<void> _render({bool validateFormulas = true}) async {
    if (!_engineReady) return;
    _autoRenderTimer?.cancel();
    _autoRenderTimer = null;
    final generation = ++_renderGeneration;
    final source = _source.text;

    // Flutter's compute() uses the current event loop on web, but runs this
    // pure parsing phase in an isolate on native. Auto render reaches this
    // after its debounce timer, so the latest keystroke has already painted.
    final parsed = kIsWeb
        ? _parseDocument(source)
        : await compute(_parseDocument, source, debugLabel: 'ManyMath parse');
    if (!mounted || generation != _renderGeneration || source != _source.text) {
      return;
    }

    // Auto render relies on each RatexMath widget's own error presentation.
    // Running this preflight would synchronously render every formula once
    // before the preview renders visible formulas again.
    final issues = validateFormulas
        ? widget.formulaChecker != null
              ? widget.formulaChecker!(parsed.blocks)
              : checkFormulas(
                  parsed.blocks,
                  macroPreamble: parsed.macroPreamble,
                )
        : const <FormulaIssue>[];
    if (!mounted || generation != _renderGeneration || source != _source.text) {
      return;
    }
    setState(() {
      // Open the panel when problems appear and close it when they are
      // gone, but leave it as the reader set it while problems persist
      // across renders.
      if (issues.isEmpty) {
        _problemsExpanded = false;
      } else if (_renderedIssueCount == 0) {
        _problemsExpanded = true;
      }
      _renderedIssueCount = issues.length;
      _blocks = parsed.blocks;
      _outline = documentOutline(parsed.blocks);
      _macroPreamble = parsed.macroPreamble;
      _issues = issues;
      _wordCount = parsed.words;
      _changesPending = false;
    });
  }

  Future<void> _saveNow() async {
    // An explicit save is answered even if the failure was already announced.
    _saveFailureAnnounced = false;
    store.updateSource(_document.id, _source.text);
    store.save();
    final revision = ++_saveRevision;
    setState(() {
      _saving = true;
      _saveError = null;
    });
    await _confirmSaved(revision);
  }

  void _jumpTo(FormulaIssue issue) {
    final selection = issue.selection;
    if (selection == null) return;
    final start = selection.$1.clamp(0, _source.text.length);
    final end = selection.$2.clamp(start, _source.text.length);
    setState(() => _compactSurface = EditorSurface.source);
    _source.selection = TextSelection(baseOffset: start, extentOffset: end);
    _sourceFocus.requestFocus();
    // A programmatic selection change does not reveal the caret on its own.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _source.selection.start != start) return;
      editableTextKey.currentState?.bringIntoView(TextPosition(offset: start));
    });
  }

  /// Shows a heading in both panes: the source scrolls its command to the
  /// top with the caret on it, and the preview scrolls to the heading.
  void _goToHeading(OutlineEntry entry) {
    final start = entry.sourceStart;
    if (start != null) {
      final offset = start.clamp(0, _source.text.length);
      _source.selection = TextSelection.collapsed(offset: offset);
      if (!_compactPreviewShown) _sourceFocus.requestFocus();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final editable = editableTextKey.currentState;
        if (!mounted || editable == null || !_sourceScroll.hasClients) return;
        final caret = editable.renderEditable.getLocalRectForCaret(
          TextPosition(offset: offset),
        );
        final position = _sourceScroll.position;
        position.jumpTo(
          (position.pixels + caret.top - 8).clamp(
            position.minScrollExtent,
            position.maxScrollExtent,
          ),
        );
      });
    }
    unawaited(_documentView.currentState?.revealBlock(entry.blockIndex));
  }

  /// Whether the compact layout is showing the preview rather than the
  /// source; going to a heading there keeps the reader on the preview.
  bool get _compactPreviewShown =>
      MediaQuery.sizeOf(context).width < editorCompactBreakpoint &&
      _compactSurface == EditorSurface.preview;

  /// Opens the find bar, or moves focus back to it. Text selected in the
  /// source becomes the search when it is a short single line; with the bar
  /// already in use the selection is only its current match.
  void _openFind({required bool replace}) {
    final selection = _source.selection;
    String? seed;
    if (_sourceFocus.hasFocus && selection.isValid && !selection.isCollapsed) {
      final selected = selection.textInside(_source.text);
      if (selected.length <= 200 && !selected.contains('\n')) seed = selected;
    }
    // The bar takes focus once it is built; until then keys typed straight
    // after the shortcut must not land in the source.
    if (_sourceFocus.hasFocus) _sourceFocus.unfocus();
    setState(() {
      _replaceOpen = replace || (_findOpen && _replaceOpen);
      _findOpen = true;
      _compactSurface = EditorSurface.source;
      if (_sourceMinimized) _sourceMinimized = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final bar = _findBar.currentState;
      if (!mounted || bar == null) return;
      if (replace && (seed != null || bar.hasQuery)) {
        bar.focusReplacement(seed: seed);
      } else {
        bar.focusQuery(seed: seed);
      }
    });
  }

  void _closeFind() {
    setState(() {
      _findOpen = false;
      _replaceOpen = false;
    });
    _source.clearHighlights();
    _sourceFocus.requestFocus();
  }

  /// Selects a match in the source without taking focus from the find bar.
  void _revealMatch(TextRange match) {
    final end = match.end.clamp(0, _source.text.length);
    final start = match.start.clamp(0, end);
    _source.selection = TextSelection(baseOffset: start, extentOffset: end);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _source.selection.start != start) return;
      editableTextKey.currentState?.bringIntoView(TextPosition(offset: start));
    });
  }

  void _editFromFind(TextEditingValue value) {
    _source.value = value;
    _sourceChanged(_source.text);
  }

  /// Formatting shortcuts edit the source only while it has focus; with the
  /// source minimized, or behind the compact preview, they would otherwise
  /// change text the reader cannot see.
  void _applySnippetShortcut(Snippet snippet) {
    if (_sourceFocus.hasFocus) _applySnippet(snippet);
  }

  void _applySnippet(Snippet snippet) {
    _source.value = applySnippet(_source.value, snippet);
    _sourceChanged(_source.text);
    _sourceFocus.requestFocus();
  }

  Future<void> _copySource() async {
    await Clipboard.setData(ClipboardData(text: _source.text));
    if (!mounted) return;
    showMToast(
      context,
      semanticLabel: 'LaTeX source copied',
      builder: (_) => const Text('LaTeX source copied'),
    );
  }

  void _setZoom(double next) {
    // Steps of 0.1 accumulate float error (0.7000000000000001), which would
    // leave the limit button enabled for one dead tap.
    final rounded = (next * 10).roundToDouble() / 10;
    setState(
      () => _previewZoom = rounded.clamp(minPreviewZoom, maxPreviewZoom),
    );
  }

  void _selectDocument(ManyMathDocument document) {
    if (document.id == _document.id) return;
    store.updateSource(_document.id, _source.text);
    setState(() {
      _document = document;
      editableTextKey = GlobalKey<EditableTextState>();
      _source.value = TextEditingValue(
        text: document.source,
        selection: const TextSelection.collapsed(offset: 0),
      );
      _issues = const <FormulaIssue>[];
      _renderedIssueCount = 0;
      _changesPending = false;
      _saving = false;
      _saveError = null;
    });
    store.lastOpenedId = document.id;
    unawaited(_render());
  }

  Future<void> _createDocument() async {
    var name = 'Untitled';
    var template = blankTemplate;
    final created = await showMDialog<bool>(
      context,
      semanticLabel: 'Create a document',
      builder: (dialogContext) => MDialogContent(
        title: 'New document',
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              const MLabel('Document name'),
              const SizedBox(height: 7),
              MTextField(
                initialValue: name,
                autofocus: MediaQuery.sizeOf(dialogContext).width >= 640,
                semanticLabel: 'Document name',
                onChanged: (value) => name = value,
                onSubmitted: (_) => Navigator.of(dialogContext).pop(true),
              ),
              const SizedBox(height: 14),
              const MLabel('Template'),
              const SizedBox(height: 7),
              MSelect<DocumentTemplate>(
                semanticLabel: 'Document template',
                initialValue: template,
                items: <MSelectItem<DocumentTemplate>>[
                  for (final item in documentTemplates)
                    MSelectItem(value: item, label: item.name),
                ],
                onChanged: (value) {
                  if (value != null) template = value;
                },
              ),
            ],
          ),
        ),
        actions: <Widget>[
          MButton(
            variant: MButtonVariant.ghost,
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          MButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Create'),
          ),
        ],
      ),
    );
    if (created != true || !mounted) return;
    _selectDocument(store.create(name: name, source: template.source));
  }

  Future<void> _renameDocument(ManyMathDocument document) async {
    var name = document.name;
    final rename = await showMDialog<bool>(
      context,
      semanticLabel: 'Rename ${document.name}',
      builder: (dialogContext) => MDialogContent(
        title: 'Rename document',
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: MTextField(
            initialValue: document.name,
            autofocus: MediaQuery.sizeOf(dialogContext).width >= 640,
            semanticLabel: 'Document name',
            onChanged: (value) => name = value,
            onSubmitted: (_) => Navigator.of(dialogContext).pop(true),
          ),
        ),
        actions: <Widget>[
          MButton(
            variant: MButtonVariant.ghost,
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          MButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Rename'),
          ),
        ],
      ),
    );
    if (rename != true || !mounted || !store.rename(document.id, name)) return;
    if (document.id == _document.id) {
      setState(() => _document = store.byId(document.id)!);
    }
  }

  Future<void> _deleteDocument(ManyMathDocument document) async {
    final confirmed = await showMConfirmDialog(
      context,
      title: 'Delete "${document.name}"?',
      message:
          'The document is removed from this device. This cannot be undone.',
      confirmLabel: 'Delete',
      confirmVariant: MButtonVariant.destructive,
    );
    if (!confirmed || !mounted) return;
    store.remove(document.id);
    if (document.id != _document.id) return;
    final remaining = store.documents;
    _selectDocument(
      remaining.isNotEmpty
          ? remaining.first
          : store.create(name: 'Untitled', source: blankTemplate.source),
    );
  }

  void _handleDocumentAction(ManyMathDocument document, DocumentAction action) {
    switch (action) {
      case DocumentAction.rename:
        unawaited(_renameDocument(document));
      case DocumentAction.duplicate:
        store.updateSource(_document.id, _source.text);
        final duplicate = store.duplicate(document.id);
        if (duplicate != null) _selectDocument(duplicate);
      case DocumentAction.delete:
        unawaited(_deleteDocument(document));
    }
  }

  Future<void> _importTex() async {
    try {
      final imported = await widget.openTex();
      if (imported == null || !mounted) return;
      final document = store.create(
        name: imported.name,
        source: imported.contents,
      );
      _selectDocument(document);
      showMToast(
        context,
        semanticLabel: 'LaTeX document imported',
        builder: (_) => Text('Imported ${imported.name}'),
      );
    } on Object catch (error) {
      // The exception text names paths and platform errors; it goes to the
      // log and the reader gets the outcome.
      debugPrint('ManyMath: import failed: $error');
      if (!mounted) return;
      showMToast(
        context,
        semanticLabel: 'LaTeX import failed',
        builder: (_) => const Text(
          'Could not import that file. Choose a .tex file saved as plain text.',
        ),
      );
    }
  }

  Future<void> _exportTex() async {
    await _saveNow();
    try {
      final destination = await widget.saveTex(_document.name, _source.text);
      if (destination == null || !mounted) return;
      showMToast(
        context,
        semanticLabel: 'LaTeX document exported',
        builder: (_) => Text('Exported $destination'),
      );
    } on Object catch (error) {
      debugPrint('ManyMath: export failed: $error');
      if (!mounted) return;
      showMToast(
        context,
        semanticLabel: 'LaTeX export failed',
        builder: (_) => const Text(
          'Could not export the document. Try again, or use Copy source.',
        ),
      );
    }
  }

  Future<void> _printDocument() async {
    if (_printing) return;
    if (!kIsWeb) {
      showMToast(
        context,
        semanticLabel: 'Print unavailable',
        builder: (_) => const Text('Printing is available in the web app'),
      );
      return;
    }
    setState(() => _printing = true);
    try {
      final formulaSvgs = await renderFormulaSvgs(_blocks, _macroPreamble);
      final html = buildPrintHtml(
        title: _document.name,
        blocks: _blocks,
        pageSize: _pageSize,
        formulaSvgs: formulaSvgs,
        fontBaseUrl: printFontBaseUrl(),
      );
      openPrintWindow(html);
      if (!mounted) return;
      showMToast(
        context,
        semanticLabel: 'Print window opened',
        builder: (_) => const Text(
          'Print window opened. Use the browser dialog to print or save '
          'as PDF.',
        ),
      );
    } on Object catch (error) {
      if (!mounted) return;
      // A StateError here carries a sentence written for the reader (a
      // blocked pop-up); anything else goes to the log only.
      if (error is! StateError) debugPrint('ManyMath: print failed: $error');
      final message = error is StateError
          ? error.message
          : 'Could not prepare the document for printing. Try again once the preview has rendered.';
      showMToast(
        context,
        semanticLabel: 'Print failed',
        builder: (_) => Text(message),
      );
    } finally {
      if (mounted) setState(() => _printing = false);
    }
  }

  Future<void> _showDocuments() async {
    final viewport = MediaQuery.sizeOf(context);
    if (viewport.width >= documentBrowserBreakpoint) {
      setState(() => _documentsVisible = !_documentsVisible);
      return;
    }
    final isPhone = viewport.width < 640;
    VoidCallback? afterClose;
    await showMSheet<void>(
      context,
      anchor: isPhone ? MSheetAnchor.bottom : MSheetAnchor.start,
      semanticLabel: 'Documents',
      builder: (sheetContext) {
        void close() => Navigator.of(sheetContext).pop();

        void closeThen(VoidCallback action) {
          afterClose = action;
          close();
        }

        return SizedBox(
          height: isPhone ? math.min(560, viewport.height * 0.72) : null,
          child: DocumentBrowser(
            store: store,
            selectedId: _document.id,
            onClose: close,
            onCreate: () => closeThen(() => unawaited(_createDocument())),
            onSelect: (document) => closeThen(() => _selectDocument(document)),
            onAction: (document, action) =>
                closeThen(() => _handleDocumentAction(document, action)),
          ),
        );
      },
    );
    if (mounted) afterClose?.call();
  }

  Future<void> _showShortcuts() {
    return showMDialog<void>(
      context,
      semanticLabel: 'Keyboard shortcuts',
      builder: (dialogContext) => MDialogContent(
        title: 'Keyboard shortcuts',
        content: ShortcutsHelp(apple: _isApple),
        actions: <Widget>[
          MButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _showAbout() {
    return showMDialog<void>(
      context,
      semanticLabel: 'About ManyMath',
      builder: (dialogContext) => MDialogContent(
        title: 'About ManyMath',
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: const Text(
            'ManyMath is a LaTeX mathematics editor from ManyMath LLC. '
            'Documents stay on this device and can be imported or exported as '
            '.tex files. The RaTeX engine renders the preview locally.',
          ),
        ),
        actions: <Widget>[
          MButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  /// The preview state worth a header badge, or null once the preview shows
  /// the current source without problems.
  String? get _renderStatus {
    if (_engineLoading) return 'Loading engine';
    if (_changesPending) return 'Changes pending';
    if (_issues.isNotEmpty) {
      return '${_issues.length} problem${_issues.length == 1 ? '' : 's'}';
    }
    return null;
  }

  /// The short form of [_renderStatus] for a narrow header.
  String? get _compactRenderStatus {
    if (_engineLoading) return 'Loading';
    if (_changesPending) return 'Pending';
    if (_issues.isNotEmpty) {
      return '${_issues.length} issue${_issues.length == 1 ? '' : 's'}';
    }
    return _renderStatus;
  }

  Widget _statusBadge(String text, String status) {
    return Semantics(
      container: true,
      liveRegion: true,
      label: 'Preview status: $status',
      excludeSemantics: true,
      child: MBadge(
        variant: _issues.isEmpty
            ? MBadgeVariant.secondary
            : MBadgeVariant.destructive,
        child: Text(
          text,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final platformDark =
        MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    final effectiveTheme = widget.themeMode == AppThemeMode.system
        ? (platformDark ? AppThemeMode.dark : AppThemeMode.light)
        : widget.themeMode;
    // Icon and label both show the theme the button switches to.
    final (themeIcon, themeIconColor, themeLabel) = switch (effectiveTheme) {
      AppThemeMode.light => (MIconData.moon, null, 'Use dark theme'),
      AppThemeMode.dark => (
        MIconData.chevronRight,
        manyMathTerminalGreen,
        'Use terminal theme',
      ),
      AppThemeMode.terminal => (
        MIconData.moon,
        manyMathNightRed,
        'Use night theme',
      ),
      _ => (MIconData.sun, null, 'Use light theme'),
    };
    if (_engineFailed) {
      return EngineFailureScreen(
        onReload: _reloadAfterFailure,
        reloadsPage: canReloadPage,
        documentsKept: widget.persistentStorage,
      );
    }
    final renderStatus = _renderStatus;
    final phoneHeader =
        MediaQuery.sizeOf(context).width < phoneHeaderBreakpoint;

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.enter, control: true):
            _renderManually,
        const SingleActivator(LogicalKeyboardKey.enter, meta: true):
            _renderManually,
        const SingleActivator(LogicalKeyboardKey.keyS, control: true): () {
          unawaited(_saveNow());
        },
        const SingleActivator(LogicalKeyboardKey.keyS, meta: true): () {
          unawaited(_saveNow());
        },
        const SingleActivator(LogicalKeyboardKey.keyB, control: true): () =>
            _applySnippetShortcut(snippetBold),
        const SingleActivator(LogicalKeyboardKey.keyB, meta: true): () =>
            _applySnippetShortcut(snippetBold),
        const SingleActivator(LogicalKeyboardKey.keyI, control: true): () =>
            _applySnippetShortcut(snippetItalic),
        const SingleActivator(LogicalKeyboardKey.keyI, meta: true): () =>
            _applySnippetShortcut(snippetItalic),
        const SingleActivator(LogicalKeyboardKey.keyM, control: true): () =>
            _applySnippetShortcut(snippetInlineMath),
        const SingleActivator(LogicalKeyboardKey.keyM, meta: true): () =>
            _applySnippetShortcut(snippetInlineMath),
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): () =>
            _openFind(replace: false),
        const SingleActivator(LogicalKeyboardKey.keyF, meta: true): () =>
            _openFind(replace: false),
        // Ctrl+H deletes backward in macOS text fields, so the Mac uses the
        // platform's own Option-Command-F for replace.
        if (!_isApple)
          const SingleActivator(LogicalKeyboardKey.keyH, control: true): () =>
              _openFind(replace: true),
        const SingleActivator(
          LogicalKeyboardKey.keyF,
          meta: true,
          alt: true,
        ): () =>
            _openFind(replace: true),
      },
      child: Focus(
        autofocus: true,
        child: MScaffold(
          header: MAppHeader(
            title: 'ManyMath',
            headingLevel: 1,
            compactBreakpoint: 780,
            // Tighter actions on a phone leave the status room to read
            // whole beside the name.
            actionSpacing: MediaQuery.sizeOf(context).width < 780 ? 4 : 8,
            subtitle: _document.name,
            leading: const ExcludeSemantics(child: ManyMathMark()),
            status: renderStatus == null
                ? null
                : _statusBadge(renderStatus, renderStatus),
            // On a phone the badge switches to a short form before it is
            // cut; screen readers still hear the full status.
            compactStatus: renderStatus == null
                ? null
                : _statusBadge(_compactRenderStatus!, renderStatus),
            actions: <Widget>[
              MIconButton(
                icon: MIconData.folder,
                label:
                    MediaQuery.sizeOf(context).width >=
                            documentBrowserBreakpoint &&
                        _documentsVisible
                    ? 'Hide documents'
                    : 'Open documents',
                size: MButtonSize.sm,
                onPressed: _showDocuments,
              ),
              // Document tools, then the text toggle, then the theme.
              _FileMenu(
                onCreate: _createDocument,
                onRename: () => _renameDocument(_document),
                onDuplicate: () =>
                    _handleDocumentAction(_document, DocumentAction.duplicate),
                onImport: _importTex,
                onExport: _exportTex,
                onPrint: _printDocument,
                onCopy: _copySource,
                onShortcuts: _showShortcuts,
                onAbout: _showAbout,
                // On a phone the render and theme toggles move into this
                // menu, so the document's name has room in the header.
                viewToggles: phoneHeader
                    ? _ViewToggles(
                        autoRender: _autoRender,
                        onToggleAutoRender: _engineReady
                            ? () => _setAutoRender(!_autoRender)
                            : null,
                        themeLabel: themeLabel,
                        onCycleTheme: widget.onCycleTheme,
                      )
                    : null,
              ),
              // Below 900 px the button is an icon alone, so name it on hover.
              if (!phoneHeader)
                MTooltip(
                  message: 'Auto render',
                  enabled: MediaQuery.sizeOf(context).width < 900,
                  child: MButton(
                    semanticLabel: _autoRender
                        ? 'Auto render: on. Activate to turn off'
                        : 'Auto render: off. Activate to turn on',
                    variant: _autoRender
                        ? MButtonVariant.secondary
                        : MButtonVariant.outline,
                    size: MButtonSize.sm,
                    onPressed: _engineReady
                        ? () => _setAutoRender(!_autoRender)
                        : null,
                    // A text button carries no icon; below 900 px the glyph
                    // alone is the control. The fill shows whether it is on.
                    child: MediaQuery.sizeOf(context).width >= 900
                        ? const Text('Auto render')
                        : MIcon(
                            _autoRender ? MIconData.check : MIconData.play,
                            size: 15,
                            excludeFromSemantics: true,
                          ),
                  ),
                ),
              if (!phoneHeader)
                _AppThemeButton(
                  icon: themeIcon,
                  color: themeIconColor,
                  label: themeLabel,
                  onPressed: widget.onCycleTheme,
                ),
            ],
          ),
          body: LayoutBuilder(
            builder: (context, constraints) {
              final showDocuments =
                  constraints.maxWidth >= documentBrowserBreakpoint &&
                  _documentsVisible;
              _documentsShown = showDocuments;
              final compact = constraints.maxWidth < editorCompactBreakpoint;
              final workspace = compact
                  ? _buildCompactWorkspace()
                  : _buildSplitWorkspace();
              if (!showDocuments) {
                return workspace;
              }
              if (_documentsMinimized) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    SizedBox(
                      width: 52,
                      child: _MinimizedPane(
                        title: 'Documents',
                        onExpand: _toggleDocumentsMinimized,
                      ),
                    ),
                    const MDivider(orientation: MDividerOrientation.vertical),
                    Expanded(child: workspace),
                  ],
                );
              }
              final documentsShare = (244 / constraints.maxWidth).clamp(
                0.15,
                0.4,
              );
              return MResizable(
                semanticLabel: 'Documents and editor pane sizes',
                initialSizes: <double>[documentsShare, 1 - documentsShare],
                children: <MResizableChild>[
                  MResizableChild(
                    id: 'documents',
                    minSize: 0.15,
                    maxSize: 0.4,
                    child: DocumentBrowser(
                      store: store,
                      selectedId: _document.id,
                      onSelect: _selectDocument,
                      onCreate: _createDocument,
                      onAction: _handleDocumentAction,
                      onMinimize: _toggleDocumentsMinimized,
                    ),
                  ),
                  MResizableChild(
                    id: 'workspace',
                    minSize: 0.5,
                    child: workspace,
                  ),
                ],
              );
            },
          ),
          footer: _StatusBar(
            wordCount: _wordCount,
            saving: _saving,
            saveError: _saveError,
            persistentStorage: widget.persistentStorage,
          ),
        ),
      ),
    );
  }

  Widget _buildCompactWorkspace() {
    final sourcePane = _buildSourcePane();
    final previewPane = _buildPreviewPane();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: MSegmentedControl<EditorSurface>(
            value: _compactSurface,
            fullWidth: true,
            onChanged: (value) => setState(() => _compactSurface = value),
            items: <MSegmentedItem<EditorSurface>>[
              const MSegmentedItem(
                value: EditorSurface.source,
                label: 'Source',
              ),
              const MSegmentedItem(
                value: EditorSurface.preview,
                label: 'Preview',
              ),
            ],
          ),
        ),
        const MDivider(),
        Expanded(
          child: IndexedStack(
            index: _compactSurface.index,
            children: <Widget>[sourcePane, previewPane],
          ),
        ),
      ],
    );
  }

  Widget _buildSplitWorkspace() {
    if (_sourceMinimized && _previewMinimized) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          SizedBox(
            width: 52,
            child: _MinimizedPane(
              title: 'Source',
              onExpand: _toggleSourceMinimized,
            ),
          ),
          const MDivider(orientation: MDividerOrientation.vertical),
          SizedBox(
            width: 52,
            child: _MinimizedPane(
              title: 'Preview',
              onExpand: _togglePreviewMinimized,
            ),
          ),
        ],
      );
    }

    if (_sourceMinimized) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          SizedBox(
            width: 52,
            child: _MinimizedPane(
              title: 'Source',
              onExpand: _toggleSourceMinimized,
            ),
          ),
          const MDivider(orientation: MDividerOrientation.vertical),
          Expanded(child: _buildPreviewPane(showMaximize: true)),
        ],
      );
    }

    if (_previewMinimized) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Expanded(child: _buildSourcePane(showMaximize: true)),
          const MDivider(orientation: MDividerOrientation.vertical),
          SizedBox(
            width: 52,
            child: _MinimizedPane(
              title: 'Preview',
              onExpand: _togglePreviewMinimized,
            ),
          ),
        ],
      );
    }

    final split = store.splitRatio.clamp(0.3, 0.7);
    return MResizable(
      semanticLabel: 'Source and preview pane sizes',
      initialSizes: <double>[split, 1 - split],
      onChanged: (sizes) => store.splitRatio = sizes.first,
      children: <MResizableChild>[
        MResizableChild(
          id: 'source',
          minSize: 0.3,
          maxSize: 0.7,
          child: _buildSourcePane(showMaximize: true),
        ),
        MResizableChild(
          id: 'preview',
          minSize: 0.3,
          maxSize: 0.7,
          child: _buildPreviewPane(showMaximize: true),
        ),
      ],
    );
  }

  Widget _buildSourcePane({bool showMaximize = false}) {
    final theme = MTheme.of(context);
    return ColoredBox(
      color: theme.colors.card,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _PaneHeader(
            title: 'Source',
            actions: <Widget>[
              // A single choice is no choice: the web build has one face.
              if (_sourceFonts.length > 1)
                SizedBox(
                  width: 150,
                  child: MSelect<String>(
                    semanticLabel: 'Source font',
                    initialValue: _sourceFontFamily,
                    style: const MSelectStyleDelta(minHeight: 32),
                    items: <MSelectItem<String>>[
                      for (final family in _sourceFonts)
                        MSelectItem(value: family, label: fontLabel(family)),
                    ],
                    onChanged: (value) {
                      if (value != null) {
                        setState(() => _sourceFontFamily = value);
                      }
                    },
                  ),
                ),
              _OutlineMenu(entries: _outline, onSelect: _goToHeading),
              MIconButton(
                icon: MIconData.search,
                label: 'Find and replace',
                size: MButtonSize.xs,
                onPressed: () =>
                    _findOpen ? _closeFind() : _openFind(replace: false),
              ),
              // Panes fold only in the split layout; the compact layout
              // switches between them instead.
              if (showMaximize)
                MIconButton(
                  icon: MIconData.chevronLeft,
                  label: 'Minimize source',
                  size: MButtonSize.xs,
                  onPressed: _toggleSourceMinimized,
                ),
              if (showMaximize)
                MIconButton(
                  icon: _sourceMaximized
                      ? MIconData.restore
                      : MIconData.maximize,
                  label: _sourceMaximized
                      ? 'Restore split view'
                      : 'Maximize source',
                  size: MButtonSize.xs,
                  onPressed: _toggleSourceMaximized,
                ),
            ],
          ),
          const MDivider(),
          EditorToolbar(onApply: _applySnippet),
          const MDivider(),
          if (_findOpen) ...<Widget>[
            FindBar(
              key: _findBar,
              source: _source,
              showReplace: _replaceOpen,
              onReveal: _revealMatch,
              onEdit: _editFromFind,
              onClose: _closeFind,
              onToggleReplace: () =>
                  setState(() => _replaceOpen = !_replaceOpen),
            ),
            const MDivider(),
          ],
          Expanded(
            child: Semantics(
              label: 'LaTeX source editor',
              textField: true,
              child: MouseRegion(
                cursor: SystemMouseCursors.text,
                child: _selectionGestures.buildGestureDetector(
                  behavior: HitTestBehavior.translucent,
                  child: ColoredBox(
                    color: theme.colors.card,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: _undoShortcuts(
                        child: EditableText(
                          key: editableTextKey,
                          controller: _source,
                          focusNode: _sourceFocus,
                          scrollController: _sourceScroll,
                          style: theme.typography.code.copyWith(
                            color: theme.colors.foreground,
                            fontFamily: _sourceFontFamily,
                            fontFamilyFallback: monoFontFallback,
                            fontSize: 13.5,
                            height: 1.55,
                          ),
                          cursorColor: theme.colors.foreground,
                          backgroundCursorColor: theme.colors.foreground,
                          selectionColor: theme.colors.ring.withValues(
                            alpha: 0.25,
                          ),
                          keyboardType: TextInputType.multiline,
                          maxLines: null,
                          expands: true,
                          onChanged: _sourceChanged,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (_issues.isNotEmpty)
            ErrorPanel(
              issues: _issues,
              expanded: _problemsExpanded,
              onToggle: () =>
                  setState(() => _problemsExpanded = !_problemsExpanded),
              onJump: _jumpTo,
            ),
        ],
      ),
    );
  }

  /// In a browser, Flutter leaves undo to the page's hidden text field,
  /// which knows only what was typed: a toolbar snippet or a replacement
  /// could not be undone. The editor's own undo history records every change,
  /// so the source sends undo and redo there instead.
  Widget _undoShortcuts({required Widget child}) {
    if (!kIsWeb) return child;
    final apple = _isApple;
    return Shortcuts(
      shortcuts: <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.keyZ, control: !apple, meta: apple):
            const UndoTextIntent(SelectionChangedCause.keyboard),
        SingleActivator(
          LogicalKeyboardKey.keyZ,
          shift: true,
          control: !apple,
          meta: apple,
        ): const RedoTextIntent(
          SelectionChangedCause.keyboard,
        ),
        if (!apple)
          const SingleActivator(LogicalKeyboardKey.keyY, control: true):
              const RedoTextIntent(SelectionChangedCause.keyboard),
      },
      child: child,
    );
  }

  Widget _buildPreviewPane({bool showMaximize = false}) {
    final platformDark =
        MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    return _PreviewPane(
      key: _previewPaneKey,
      documentKey: _documentView,
      blocks: _blocks,
      macroPreamble: _macroPreamble,
      zoom: _previewZoom,
      previewTheme: previewThemeForAppMode(
        widget.themeMode,
        platformDark: platformDark,
      ),
      previewFont: _previewFontFamily,
      previewFonts: _previewFonts,
      onPreviewFontChanged: (value) =>
          setState(() => _previewFontFamily = value),
      previewLayout: _previewLayout,
      pageSize: _pageSize,
      onPreviewLayoutChanged: (value) => setState(() => _previewLayout = value),
      onPageSizeChanged: (value) => setState(() => _pageSize = value),
      engineLoading: _engineLoading,
      onZoomOut: _previewZoom <= minPreviewZoom
          ? null
          : () => _setZoom(_previewZoom - 0.1),
      onResetZoom: _previewZoom == 1 ? null : () => _setZoom(1),
      onZoomIn: _previewZoom >= maxPreviewZoom
          ? null
          : () => _setZoom(_previewZoom + 0.1),
      maximized: _previewMaximized,
      onToggleMaximize: showMaximize ? _togglePreviewMaximized : null,
      onMinimize: showMaximize ? _togglePreviewMinimized : null,
    );
  }

  void _togglePreviewMaximized() {
    setState(() {
      final shouldMaximize = !_previewMaximized;
      _foldDocumentsForMaximize(shouldMaximize);
      _sourceMinimized = shouldMaximize;
      _previewMinimized = false;
    });
  }

  void _toggleSourceMaximized() {
    setState(() {
      final shouldMaximize = !_sourceMaximized;
      _foldDocumentsForMaximize(shouldMaximize);
      _previewMinimized = shouldMaximize;
      _sourceMinimized = false;
    });
  }

  /// Maximizing folds a shown Documents pane and restoring brings it back
  /// as it was; a pane the layout is not showing is left alone.
  void _foldDocumentsForMaximize(bool shouldMaximize) {
    if (shouldMaximize) {
      _documentsMinimizedBeforeMaximize = _documentsMinimized;
      if (_documentsShown) _documentsMinimized = true;
    } else {
      _documentsMinimized = _documentsMinimizedBeforeMaximize ?? false;
      _documentsMinimizedBeforeMaximize = null;
    }
  }

  void _toggleDocumentsMinimized() {
    setState(() => _documentsMinimized = !_documentsMinimized);
  }

  void _toggleSourceMinimized() {
    setState(() => _sourceMinimized = !_sourceMinimized);
  }

  void _togglePreviewMinimized() {
    setState(() => _previewMinimized = !_previewMinimized);
  }
}

/// Below this width the header keeps only the documents and actions buttons
/// and the actions menu takes the render and theme toggles.
const double phoneHeaderBreakpoint = 640;

/// The header toggles the actions menu carries on a phone.
class _ViewToggles {
  const _ViewToggles({
    required this.autoRender,
    required this.onToggleAutoRender,
    required this.themeLabel,
    required this.onCycleTheme,
  });

  final bool autoRender;

  /// Null until the engine is ready to render.
  final VoidCallback? onToggleAutoRender;
  final String themeLabel;
  final VoidCallback onCycleTheme;
}

class _FileMenu extends StatefulWidget {
  const _FileMenu({
    required this.onCreate,
    required this.onRename,
    required this.onDuplicate,
    required this.onImport,
    required this.onExport,
    required this.onPrint,
    required this.onCopy,
    required this.onShortcuts,
    required this.onAbout,
    this.viewToggles,
  });

  final VoidCallback onCreate;
  final VoidCallback onRename;
  final VoidCallback onDuplicate;
  final VoidCallback onImport;
  final VoidCallback onExport;
  final VoidCallback onPrint;
  final VoidCallback onCopy;
  final VoidCallback onShortcuts;
  final VoidCallback onAbout;
  final _ViewToggles? viewToggles;

  @override
  State<_FileMenu> createState() => _FileMenuState();
}

class _FileMenuState extends State<_FileMenu> {
  final MPopoverController _menu = MPopoverController();

  @override
  void dispose() {
    _menu.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MPopover(
      controller: _menu,
      semanticLabel: 'More actions',
      popoverBuilder: (context, close) => SizedBox(
        width: 208,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            _item('New document', widget.onCreate, close),
            _item('Rename', widget.onRename, close),
            _item('Duplicate', widget.onDuplicate, close),
            _item('Import .tex', widget.onImport, close),
            _item('Export .tex', widget.onExport, close),
            // Printing goes through the browser, so desktop builds leave it out.
            if (kIsWeb) _item('Print / PDF…', widget.onPrint, close),
            _item('Copy source', widget.onCopy, close),
            if (widget.viewToggles case final toggles?) ...<Widget>[
              const MDivider(),
              MListTile(
                title: const Text('Auto render'),
                trailing: toggles.autoRender
                    ? const MIcon(
                        MIconData.check,
                        size: 15,
                        excludeFromSemantics: true,
                      )
                    : null,
                semanticLabel: toggles.autoRender
                    ? 'Auto render: on. Activate to turn off'
                    : 'Auto render: off. Activate to turn on',
                onTap: toggles.onToggleAutoRender == null
                    ? null
                    : () {
                        close();
                        toggles.onToggleAutoRender!();
                      },
              ),
              _item(toggles.themeLabel, toggles.onCycleTheme, close),
            ],
            const MDivider(),
            _item('Keyboard shortcuts', widget.onShortcuts, close),
            _item('About ManyMath', widget.onAbout, close),
          ],
        ),
      ),
      child: MTooltip(
        message: 'More actions',
        child: FileActionsButton(
          label: 'More actions',
          onPressed: _menu.toggle,
        ),
      ),
    );
  }

  Widget _item(String label, VoidCallback action, VoidCallback close) {
    return MListTile(
      title: Text(label),
      onTap: () {
        close();
        action();
      },
    );
  }
}

/// The document's headings as a menu; choosing one shows it in the source
/// and the preview.
class _OutlineMenu extends StatefulWidget {
  const _OutlineMenu({required this.entries, required this.onSelect});

  final List<OutlineEntry> entries;
  final ValueChanged<OutlineEntry> onSelect;

  @override
  State<_OutlineMenu> createState() => _OutlineMenuState();
}

class _OutlineMenuState extends State<_OutlineMenu> {
  final MPopoverController _menu = MPopoverController();

  @override
  void dispose() {
    _menu.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = MTheme.of(context);
    return MPopover(
      controller: _menu,
      semanticLabel: 'Outline',
      popoverBuilder: (context, close) => SizedBox(
        width: 300,
        child: widget.entries.isEmpty
            ? Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  'No section headings yet. Add \\section{...} to the '
                  'source to list it here.',
                  style: theme.typography.bodySmall.copyWith(
                    color: theme.colors.mutedForeground,
                  ),
                ),
              )
            : ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 420),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      for (final entry in widget.entries)
                        MListTile(
                          title: Padding(
                            padding: EdgeInsets.only(
                              left: 14.0 * (entry.level - 1).clamp(0, 3),
                            ),
                            child: Text(
                              entry.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          onTap: () {
                            close();
                            widget.onSelect(entry);
                          },
                        ),
                    ],
                  ),
                ),
              ),
      ),
      child: SizedBox.square(
        dimension: 32,
        child: MTooltip(
          message: 'Outline',
          child: MButton(
            semanticLabel: 'Outline',
            variant: MButtonVariant.ghost,
            size: MButtonSize.xs,
            onPressed: _menu.toggle,
            style: const MButtonStyleDelta(
              minHeight: 32,
              padding: EdgeInsets.zero,
            ),
            child: const MIcon(
              MIconData.menu,
              size: 15,
              excludeFromSemantics: true,
            ),
          ),
        ),
      ),
    );
  }
}

class _PaneHeader extends StatelessWidget {
  const _PaneHeader({
    required this.title,
    this.subtitle,
    this.actions = const <Widget>[],
  });

  final String title;
  final String? subtitle;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = MTheme.of(context);
    return SizedBox(
      height: 44,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          children: <Widget>[
            Text(title, style: theme.typography.label),
            const SizedBox(width: 9),
            Expanded(
              child: Text(
                subtitle ?? '',
                style: theme.typography.caption.copyWith(
                  color: theme.colors.mutedForeground,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            ...actions,
          ],
        ),
      ),
    );
  }
}

class _MinimizedPane extends StatelessWidget {
  const _MinimizedPane({required this.title, required this.onExpand});

  final String title;
  final VoidCallback onExpand;

  @override
  Widget build(BuildContext context) {
    final theme = MTheme.of(context);
    return Semantics(
      label: 'Expand $title pane',
      button: true,
      container: true,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          key: ValueKey<String>('expand-$title-pane'),
          behavior: HitTestBehavior.opaque,
          onTap: onExpand,
          child: ColoredBox(
            color: theme.colors.card,
            child: Center(
              child: RotatedBox(
                quarterTurns: 3,
                child: Text(title, style: theme.typography.caption),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PreviewPane extends StatelessWidget {
  const _PreviewPane({
    required this.blocks,
    required this.macroPreamble,
    required this.zoom,
    required this.previewTheme,
    required this.previewFont,
    required this.previewFonts,
    required this.onPreviewFontChanged,
    required this.previewLayout,
    required this.pageSize,
    required this.onPreviewLayoutChanged,
    required this.onPageSizeChanged,
    required this.engineLoading,
    required this.onZoomOut,
    required this.onResetZoom,
    required this.onZoomIn,
    required this.maximized,
    required this.onToggleMaximize,
    required this.onMinimize,
    required this.documentKey,
    super.key,
  });

  final GlobalKey<DocumentViewState> documentKey;
  final List<DocBlock> blocks;
  final String macroPreamble;
  final double zoom;
  final PreviewTheme previewTheme;
  final String previewFont;
  final List<String> previewFonts;
  final ValueChanged<String> onPreviewFontChanged;
  final PreviewLayout previewLayout;
  final PageSize pageSize;
  final ValueChanged<PreviewLayout> onPreviewLayoutChanged;
  final ValueChanged<PageSize> onPageSizeChanged;
  final bool engineLoading;
  final VoidCallback? onZoomOut;
  final VoidCallback? onResetZoom;
  final VoidCallback? onZoomIn;
  final bool maximized;
  final VoidCallback? onToggleMaximize;
  final VoidCallback? onMinimize;

  @override
  Widget build(BuildContext context) {
    final theme = MTheme.of(context);
    final zoomLabel = '${(zoom * 100).round()}%';
    return ColoredBox(
      color: theme.colors.muted,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          ColoredBox(
            color: theme.colors.card,
            child: _PaneHeader(
              title: 'Preview',
              // The page size matters once the preview is paged, since it
              // is also what prints; the default layout needs no caption.
              subtitle: !engineLoading && previewLayout == PreviewLayout.pages
                  ? '${pageSize.label} pages'
                  : null,
              actions: <Widget>[
                _PageSetupMenu(
                  layout: previewLayout,
                  pageSize: pageSize,
                  onLayoutChanged: onPreviewLayoutChanged,
                  onPageSizeChanged: onPageSizeChanged,
                ),
                _PreviewFontMenu(
                  previewFont: previewFont,
                  families: previewFonts,
                  onChanged: onPreviewFontChanged,
                ),
                _SymbolButton(
                  symbol: '−',
                  label: 'Zoom out',
                  onPressed: onZoomOut,
                ),
                MButton(
                  semanticLabel: 'Reset preview zoom to 100 percent',
                  variant: MButtonVariant.ghost,
                  size: MButtonSize.xs,
                  onPressed: onResetZoom,
                  style: const MButtonStyleDelta(
                    minHeight: 32,
                    padding: EdgeInsets.symmetric(horizontal: 8),
                  ),
                  child: Text(zoomLabel),
                ),
                _SymbolButton(
                  symbol: '+',
                  label: 'Zoom in',
                  onPressed: onZoomIn,
                ),
                if (onMinimize != null)
                  MIconButton(
                    icon: MIconData.chevronRight,
                    label: 'Minimize preview',
                    size: MButtonSize.xs,
                    onPressed: onMinimize,
                  ),
                if (onToggleMaximize != null)
                  MIconButton(
                    icon: maximized ? MIconData.restore : MIconData.maximize,
                    label: maximized
                        ? 'Restore split view'
                        : 'Maximize preview',
                    size: MButtonSize.xs,
                    onPressed: onToggleMaximize,
                  ),
              ],
            ),
          ),
          const MDivider(),
          Expanded(
            child: _PreviewContent(
              documentKey: documentKey,
              blocks: blocks,
              macroPreamble: macroPreamble,
              zoom: zoom,
              previewTheme: previewTheme,
              previewFont: previewFont,
              previewLayout: previewLayout,
              pageSize: pageSize,
              engineLoading: engineLoading,
            ),
          ),
        ],
      ),
    );
  }
}

class _PreviewContent extends StatefulWidget {
  const _PreviewContent({
    required this.documentKey,
    required this.blocks,
    required this.macroPreamble,
    required this.zoom,
    required this.previewTheme,
    required this.previewFont,
    required this.previewLayout,
    required this.pageSize,
    required this.engineLoading,
  });

  final List<DocBlock> blocks;
  final String macroPreamble;
  final double zoom;
  final PreviewTheme previewTheme;
  final String previewFont;
  final PreviewLayout previewLayout;
  final PageSize pageSize;
  final bool engineLoading;
  final GlobalKey<DocumentViewState> documentKey;

  @override
  State<_PreviewContent> createState() => _PreviewContentState();
}

class _PreviewContentState extends State<_PreviewContent> {
  late Widget _content;

  @override
  void initState() {
    super.initState();
    _content = _buildContent(widget);
  }

  @override
  void didUpdateWidget(covariant _PreviewContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.blocks != widget.blocks ||
        oldWidget.macroPreamble != widget.macroPreamble ||
        oldWidget.zoom != widget.zoom ||
        oldWidget.previewTheme != widget.previewTheme ||
        oldWidget.previewFont != widget.previewFont ||
        oldWidget.previewLayout != widget.previewLayout ||
        oldWidget.pageSize != widget.pageSize ||
        oldWidget.engineLoading != widget.engineLoading) {
      _content = _buildContent(widget);
    }
  }

  Widget _buildContent(_PreviewContent preview) {
    if (preview.engineLoading) {
      return const Center(
        child: MLoadingState(message: 'Loading typesetting engine'),
      );
    }
    return RepaintBoundary(
      child: DocumentView(
        key: preview.documentKey,
        blocks: preview.blocks,
        macroPreamble: preview.macroPreamble,
        zoom: preview.zoom,
        previewTheme: preview.previewTheme,
        fontFamily: preview.previewFont,
        pageSize: preview.previewLayout == PreviewLayout.pages
            ? preview.pageSize
            : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => _content;
}

class _SymbolButton extends StatelessWidget {
  const _SymbolButton({
    required this.symbol,
    required this.label,
    required this.onPressed,
  });

  final String symbol;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: 32,
      child: MButton(
        semanticLabel: label,
        variant: MButtonVariant.ghost,
        size: MButtonSize.xs,
        onPressed: onPressed,
        style: const MButtonStyleDelta(minHeight: 32, padding: EdgeInsets.zero),
        child: Text(symbol, style: const TextStyle(fontSize: 18, height: 1)),
      ),
    );
  }
}

/// The preview pane's font dropdown, collapsed to a compact button so the
/// crowded header (theme, zoom, maximize) fits narrow layouts; the source
/// pane has room for a full MSelect instead. Opens the same style of menu
/// as the file menu, with a check on the active family.
class _PreviewFontMenu extends StatefulWidget {
  const _PreviewFontMenu({
    required this.previewFont,
    required this.families,
    required this.onChanged,
  });

  final String previewFont;
  final List<String> families;
  final ValueChanged<String> onChanged;

  @override
  State<_PreviewFontMenu> createState() => _PreviewFontMenuState();
}

class _PreviewFontMenuState extends State<_PreviewFontMenu> {
  final MPopoverController _menu = MPopoverController();

  @override
  void dispose() {
    _menu.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MPopover(
      controller: _menu,
      semanticLabel: 'Preview font',
      popoverBuilder: (context, close) => SizedBox(
        width: 220,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            for (final family in widget.families)
              MListTile(
                leading: family == widget.previewFont
                    ? const MIcon(
                        MIconData.check,
                        size: 15,
                        excludeFromSemantics: true,
                      )
                    : const SizedBox(width: 15),
                title: Text(fontLabel(family)),
                onTap: () {
                  close();
                  widget.onChanged(family);
                },
              ),
          ],
        ),
      ),
      child: SizedBox.square(
        dimension: 32,
        child: MTooltip(
          message: 'Preview font',
          child: MButton(
            semanticLabel: 'Preview font: ${fontLabel(widget.previewFont)}',
            variant: MButtonVariant.ghost,
            size: MButtonSize.xs,
            onPressed: _menu.toggle,
            style: const MButtonStyleDelta(
              minHeight: 32,
              padding: EdgeInsets.zero,
            ),
            child: const Text(
              'Aa',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
          ),
        ),
      ),
    );
  }
}

/// The preview pane's page setup menu: layout (continuous scroll vs.
/// discrete pages) and physical page size (shared with printing). Same
/// compact popover chrome as the neighboring font menu.
class _PageSetupMenu extends StatefulWidget {
  const _PageSetupMenu({
    required this.layout,
    required this.pageSize,
    required this.onLayoutChanged,
    required this.onPageSizeChanged,
  });

  final PreviewLayout layout;
  final PageSize pageSize;
  final ValueChanged<PreviewLayout> onLayoutChanged;
  final ValueChanged<PageSize> onPageSizeChanged;

  @override
  State<_PageSetupMenu> createState() => _PageSetupMenuState();
}

class _PageSetupMenuState extends State<_PageSetupMenu> {
  final MPopoverController _menu = MPopoverController();

  @override
  void dispose() {
    _menu.dispose();
    super.dispose();
  }

  Widget _check(bool active) => active
      ? const MIcon(MIconData.check, size: 15, excludeFromSemantics: true)
      : const SizedBox(width: 15);

  @override
  Widget build(BuildContext context) {
    final theme = MTheme.of(context);
    Widget sectionLabel(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 2),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Text(text, style: theme.typography.caption),
      ),
    );

    return MPopover(
      controller: _menu,
      semanticLabel: 'Page setup',
      popoverBuilder: (context, close) => SizedBox(
        width: 190,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            sectionLabel('Layout'),
            for (final layout in PreviewLayout.values)
              MListTile(
                leading: _check(layout == widget.layout),
                title: Text(layout.label),
                onTap: () {
                  close();
                  widget.onLayoutChanged(layout);
                },
              ),
            const MDivider(),
            sectionLabel('Page size'),
            for (final size in PageSize.values)
              MListTile(
                leading: _check(size == widget.pageSize),
                title: Text(size.label),
                onTap: () {
                  close();
                  widget.onPageSizeChanged(size);
                },
              ),
          ],
        ),
      ),
      child: SizedBox.square(
        dimension: 32,
        child: MTooltip(
          message: 'Page setup',
          child: MButton(
            semanticLabel:
                'Page setup: ${widget.layout.label} layout, '
                '${widget.pageSize.label}',
            variant: MButtonVariant.ghost,
            size: MButtonSize.xs,
            onPressed: _menu.toggle,
            style: const MButtonStyleDelta(
              minHeight: 32,
              padding: EdgeInsets.zero,
            ),
            child: const MIcon(
              MIconData.fileText,
              size: 16,
              excludeFromSemantics: true,
            ),
          ),
        ),
      ),
    );
  }
}

/// The app-wide theme toggle in the header. Same ghost chrome as the other
/// header icon buttons, but with the tint set on MIcon directly: MButton
/// forces its own IconTheme color, so MIconButton can't show the tinted
/// glyphs that advertise the terminal and night themes it switches to.
class _AppThemeButton extends StatelessWidget {
  const _AppThemeButton({
    required this.icon,
    required this.color,
    required this.label,
    required this.onPressed,
  });

  final MIconData icon;
  final Color? color;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: 32,
      child: MTooltip(
        message: label,
        child: MButton(
          semanticLabel: label,
          variant: MButtonVariant.ghost,
          size: MButtonSize.xs,
          onPressed: onPressed,
          style: const MButtonStyleDelta(
            minHeight: 32,
            padding: EdgeInsets.zero,
          ),
          child: MIcon(
            icon,
            size: 16,
            color: color,
            excludeFromSemantics: true,
          ),
        ),
      ),
    );
  }
}

class _StatusBar extends StatelessWidget {
  const _StatusBar({
    required this.wordCount,
    required this.saving,
    required this.saveError,
    required this.persistentStorage,
  });

  final int? wordCount;
  final bool saving;
  final String? saveError;
  final bool persistentStorage;

  @override
  Widget build(BuildContext context) {
    final theme = MTheme.of(context);
    // A saved document is the normal state and gets no label.
    final saveLabel = !persistentStorage
        ? 'Temporary session'
        : saveError != null
        ? 'Save failed'
        : saving
        ? 'Saving'
        : null;
    // The word count is the one figure a writer works to; it stays empty
    // until a render has produced it.
    final words = switch (wordCount) {
      null => '',
      1 => '1 word',
      final count => '$count words',
    };
    final caption = theme.typography.caption.copyWith(
      color: theme.colors.mutedForeground,
      fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
    );
    // A fixed height keeps the bar from jumping as the save badge comes and
    // goes.
    return SizedBox(
      height: 24,
      child: Row(
        children: <Widget>[
          if (saveLabel != null) ...<Widget>[
            MBadge(
              variant: persistentStorage && saveError == null
                  ? MBadgeVariant.secondary
                  : MBadgeVariant.destructive,
              child: Text(saveLabel),
            ),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: Text(
              words,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.end,
              style: caption,
            ),
          ),
        ],
      ),
    );
  }
}
