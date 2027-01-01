import 'dart:async';

import 'package:app/config/dependencies.dart';
import 'package:app/data/actions/actions_repository.dart' show ActionFailure;
import 'package:app/domain/session_state.dart' show AssistantMsg;
import 'package:app/protocol/protocol.dart';
import 'package:app/routing/adaptive.dart';
import 'package:app/ui/chat/quick_actions/viewmodels/quick_actions_viewmodel.dart';
import 'package:app/ui/chat/quick_actions/widgets/dismiss_on_session_change.dart';
import 'package:app/ui/chat/quick_actions/widgets/model_picker_sheet.dart';
import 'package:app/ui/chat/states/chat_state.dart';
import 'package:app/ui/chat/viewmodels/chat_viewmodel.dart';
import 'package:app/ui/settings/settings_sheet.dart';
import 'package:app/ui/core/themes/themes.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

/// Opens the slash-command picker. Commands are listed from the host Pi and
/// sent as a normal user message so the Pi-side expander/actions run and the
/// result streams back into the chat.
Future<void> showSlashCommandsSheet(BuildContext context) {
  final chat = context.read<ChatViewModel>();
  final selection = context.read<SessionSelection>();
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: context.colors.bg,
    barrierColor: Colors.black.withValues(alpha: 0.6),
    isScrollControlled: true,
    showDragHandle: false,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (ctx) => DismissOnSessionChange(
      selection: selection,
      child: ChangeNotifierProvider<QuickActionsViewModel>(
        create: (_) => injector.get<QuickActionsViewModel>(),
        child: SlashCommandsSheetBody(chat: chat),
      ),
    ),
  );
}

class SlashCommandsSheetBody extends StatefulWidget {
  final ChatViewModel chat;
  const SlashCommandsSheetBody({super.key, required this.chat});

  @override
  State<SlashCommandsSheetBody> createState() => _SlashCommandsSheetBodyState();
}

class _SlashCommandsSheetBodyState extends State<SlashCommandsSheetBody> {
  final _controller = TextEditingController(text: '/');
  final _focus = FocusNode();
  List<CommandInfo> _commands = const [];
  bool _loading = true;
  bool _sending = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onTextChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_load());
      _focus.requestFocus();
    });
  }

  void _onTextChanged() => setState(() {});

  @override
  void dispose() {
    _controller.removeListener(_onTextChanged);
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final commands = await context.read<QuickActionsViewModel>().loadCommands();
      if (!mounted) return;
      setState(() {
        _commands = commands;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e is ActionFailure ? e.message : e.toString();
        _loading = false;
      });
    }
  }

  List<CommandInfo> get _filtered {
    var raw = _controller.text.trim();
    if (raw.startsWith('/')) raw = raw.substring(1);
    final q = raw.split(RegExp(r'\s+')).first.toLowerCase();
    // Terminal-only commands sort last: they are listed (so the app is honest
    // about the host's catalogue) but cannot run from the phone.
    int rank(CommandInfo c) => c.terminalOnly ? 1 : 0;
    if (q.isEmpty) {
      return [..._commands]..sort((a, b) => rank(a).compareTo(rank(b)));
    }
    final matches = _commands
        .where(
          (c) =>
              c.name.toLowerCase().startsWith(q) ||
              c.name.toLowerCase().contains(q),
        )
        .toList();
    matches.sort((a, b) => rank(a).compareTo(rank(b)));
    return matches;
  }

  Future<void> _pick(CommandInfo command) async {
    // A command the host advertises as having a native app surface: use the
    // app's own picker instead of sending text the host cannot answer.
    if ((command.picker == 'model' && command.source == 'builtin') ||
        command.name == 'model-cost') {
      final vm = context.read<QuickActionsViewModel>();
      Navigator.of(context).pop();
      await showModelPickerSheet(context, vm: vm);
      return;
    }
    if (command.picker == 'thinking' && command.source == 'builtin') {
      final vm = context.read<QuickActionsViewModel>();
      final colors = context.colors;
      final current = vm.currentThinking;
      Navigator.of(context).pop();
      await showModalBottomSheet<void>(
        context: context,
        backgroundColor: colors.bg,
        barrierColor: Colors.black.withValues(alpha: 0.6),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
        ),
        builder: (sheetCtx) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                child: Row(
                  children: [
                    Icon(LucideIcons.brain, color: colors.accent, size: 18),
                    const SizedBox(width: 10),
                    Text(
                      'Thinking level',
                      style: TextStyle(
                        fontFamily: kMonoFamily,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: colors.text,
                      ),
                    ),
                  ],
                ),
              ),
              Divider(color: colors.border, height: 1),
              for (final level in ThinkingLevel.values)
                ListTile(
                  key: Key('thinking-level-${level.wire}'),
                  dense: true,
                  title: Text(
                    level.wire,
                    style: TextStyle(
                      fontFamily: kMonoFamily,
                      fontSize: 13,
                      color: level == current ? colors.accent : colors.text,
                      fontWeight: level == current
                          ? FontWeight.w600
                          : FontWeight.w400,
                    ),
                  ),
                  trailing: level == current
                      ? Icon(LucideIcons.check, size: 16, color: colors.accent)
                      : null,
                  onTap: () {
                    Navigator.of(sheetCtx).pop();
                    unawaited(vm.setThinking(level));
                  },
                ),
            ],
          ),
        ),
      );
      return;
    }
    if (command.name == 'resume' && command.source == 'builtin') {
      final vm = context.read<QuickActionsViewModel>();
      final colors = context.colors;
      final messenger = ScaffoldMessenger.of(context);
      final rootNav = Navigator.of(context);
      try {
        final sessions = await vm.loadSessions();
        if (!mounted) return;
        rootNav.pop();
        await showModalBottomSheet<void>(
          context: rootNav.context,
          backgroundColor: colors.bg,
          barrierColor: Colors.black.withValues(alpha: 0.6),
          isScrollControlled: true,
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
          ),
          builder: (sheetCtx) => SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(sheetCtx).size.height * 0.6,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                    child: Row(
                      children: [
                        Icon(LucideIcons.history, color: colors.accent, size: 18),
                        const SizedBox(width: 10),
                        Text(
                          'Resume session',
                          style: TextStyle(
                            fontFamily: kMonoFamily,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: colors.text,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Divider(color: colors.border, height: 1),
                  if (sessions.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        'No saved sessions found on this Mac.',
                        style: TextStyle(
                          fontFamily: kMonoFamily,
                          fontSize: 12,
                          color: colors.muted2,
                        ),
                      ),
                    )
                  else
                    Flexible(
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: sessions.length,
                        separatorBuilder: (_, _) =>
                            Divider(color: colors.border, height: 1),
                        itemBuilder: (_, i) {
                          final s = sessions[i];
                          return _ResumeSessionTile(
                            title: s.title,
                            subtitle: _formatSessionTimestamp(s.updatedAt),
                            onTap: () {
                              Navigator.of(sheetCtx).pop();
                              unawaited(
                                widget.chat.sendSlashCommand('/resume ${s.path}'),
                              );
                            },
                          );
                        },
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      } catch (e) {
        messenger.showSnackBar(
          SnackBar(content: Text('Could not list sessions: $e')),
        );
      }
      return;
    }
    if (command.name == 'fork' && command.source == 'builtin') {
      final colors = context.colors;
      final state = widget.chat.state;
      final entries = state is ChatReady
          ? state.messages
              .where((m) => m.id.isNotEmpty)
              .toList()
              .reversed
              .take(30)
              .toList()
          : const [];
      Navigator.of(context).pop();
      await showModalBottomSheet<void>(
        context: context,
        backgroundColor: colors.bg,
        barrierColor: Colors.black.withValues(alpha: 0.6),
        isScrollControlled: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
        ),
        builder: (sheetCtx) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(sheetCtx).size.height * 0.6,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                  child: Row(
                    children: [
                      Icon(LucideIcons.gitBranch, color: colors.accent, size: 18),
                      const SizedBox(width: 10),
                      Text(
                        'Fork from message',
                        style: TextStyle(
                          fontFamily: kMonoFamily,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: colors.text,
                        ),
                      ),
                    ],
                  ),
                ),
                Divider(color: colors.border, height: 1),
                if (entries.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      'No messages to fork from yet.',
                      style: TextStyle(
                        fontFamily: kMonoFamily,
                        fontSize: 12,
                        color: colors.muted2,
                      ),
                    ),
                  )
                else
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: entries.length,
                      separatorBuilder: (_, _) =>
                          Divider(color: colors.border, height: 1),
                      itemBuilder: (_, i) {
                        final msg = entries[i];
                        final isAssistant = msg is AssistantMsg;
                        final raw = isAssistant ? msg.text : msg.toString();
                        final preview = raw.replaceAll('\n', ' ').trim();
                        final label = preview.length > 80
                            ? '${preview.substring(0, 80)}…'
                            : preview;
                        return ListTile(
                          dense: true,
                          title: Text(
                            isAssistant ? 'Pi' : 'You',
                            style: TextStyle(
                              fontFamily: kMonoFamily,
                              fontSize: 11,
                              color: isAssistant ? colors.accent : colors.muted2,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          subtitle: Text(
                            label,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: kMonoFamily,
                              fontSize: 12,
                              color: colors.text,
                            ),
                          ),
                          onTap: () {
                            Navigator.of(sheetCtx).pop();
                            unawaited(widget.chat.sendSlashCommand('/fork ${msg.id}'));
                          },
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
      return;
    }
    if (command.picker == 'settings' && command.source == 'builtin') {
      Navigator.of(context).pop();
      openSettings(context);
      return;
    }
    if (command.picker == 'quit' && command.source == 'builtin') {
      Navigator.of(context).pop();
      if (context.mounted) {
        Navigator.of(context).maybePop();
      }
      return;
    }
    if (command.picker == 'copy' && command.source == 'builtin') {
      final messenger = ScaffoldMessenger.of(context);
      final state = widget.chat.state;
      final last = state is ChatReady
          ? state.messages.whereType<AssistantMsg>().lastOrNull
          : null;
      if (last == null || last.text.isEmpty) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Nothing to copy yet')),
        );
        return;
      }
      await Clipboard.setData(ClipboardData(text: last.text));
      if (!mounted) return;
      Navigator.of(context).pop();
      messenger.showSnackBar(const SnackBar(content: Text('Copied reply')));
      return;
    }

    // Every other command takes an argument (or none): prefill the composer so
    // the user can type the rest before running it.
    final text = '/${command.name} ';
    _controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _focus.requestFocus();
  }

  Future<void> _send() async {
    if (_sending) return;
    var text = _controller.text.trim();
    if (text.isEmpty) return;
    if (!text.startsWith('/')) text = '/$text';
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await widget.chat.sendSlashCommand(text);
      if (!mounted) return;
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = e is ActionFailure ? e.message : e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final mq = MediaQuery.of(context);
    final filtered = _filtered;
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(bottom: mq.viewInsets.bottom),
        child: SizedBox(
          height: mq.size.height * 0.55,
          child: Column(
            children: [
              const SizedBox(height: 10),
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: colors.border,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 8),
                child: Row(
                  children: [
                    Icon(LucideIcons.slash, color: colors.accent, size: 18),
                    const SizedBox(width: 8),
                    Text(
                      'Slash commands',
                      style: TextStyle(
                        fontFamily: kMonoFamily,
                        fontSize: 12,
                        color: colors.muted,
                        letterSpacing: 0.4,
                      ),
                    ),
                  ],
                ),
              ),
              Divider(color: colors.border, height: 1, thickness: 1),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        key: const Key('slash-sheet-input'),
                        controller: _controller,
                        focusNode: _focus,
                        enabled: !_sending,
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => _send(),
                        style: TextStyle(
                          fontFamily: kMonoFamily,
                          fontSize: 13,
                          color: colors.text,
                        ),
                        cursorColor: colors.accent,
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: 'Type a command…',
                          hintStyle: TextStyle(
                            fontFamily: kMonoFamily,
                            color: colors.muted,
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          filled: true,
                          fillColor: colors.inputFill,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide(color: colors.border),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide(color: colors.border),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide(color: colors.accent),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 38,
                      height: 38,
                      child: IconButton(
                        key: const Key('slash-sheet-send'),
                        padding: EdgeInsets.zero,
                        iconSize: 18,
                        tooltip: 'Run command',
                        onPressed: _sending ? null : _send,
                        icon: Icon(LucideIcons.send, color: colors.accent),
                      ),
                    ),
                  ],
                ),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      _error!,
                      style: TextStyle(
                        fontFamily: kMonoFamily,
                        fontSize: 11,
                        color: colors.error,
                      ),
                    ),
                  ),
                ),
              Expanded(
                child: _loading
                    ? Center(
                        child: CircularProgressIndicator(color: colors.accent),
                      )
                    : filtered.isEmpty
                    ? Center(
                        child: Text(
                          'No matching commands.',
                          style: TextStyle(
                            fontFamily: kMonoFamily,
                            fontSize: 12,
                            color: colors.muted2,
                          ),
                        ),
                      )
                    : ListView.separated(
                        itemCount: filtered.length,
                        separatorBuilder: (_, _) =>
                            Divider(color: colors.border, height: 1),
                        itemBuilder: (ctx, i) {
                          final command = filtered[i];
                          final disabled = command.terminalOnly;
                          final title = command.args == null
                              ? '/${command.name}'
                              : '/${command.name} ${command.args}';
                          return ListTile(
                            key: Key('slash-command-${command.name}'),
                            dense: true,
                            enabled: !disabled,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 20,
                              vertical: 2,
                            ),
                            title: Text(
                              title,
                              style: TextStyle(
                                fontFamily: kMonoFamily,
                                fontSize: 13,
                                color: disabled ? colors.muted2 : colors.text,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            subtitle: (command.description == null &&
                                    !disabled)
                                ? null
                                : Text(
                                    disabled
                                        ? '${command.description ?? ''} — Mac terminal only'
                                        : command.description!,
                                    style: TextStyle(
                                      fontFamily: kMonoFamily,
                                      fontSize: 11,
                                      color: colors.muted,
                                    ),
                                  ),
                            trailing: disabled
                                ? Icon(
                                    LucideIcons.laptop,
                                    size: 15,
                                    color: colors.muted2,
                                  )
                                : Icon(
                                    LucideIcons.cornerDownLeft,
                                    size: 15,
                                    color: colors.muted2,
                                  ),
                            onTap: (_sending || disabled)
                                ? null
                                : () => _pick(command),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _formatSessionTimestamp(int epochMs) {
  if (epochMs <= 0) return '';
  final dt = DateTime.fromMillisecondsSinceEpoch(epochMs).toLocal();
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(dt.year, dt.month, dt.day);
  final diffDays = today.difference(day).inDays;
  final hh = dt.hour.toString().padLeft(2, '0');
  final mm = dt.minute.toString().padLeft(2, '0');
  if (diffDays == 0) return 'Today · $hh:$mm';
  if (diffDays == 1) return 'Yesterday · $hh:$mm';
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  final mon = months[dt.month - 1];
  if (dt.year == now.year) return '$mon ${dt.day} · $hh:$mm';
  return '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')} · $hh:$mm';
}

class _ResumeSessionTile extends StatefulWidget {
  const _ResumeSessionTile({
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  State<_ResumeSessionTile> createState() => _ResumeSessionTileState();
}

class _ResumeSessionTileState extends State<_ResumeSessionTile> {
  final _scrollCtrl = ScrollController();
  bool _holding = false;

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _startScroll() {
    setState(() => _holding = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_holding || !_scrollCtrl.hasClients) return;
      final max = _scrollCtrl.position.maxScrollExtent;
      if (max <= 0) return;
      final ms = (max * 16).clamp(800, 6000).toInt();
      _scrollCtrl.animateTo(
        max,
        duration: Duration(milliseconds: ms),
        curve: Curves.linear,
      );
    });
  }

  void _stopScroll() {
    if (!_holding) return;
    setState(() => _holding = false);
    if (_scrollCtrl.hasClients && _scrollCtrl.offset > 0) {
      _scrollCtrl.animateTo(
        0,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final titleStyle = TextStyle(
      fontFamily: kMonoFamily,
      fontSize: 12,
      color: colors.text,
    );
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPressStart: (_) => _startScroll(),
      onLongPressEnd: (_) => _stopScroll(),
      onLongPressCancel: _stopScroll,
      child: ListTile(
        dense: true,
        title: _holding
            ? SingleChildScrollView(
                controller: _scrollCtrl,
                scrollDirection: Axis.horizontal,
                physics: const NeverScrollableScrollPhysics(),
                child: Text(widget.title, maxLines: 1, style: titleStyle),
              )
            : Text(
                widget.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: titleStyle,
              ),
        subtitle: Text(
          widget.subtitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontFamily: kMonoFamily,
            fontSize: 10,
            color: colors.muted,
          ),
        ),
        onTap: widget.onTap,
      ),
    );
  }
}
