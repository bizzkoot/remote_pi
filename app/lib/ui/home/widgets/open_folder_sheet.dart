import 'package:app/config/dependencies.dart';
import 'package:app/data/sync/sync_service.dart';
import 'package:app/protocol/protocol.dart';
import 'package:app/ui/core/themes/themes.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// Opens the minimal "Open folder" bottom sheet to browse allowed host roots
/// and start a new session in a selected directory.
Future<void> showOpenFolderSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: context.colors.bg,
    builder: (_) => const OpenFolderSheet(),
  );
}

class OpenFolderSheet extends StatefulWidget {
  const OpenFolderSheet({super.key});

  @override
  State<OpenFolderSheet> createState() => _OpenFolderSheetState();
}

class _OpenFolderSheetState extends State<OpenFolderSheet> {
  final List<String?> _history = [null];
  List<FolderEntry> _entries = const [];
  bool _loading = true;
  bool _opening = false;
  String? _error;

  String? get _currentPath => _history.last;

  @override
  void initState() {
    super.initState();
    _loadPath(null);
  }

  Future<void> _loadPath(String? path) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final sync = injector.get<SyncService>();
      final res = await sync.listFolders(path: path);
      if (!mounted) return;
      setState(() {
        _entries = res.entries;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  void _drillDown(FolderEntry entry) {
    _history.add(entry.path);
    _loadPath(entry.path);
  }

  void _goBack() {
    if (_history.length <= 1) return;
    _history.removeLast();
    _loadPath(_currentPath);
  }

  Future<void> _openSession(String cwd) async {
    if (_opening) return;
    setState(() {
      _opening = true;
      _error = null;
    });
    try {
      final sync = injector.get<SyncService>();
      await sync.openFolderSession(cwd);
      if (!mounted) return;
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _opening = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final currentPath = _currentPath;
    final canGoBack = _history.length > 1;

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.72,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  if (canGoBack)
                    IconButton(
                      tooltip: 'Back',
                      onPressed: _loading || _opening ? null : _goBack,
                      icon: Icon(LucideIcons.arrowLeft, color: colors.text),
                    ),
                  Expanded(
                    child: Text(
                      currentPath ?? 'Open folder',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: currentPath == null ? null : kMonoFamily,
                        color: colors.text,
                        fontSize: currentPath == null ? 16 : 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: _opening
                        ? null
                        : () => Navigator.of(context).pop(),
                    icon: Icon(LucideIcons.x, color: colors.muted2),
                  ),
                ],
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  style: TextStyle(
                    fontFamily: kMonoFamily,
                    color: colors.error,
                    fontSize: 12,
                  ),
                ),
              ],
              const SizedBox(height: 8),
              Divider(color: colors.border, height: 1),
              Flexible(
                child: _loading
                    ? Padding(
                        padding: const EdgeInsets.all(24),
                        child: Center(
                          child: CircularProgressIndicator(
                            color: colors.accent,
                          ),
                        ),
                      )
                    : _entries.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          currentPath == null
                              ? 'Run /remote-pi allow-root <path> on the host.'
                              : 'No subfolders here.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontFamily: kMonoFamily,
                            color: colors.muted2,
                            fontSize: 12,
                            height: 1.4,
                          ),
                        ),
                      )
                    : ListView.separated(
                        shrinkWrap: true,
                        itemCount: _entries.length,
                        separatorBuilder: (_, _) =>
                            Divider(color: colors.border, height: 1),
                        itemBuilder: (ctx, i) {
                          final entry = _entries[i];
                          return ListTile(
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 4,
                            ),
                            leading: Icon(
                              LucideIcons.folder,
                              color: colors.accent,
                              size: 20,
                            ),
                            title: Text(
                              entry.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontFamily: kMonoFamily,
                                color: colors.text,
                                fontSize: 13,
                              ),
                            ),
                            trailing: TextButton(
                              onPressed: _opening
                                  ? null
                                  : () => _openSession(entry.path),
                              child: Text(
                                'Open session',
                                style: TextStyle(
                                  color: colors.accent,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                            onTap: _opening ? null : () => _drillDown(entry),
                          );
                        },
                      ),
              ),
              if (currentPath != null) ...[
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _opening ? null : () => _openSession(currentPath),
                  style: FilledButton.styleFrom(
                    backgroundColor: colors.accent,
                    foregroundColor: colors.onAccent,
                  ),
                  icon: _opening
                      ? SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: colors.onAccent,
                          ),
                        )
                      : const Icon(LucideIcons.folderOpen, size: 18),
                  label: Text(_opening ? 'Opening…' : 'Open session'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
