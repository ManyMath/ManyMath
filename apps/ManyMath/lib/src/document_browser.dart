import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:manyui/manyui.dart';

import 'document_store.dart';
import 'file_actions_button.dart';

enum DocumentAction { rename, duplicate, delete }

class DocumentBrowser extends StatelessWidget {
  const DocumentBrowser({
    required this.store,
    required this.selectedId,
    required this.onSelect,
    required this.onCreate,
    required this.onAction,
    this.onClose,
    this.onMinimize,
    super.key,
  });

  final DocumentStore store;
  final String selectedId;
  final ValueChanged<ManyMathDocument> onSelect;
  final VoidCallback onCreate;
  final void Function(ManyMathDocument, DocumentAction) onAction;
  final VoidCallback? onClose;
  final VoidCallback? onMinimize;

  @override
  Widget build(BuildContext context) {
    final theme = MTheme.of(context);
    return ColoredBox(
      color: theme.colors.card,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          SizedBox(
            height: 52,
            child: Padding(
              padding: const EdgeInsets.only(left: 14, right: 8),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Semantics(
                      header: true,
                      headingLevel: 2,
                      child: Text('Documents', style: theme.typography.label),
                    ),
                  ),
                  MIconButton(
                    icon: MIconData.plus,
                    label: 'New document',
                    size: MButtonSize.xs,
                    onPressed: onCreate,
                  ),
                  if (onMinimize != null)
                    MIconButton(
                      icon: MIconData.chevronLeft,
                      label: 'Minimize documents',
                      size: MButtonSize.xs,
                      onPressed: onMinimize,
                    ),
                  if (onClose != null)
                    MIconButton(
                      icon: MIconData.close,
                      label: 'Close documents',
                      size: MButtonSize.xs,
                      onPressed: onClose,
                    ),
                ],
              ),
            ),
          ),
          const MDivider(),
          Expanded(
            child: ListenableBuilder(
              listenable: store,
              builder: (context, _) {
                final recovery = store.recoveryPayload;
                final list = _buildList(context, theme);
                if (recovery == null) return list;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Padding(
                      padding: const EdgeInsets.all(10),
                      child: MAlert(
                        title: 'Local data recovered',
                        message:
                            'A damaged record was skipped. Copy the original '
                            'data to keep it, or dismiss it to delete it.',
                        variant: MAlertVariant.neutral,
                        actions: <Widget>[
                          MButton(
                            size: MButtonSize.xs,
                            variant: MButtonVariant.outline,
                            onPressed: () => Clipboard.setData(
                              ClipboardData(text: recovery),
                            ),
                            child: const Text('Copy data'),
                          ),
                          MButton(
                            size: MButtonSize.xs,
                            variant: MButtonVariant.ghost,
                            onPressed: () =>
                                unawaited(store.clearRecoveryPayload()),
                            child: const Text('Dismiss'),
                          ),
                        ],
                      ),
                    ),
                    Expanded(child: list),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildList(BuildContext context, MThemeData theme) {
    final documents = store.documents;
    if (documents.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: MEmptyState(
            title: 'No documents yet',
            description: 'Create a document to start writing.',
            actions: <Widget>[
              MButton(onPressed: onCreate, child: const Text('New document')),
            ],
          ),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 6),
      itemCount: documents.length,
      itemBuilder: (context, index) {
        final document = documents[index];
        final updated = relativeDocumentTime(document.updatedAt);
        return MListTile(
          selected: document.id == selectedId,
          semanticLabel: 'Open ${document.name}, updated $updated',
          title: Text(
            document.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            updated,
            style: theme.typography.caption.copyWith(
              color: theme.colors.mutedForeground,
            ),
          ),
          trailing: _DocumentActions(
            documentName: document.name,
            onAction: (action) => onAction(document, action),
          ),
          onTap: () => onSelect(document),
        );
      },
    );
  }
}

class _DocumentActions extends StatefulWidget {
  const _DocumentActions({required this.documentName, required this.onAction});

  final String documentName;
  final ValueChanged<DocumentAction> onAction;

  @override
  State<_DocumentActions> createState() => _DocumentActionsState();
}

class _DocumentActionsState extends State<_DocumentActions> {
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
      semanticLabel: 'Actions for ${widget.documentName}',
      popoverBuilder: (context, close) => SizedBox(
        width: 176,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            _item('Rename', DocumentAction.rename, close),
            _item('Duplicate', DocumentAction.duplicate, close),
            // Destructive, but quiet: the confirmation dialog carries the
            // filled red button.
            MButton(
              variant: MButtonVariant.destructiveGhost,
              style: const MButtonStyleDelta(
                minHeight: 40,
                padding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              ),
              onPressed: () {
                close();
                widget.onAction(DocumentAction.delete);
              },
              child: const Align(
                alignment: Alignment.centerLeft,
                child: Text('Delete'),
              ),
            ),
          ],
        ),
      ),
      // The label carries the whole document name; the hover text is short.
      child: MTooltip(
        message: 'Document actions',
        child: FileActionsButton(
          label: 'Actions for ${widget.documentName}',
          onPressed: _menu.toggle,
        ),
      ),
    );
  }

  Widget _item(String label, DocumentAction action, VoidCallback close) {
    return MListTile(
      title: Text(label),
      onTap: () {
        close();
        widget.onAction(action);
      },
    );
  }
}

String relativeDocumentTime(DateTime time, {DateTime? now}) {
  final elapsed = (now ?? DateTime.now()).difference(time);
  if (elapsed.isNegative || elapsed.inMinutes < 1) return 'just now';
  if (elapsed.inHours < 1) return '${elapsed.inMinutes} min ago';
  if (elapsed.inDays < 1) return '${elapsed.inHours} h ago';
  if (elapsed.inDays < 7) return '${elapsed.inDays} d ago';
  final local = time.toLocal();
  return '${local.year}-${local.month.toString().padLeft(2, '0')}'
      '-${local.day.toString().padLeft(2, '0')}';
}
