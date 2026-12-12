import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:manyui/manyui.dart';

/// Every non-overlapping occurrence of [query] in [text], in order.
List<TextRange> findMatches(
  String text,
  String query, {
  bool matchCase = false,
}) {
  if (query.isEmpty) return const <TextRange>[];
  final haystack = matchCase ? text : text.toLowerCase();
  final needle = matchCase ? query : query.toLowerCase();
  // Lower-casing can change a string's length for a few scripts; matching
  // offsets must line up with the original text, so fall back to an exact
  // search rather than report shifted ranges.
  if (haystack.length != text.length || needle.length != query.length) {
    return findMatches(text, query, matchCase: true);
  }
  final matches = <TextRange>[];
  var start = haystack.indexOf(needle);
  while (start >= 0) {
    matches.add(TextRange(start: start, end: start + needle.length));
    start = haystack.indexOf(needle, start + needle.length);
  }
  return matches;
}

/// [value] with every range in [matches] replaced by [replacement], and the
/// caret after the last replacement.
TextEditingValue replaceAllMatches(
  TextEditingValue value,
  List<TextRange> matches,
  String replacement,
) {
  if (matches.isEmpty) return value;
  final buffer = StringBuffer();
  var cursor = 0;
  for (final match in matches) {
    buffer
      ..write(value.text.substring(cursor, match.start))
      ..write(replacement);
    cursor = match.end;
  }
  final caret = buffer.length;
  buffer.write(value.text.substring(cursor));
  return TextEditingValue(
    text: buffer.toString(),
    selection: TextSelection.collapsed(offset: caret),
  );
}

/// A source controller that can tint search matches while the find bar is
/// open.
class HighlightingTextController extends TextEditingController {
  HighlightingTextController({super.text});

  List<TextRange> _matches = const <TextRange>[];
  int? _current;
  Color _matchColor = const Color(0x00000000);
  Color _currentColor = const Color(0x00000000);

  List<TextRange> get matches => _matches;
  int? get currentMatch => _current;

  void setHighlights(
    List<TextRange> matches, {
    int? current,
    required Color matchColor,
    required Color currentColor,
  }) {
    if (listEquals(matches, _matches) &&
        current == _current &&
        matchColor == _matchColor &&
        currentColor == _currentColor) {
      return;
    }
    _matches = matches;
    _current = current;
    _matchColor = matchColor;
    _currentColor = currentColor;
    notifyListeners();
  }

  void clearHighlights() {
    if (_matches.isEmpty && _current == null) return;
    _matches = const <TextRange>[];
    _current = null;
    notifyListeners();
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final composing = withComposing && value.isComposingRangeValid;
    if (_matches.isEmpty || composing) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    final children = <TextSpan>[];
    var cursor = 0;
    for (var i = 0; i < _matches.length; i++) {
      final match = _matches[i];
      if (match.end > text.length) break;
      if (match.start > cursor) {
        children.add(TextSpan(text: text.substring(cursor, match.start)));
      }
      children.add(
        TextSpan(
          text: text.substring(match.start, match.end),
          style: TextStyle(
            backgroundColor: i == _current ? _currentColor : _matchColor,
          ),
        ),
      );
      cursor = match.end;
    }
    if (cursor < text.length) {
      children.add(TextSpan(text: text.substring(cursor)));
    }
    return TextSpan(style: style, children: children);
  }
}

/// The find and replace bar above the source.
///
/// It searches [source] as the reader types, shows the current match by
/// selecting it through [onReveal], and edits through [onEdit] so that every
/// replacement goes through the editor's own change handling and undo.
class FindBar extends StatefulWidget {
  const FindBar({
    required this.source,
    required this.showReplace,
    required this.onReveal,
    required this.onEdit,
    required this.onClose,
    required this.onToggleReplace,
    super.key,
  });

  final HighlightingTextController source;
  final bool showReplace;
  final ValueChanged<TextRange> onReveal;
  final ValueChanged<TextEditingValue> onEdit;
  final VoidCallback onClose;
  final VoidCallback onToggleReplace;

  @override
  State<FindBar> createState() => FindBarState();
}

class FindBarState extends State<FindBar> {
  final MController<String> _query = MController<String>('');
  final MController<String> _replacement = MController<String>('');
  final FocusNode _queryFocus = FocusNode(debugLabel: 'Find');
  final FocusNode _replacementFocus = FocusNode(debugLabel: 'Replace with');
  bool _matchCase = false;
  List<TextRange> _matches = const <TextRange>[];
  int? _current;
  String _searchedText = '';
  String _searchedQuery = '';
  bool _searchedCase = false;

  /// Set after Replace all; cleared by the next search.
  int? _replacedCount;

  @override
  void initState() {
    super.initState();
    widget.source.addListener(_sourceChanged);
    _query.addListener(_queryChanged);
  }

  @override
  void didUpdateWidget(FindBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.showReplace != widget.showReplace) {
      // The replace row takes room from the source; keep the match in view.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final current = _current;
        if (!mounted || current == null || current >= _matches.length) return;
        widget.onReveal(_matches[current]);
      });
    }
    if (oldWidget.source != widget.source) {
      oldWidget.source.removeListener(_sourceChanged);
      oldWidget.source.clearHighlights();
      widget.source.addListener(_sourceChanged);
      _search(fromOffset: widget.source.selection.start);
    }
  }

  @override
  void dispose() {
    widget.source.removeListener(_sourceChanged);
    widget.source.clearHighlights();
    _query.dispose();
    _replacement.dispose();
    _queryFocus.dispose();
    _replacementFocus.dispose();
    super.dispose();
  }

  /// Focuses the search field, replacing its text with [seed] when given, and
  /// selects the field's text so typing starts a new search.
  void focusQuery({String? seed}) {
    if (seed != null && seed.isNotEmpty && seed != _query.value) {
      _query.value = seed;
    }
    _queryFocus.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final context = _queryFocus.context;
      if (!mounted || context == null) return;
      Actions.maybeInvoke(
        context,
        const SelectAllTextIntent(SelectionChangedCause.keyboard),
      );
    });
    if (_matches.isNotEmpty && _current != null) {
      widget.onReveal(_matches[_current!]);
    }
  }

  bool get hasQuery => _query.value.isNotEmpty;

  /// Focuses the replacement field, first searching for [seed] when given.
  void focusReplacement({String? seed}) {
    if (seed != null && seed.isNotEmpty && seed != _query.value) {
      _query.value = seed;
    }
    _replacementFocus.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final context = _replacementFocus.context;
      if (!mounted || context == null) return;
      Actions.maybeInvoke(
        context,
        const SelectAllTextIntent(SelectionChangedCause.keyboard),
      );
    });
  }

  void _sourceChanged() {
    if (widget.source.text == _searchedText) return;
    _search(fromOffset: widget.source.selection.start, reveal: false);
  }

  void _queryChanged() {
    if (_query.value == _searchedQuery) return;
    _search(fromOffset: _searchStart);
  }

  /// Searching as the reader types starts where the current match starts, so
  /// adding a letter that still matches keeps the same place.
  int get _searchStart {
    final current = _current;
    if (current != null && current < _matches.length) {
      return _matches[current].start;
    }
    final selection = widget.source.selection;
    return selection.isValid ? selection.start : 0;
  }

  void _search({required int fromOffset, bool reveal = true}) {
    final text = widget.source.text;
    final matches = findMatches(text, _query.value, matchCase: _matchCase);
    int? current;
    if (matches.isNotEmpty) {
      final index = matches.indexWhere((m) => m.start >= fromOffset);
      current = index < 0 ? 0 : index;
    }
    setState(() {
      _searchedText = text;
      _searchedQuery = _query.value;
      _searchedCase = _matchCase;
      _matches = matches;
      _current = current;
      _replacedCount = null;
    });
    _paint();
    if (reveal && current != null) widget.onReveal(matches[current]);
  }

  void _paint() {
    final colors = MTheme.of(context).colors;
    widget.source.setHighlights(
      _matches,
      current: _current,
      matchColor: colors.ring.withValues(alpha: 0.18),
      currentColor: colors.ring.withValues(alpha: 0.45),
    );
  }

  bool get _stale =>
      widget.source.text != _searchedText ||
      _query.value != _searchedQuery ||
      _matchCase != _searchedCase;

  void _step(int delta) {
    if (_stale) _search(fromOffset: _searchStart, reveal: false);
    if (_matches.isEmpty) return;
    final count = _matches.length;
    final next = _current == null
        ? (delta > 0 ? 0 : count - 1)
        : (_current! + delta) % count;
    setState(() => _current = (next + count) % count);
    _paint();
    widget.onReveal(_matches[_current!]);
  }

  void next() => _step(1);
  void previous() => _step(-1);

  void _toggleMatchCase() {
    setState(() => _matchCase = !_matchCase);
    _search(fromOffset: _searchStart);
  }

  void replace() {
    if (_stale) _search(fromOffset: _searchStart, reveal: false);
    final current = _current;
    if (current == null || _matches.isEmpty) return;
    final match = _matches[current];
    final value = widget.source.value;
    final selection = value.selection;
    // The first press shows the match about to change; the next replaces it.
    if (selection.start != match.start || selection.end != match.end) {
      widget.onReveal(match);
      return;
    }
    final replacement = _replacement.value;
    final text = value.text.replaceRange(match.start, match.end, replacement);
    final after = match.start + replacement.length;
    widget.onEdit(
      TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: after),
      ),
    );
    _search(fromOffset: after);
  }

  void replaceAll() {
    if (_stale) _search(fromOffset: _searchStart, reveal: false);
    final count = _matches.length;
    if (count == 0) return;
    widget.onEdit(
      replaceAllMatches(widget.source.value, _matches, _replacement.value),
    );
    _search(fromOffset: 0, reveal: false);
    setState(() => _replacedCount = count);
  }

  /// Runs a button's [action] and keeps the keyboard in the bar, so Enter
  /// and Escape go on working after a click.
  void _thenFocus(FocusNode field, VoidCallback action) {
    action();
    field.requestFocus();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final keyboard = HardwareKeyboard.instance;
    if (key == LogicalKeyboardKey.escape) {
      widget.onClose();
      return KeyEventResult.handled;
    }
    final enter =
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter;
    if (enter && !keyboard.isControlPressed && !keyboard.isMetaPressed) {
      if (_replacementFocus.hasFocus && !keyboard.isShiftPressed) {
        replace();
      } else if (keyboard.isShiftPressed) {
        previous();
      } else {
        next();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.f3) {
      keyboard.isShiftPressed ? previous() : next();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  String get _countLabel {
    if (_replacedCount != null) {
      return 'Replaced $_replacedCount';
    }
    if (_query.value.isEmpty) return '';
    if (_matches.isEmpty) return 'No matches';
    return '${(_current ?? 0) + 1} of ${_matches.length}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = MTheme.of(context);
    final hasMatches = _matches.isNotEmpty;
    final countStyle = theme.typography.bodySmall.copyWith(
      color: theme.colors.mutedForeground,
    );
    return Focus(
      onKeyEvent: _onKey,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                MIconButton(
                  icon: widget.showReplace
                      ? MIconData.chevronDown
                      : MIconData.chevronRight,
                  label: widget.showReplace ? 'Hide replace' : 'Show replace',
                  size: MButtonSize.xs,
                  onPressed: widget.onToggleReplace,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: MTextField(
                    controller: _query,
                    focusNode: _queryFocus,
                    placeholder: 'Find',
                    semanticLabel: 'Find',
                    textInputAction: TextInputAction.search,
                    style: const MTextFieldStyleDelta(minHeight: 32),
                    onSubmitted: (_) {
                      next();
                      _queryFocus.requestFocus();
                    },
                  ),
                ),
                const SizedBox(width: 8),
                Semantics(
                  liveRegion: true,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minWidth: 52),
                    child: Text(
                      _countLabel,
                      style: countStyle,
                      maxLines: 1,
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                MButton(
                  semanticLabel: _matchCase
                      ? 'Match case: on. Activate to turn off'
                      : 'Match case: off. Activate to turn on',
                  variant: _matchCase
                      ? MButtonVariant.secondary
                      : MButtonVariant.ghost,
                  size: MButtonSize.xs,
                  onPressed: () => _thenFocus(_queryFocus, _toggleMatchCase),
                  child: const Text('Aa'),
                ),
                MIconButton(
                  icon: MIconData.arrowUp,
                  label: 'Previous match',
                  size: MButtonSize.xs,
                  onPressed: hasMatches
                      ? () => _thenFocus(_queryFocus, previous)
                      : null,
                ),
                MIconButton(
                  icon: MIconData.arrowDown,
                  label: 'Next match',
                  size: MButtonSize.xs,
                  onPressed: hasMatches
                      ? () => _thenFocus(_queryFocus, next)
                      : null,
                ),
                MIconButton(
                  icon: MIconData.close,
                  label: 'Close find',
                  size: MButtonSize.xs,
                  onPressed: widget.onClose,
                ),
              ],
            ),
            if (widget.showReplace) ...<Widget>[
              const SizedBox(height: 6),
              Row(
                children: <Widget>[
                  const SizedBox(width: 30),
                  Expanded(
                    child: MTextField(
                      controller: _replacement,
                      focusNode: _replacementFocus,
                      placeholder: 'Replace with',
                      semanticLabel: 'Replace with',
                      style: const MTextFieldStyleDelta(minHeight: 32),
                      onSubmitted: (_) {
                        replace();
                        _replacementFocus.requestFocus();
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  MButton(
                    variant: MButtonVariant.outline,
                    size: MButtonSize.sm,
                    onPressed: hasMatches
                        ? () => _thenFocus(_replacementFocus, replace)
                        : null,
                    child: const Text('Replace'),
                  ),
                  const SizedBox(width: 6),
                  MButton(
                    variant: MButtonVariant.outline,
                    size: MButtonSize.sm,
                    onPressed: hasMatches
                        ? () => _thenFocus(_replacementFocus, replaceAll)
                        : null,
                    child: const Text('Replace all'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
