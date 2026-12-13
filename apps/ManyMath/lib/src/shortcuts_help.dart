import 'package:flutter/widgets.dart';
import 'package:manyui/manyui.dart';

/// One row of the keyboard shortcuts list.
typedef ShortcutHelp = ({String action, String keys});

/// The editor's keyboard shortcuts, written for the platform. Keep this in
/// step with the bindings in the editor page and the find bar.
List<ShortcutHelp> editorShortcuts({required bool apple}) {
  final mod = apple ? 'Cmd' : 'Ctrl';
  return <ShortcutHelp>[
    (action: 'Render the preview', keys: '$mod+Enter'),
    (action: 'Save now', keys: '$mod+S'),
    (action: 'Bold', keys: '$mod+B'),
    (action: 'Italic', keys: '$mod+I'),
    (action: 'Inline math', keys: '$mod+M'),
    (action: 'Undo', keys: '$mod+Z'),
    (action: 'Redo', keys: '$mod+Shift+Z'),
    (action: 'Find', keys: '$mod+F'),
    (action: 'Find and replace', keys: apple ? 'Option+Cmd+F' : 'Ctrl+H'),
    (action: 'Next match', keys: 'Enter or F3'),
    (action: 'Previous match', keys: 'Shift+Enter or Shift+F3'),
    (action: 'Replace, from the Replace with field', keys: 'Enter'),
    (action: 'Close the find bar, a menu or a dialog', keys: 'Escape'),
  ];
}

/// The shortcuts list shown from the file menu.
class ShortcutsHelp extends StatelessWidget {
  const ShortcutsHelp({required this.apple, super.key});

  final bool apple;

  @override
  Widget build(BuildContext context) {
    final theme = MTheme.of(context);
    final keyStyle = theme.typography.code.copyWith(
      color: theme.colors.foreground,
      fontSize: 13,
    );
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 460),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          for (final shortcut in editorShortcuts(apple: apple))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: MergeSemantics(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: <Widget>[
                    Expanded(child: Text(shortcut.action)),
                    const SizedBox(width: 16),
                    Text(shortcut.keys, style: keyStyle),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 6),
          Text(
            'Bold, Italic and Inline math work while the source has focus.',
            style: theme.typography.bodySmall.copyWith(
              color: theme.colors.mutedForeground,
            ),
          ),
        ],
      ),
    );
  }
}
