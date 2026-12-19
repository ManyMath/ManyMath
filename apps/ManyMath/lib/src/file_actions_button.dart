import 'package:flutter/widgets.dart';
import 'package:manyui/manyui.dart';

/// The button for per-document action menus (the header file menu and each
/// row of the Documents pane): the overflow glyph alone.
class FileActionsButton extends StatelessWidget {
  const FileActionsButton({
    required this.label,
    required this.onPressed,
    super.key,
  });

  final String label;
  final VoidCallback onPressed;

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
        child: const MIcon(
          MIconData.moreHorizontal,
          size: 16,
          excludeFromSemantics: true,
        ),
      ),
    );
  }
}
