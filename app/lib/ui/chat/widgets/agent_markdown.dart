import 'dart:async';

import 'package:app/ui/chat/viewmodels/file_download_viewmodel.dart';
import 'package:app/ui/core/themes/themes.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:flutter/services.dart';
import 'package:gpt_markdown/gpt_markdown.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';

/// Provides a callback for quoting selected text from agent messages into the
/// chat composer.
class ChatQuoteScope extends InheritedWidget {
  const ChatQuoteScope({
    super.key,
    required this.onQuote,
    required super.child,
  });

  final ValueChanged<String> onQuote;

  static ChatQuoteScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ChatQuoteScope>();

  @override
  bool updateShouldNotify(ChatQuoteScope oldWidget) =>
      oldWidget.onQuote != onQuote;
}

/// Plan/32b — renders the agent's Markdown reply (GFM + code) themed to the
/// app's dark/mono look. Links open in the system browser (url_launcher);
/// code blocks get a copy button. Tolerant of partial markdown so it can also
/// drive the live streaming bubble.
class AgentMarkdown extends StatefulWidget {
  const AgentMarkdown(this.data, {super.key, this.selectable = false});

  final String data;

  /// Wrap in a [SelectionArea] so prose/code can be selected + copied (and
  /// quoted into the composer when inside a [ChatQuoteScope]). Off for the
  /// streaming bubble (content changes every frame).
  final bool selectable;

  @override
  State<AgentMarkdown> createState() => _AgentMarkdownState();

  /// Plan/73 — um link `file://` ou um caminho absoluto POSIX aponta pra um
  /// arquivo no Mac: vira download em vez de abrir o navegador.
  static String? localPathFromLink(String url) {
    if (url.startsWith('file://')) {
      final uri = Uri.tryParse(url);
      if (uri == null) return null;
      try {
        return uri.toFilePath();
      } catch (_) {
        return null;
      }
    }
    // `//host/x` é URL protocol-relative, não caminho.
    if (url.startsWith('/') && !url.startsWith('//')) return url;
    return null;
  }

  static Future<void> _openLink(BuildContext context, String url) async {
    final messenger = ScaffoldMessenger.maybeOf(context);

    final localPath = localPathFromLink(url);
    if (localPath != null) {
      try {
        await context.read<FileDownloadViewModel>().download(localPath);
      } catch (_) {
        messenger?.showSnackBar(
          SnackBar(content: Text("Couldn't download $url")),
        );
      }
      return;
    }

    final uri = Uri.tryParse(url);
    if (uri == null) return;
    try {
      final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!ok) {
        messenger?.showSnackBar(SnackBar(content: Text("Couldn't open $url")));
      }
    } catch (_) {
      messenger?.showSnackBar(SnackBar(content: Text("Couldn't open $url")));
    }
  }
}

class _AgentMarkdownState extends State<AgentMarkdown> {
  String _selectedText = '';

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final typo = context.typo;
    final markdown = GptMarkdown(
      widget.data,
      style: typo.mono,
      onLinkTap: (url, _) => AgentMarkdown._openLink(context, url),
      // Inline `code` — subtle highlight, keeps the baseline.
      highlightBuilder: (context, text, style) => Text(
        text,
        style: typo.mono.copyWith(
          color: colors.highlight,
          backgroundColor: colors.codeBg,
        ),
      ),
      // Fenced ``` blocks — dark card + copy button.
      codeBuilder: (context, name, code, closed) =>
          _CodeBlock(language: name, code: code),
    );
    if (!widget.selectable) return markdown;
    // Read ChatQuoteScope from AgentMarkdown's own context (inside ChatPage),
    // NOT from the SelectionArea overlay's contextMenuBuilder ctx which may
    // sit above ChatQuoteScope in the widget tree.
    final quoteScope = ChatQuoteScope.maybeOf(context);
    return SelectionArea(
      onSelectionChanged: (content) {
        _selectedText = content?.plainText.trim() ?? '';
      },
      contextMenuBuilder: (ctx, selectableRegionState) {
        final items = [...selectableRegionState.contextMenuButtonItems];
        if (quoteScope != null && _selectedText.isNotEmpty) {
          final textToQuote = _selectedText;
          items.insert(
            0,
            ContextMenuButtonItem(
              label: 'Quote',
              onPressed: () {
                ContextMenuController.removeAny();
                selectableRegionState.clearSelection();
                quoteScope.onQuote(textToQuote);
              },
            ),
          );
        }
        return AdaptiveTextSelectionToolbar.buttonItems(
          anchors: selectableRegionState.contextMenuAnchors,
          buttonItems: items,
        );
      },
      child: markdown,
    );
  }
}

class _CodeBlock extends StatelessWidget {
  const _CodeBlock({required this.language, required this.code});

  final String language;
  final String code;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final typo = context.typo;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(
        color: colors.codeBg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 6, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    language.isEmpty ? 'code' : language,
                    style: TextStyle(
                      fontFamily: kMonoFamily,
                      fontSize: 10,
                      color: colors.muted,
                      letterSpacing: 0.3,
                    ),
                  ),
                ),
                CopyIconButton(
                  key: const Key('code-copy'),
                  text: code,
                  tooltip: 'Copy code',
                ),
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
            child: Text(
              code,
              style: typo.mono.copyWith(color: colors.text, height: 1.45),
            ),
          ),
        ],
      ),
    );
  }
}

class CopyIconButton extends StatefulWidget {
  const CopyIconButton({
    super.key,
    required this.text,
    required this.tooltip,
  });

  final String text;
  final String tooltip;

  @override
  State<CopyIconButton> createState() => _CopyIconButtonState();
}

class _CopyIconButtonState extends State<CopyIconButton> {
  bool _copied = false;
  Timer? _reset;

  @override
  void dispose() {
    _reset?.cancel();
    super.dispose();
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.text));
    if (!mounted) return;
    setState(() => _copied = true);
    _reset?.cancel();
    _reset = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return IconButton(
      padding: EdgeInsets.zero,
      visualDensity: VisualDensity.compact,
      iconSize: 15,
      splashRadius: 16,
      tooltip: widget.tooltip,
      onPressed: _copy,
      icon: Icon(
        _copied ? LucideIcons.check : LucideIcons.copy,
        color: _copied ? colors.success : colors.muted,
      ),
    );
  }
}
