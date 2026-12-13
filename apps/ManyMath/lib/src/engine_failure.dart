import 'package:flutter/widgets.dart';
import 'package:manyui/manyui.dart';

import 'branding.dart';

/// What the editor shows instead of itself when the typesetting engine
/// failed to start or did not answer in time.
class EngineFailureScreen extends StatelessWidget {
  const EngineFailureScreen({
    required this.onReload,
    required this.documentsKept,
    this.reloadsPage = false,
    super.key,
  });

  final VoidCallback onReload;

  /// Whether [onReload] reloads a web page, which is worth advice about the
  /// connection and the browser. Elsewhere it starts the engine again.
  final bool reloadsPage;

  /// Whether the documents are stored on this device, so the screen can say
  /// they are safe. False for a session that keeps nothing.
  final bool documentsKept;

  @override
  Widget build(BuildContext context) {
    final theme = MTheme.of(context);
    return ColoredBox(
      color: theme.colors.background,
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const ExcludeSemantics(child: ManyMathMark()),
                  const SizedBox(height: 20),
                  Semantics(
                    header: true,
                    child: Text(
                      'ManyMath could not start',
                      style: theme.typography.headlineSmall,
                    ),
                  ),
                  if (reloadsPage) ...<Widget>[
                    const SizedBox(height: 10),
                    Text(
                      'Check your connection and reload the page. If it '
                      'keeps happening, try another browser.',
                      style: theme.typography.body.copyWith(
                        color: theme.colors.mutedForeground,
                      ),
                    ),
                  ],
                  if (documentsKept) ...<Widget>[
                    SizedBox(height: reloadsPage ? 8 : 10),
                    Text(
                      'Your documents are still saved on this device.',
                      style: theme.typography.body.copyWith(
                        color: theme.colors.mutedForeground,
                      ),
                    ),
                  ],
                  const SizedBox(height: 20),
                  MButton(
                    autofocus: true,
                    onPressed: onReload,
                    child: Text(reloadsPage ? 'Reload' : 'Try again'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
