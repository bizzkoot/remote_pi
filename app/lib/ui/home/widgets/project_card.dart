import 'package:app/protocol/protocol.dart';
import 'package:app/ui/core/themes/themes.dart';
import 'package:app/ui/home/states/home_state.dart';
import 'package:app/ui/home/widgets/session_tile.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// Home card for a project with MORE than one session (same cwd under one
/// peer). Header shows the project name + session count + collapse chevron;
/// nested rows show each session with its own presence dot / working state.
/// Expanded by default when there are ≤2 sessions, collapsed otherwise.
class ProjectCard extends StatefulWidget {
  final HomeProject project;
  final bool Function(RoomInfo room) isLive;
  final bool isReconnecting;
  final bool Function(RoomInfo room) isWorking;
  final bool Function(RoomInfo room) isSelected;
  final void Function(RoomInfo room) onOpen;
  final void Function(RoomInfo room) onLongPress;

  /// Non-null callback for offline sessions: terminal icon to start the
  /// session again. Returns null to hide the icon for that room.
  final VoidCallback? Function(RoomInfo room) onActivate;

  const ProjectCard({
    super.key,
    required this.project,
    required this.isLive,
    required this.isReconnecting,
    required this.isWorking,
    required this.isSelected,
    required this.onOpen,
    required this.onLongPress,
    required this.onActivate,
  });

  @override
  State<ProjectCard> createState() => _ProjectCardState();
}

class _ProjectCardState extends State<ProjectCard> {
  late bool _expanded =
      widget.project.sessions.length <= 2;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final p = widget.project;
    final sessions = p.sessions;
    final anyWorking = sessions.any(widget.isWorking);
    final anyLive = sessions.any(widget.isLive);
    return Material(
      color: colors.bg,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            key: const Key('project-header'),
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
              child: Row(
                children: [
                  _ProjectAvatar(name: p.displayName),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          p.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: colors.text,
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '${sessions.length} sessions',
                          style: TextStyle(
                            color: colors.muted,
                            fontSize: 12,
                            fontFamily: kMonoFamily,
                          ),
                        ),
                      ],
                    ),
                  ),
                  PresenceDot(
                    isLive: anyLive,
                    isReconnecting: widget.isReconnecting,
                    isWorking: anyWorking,
                  ),
                  const SizedBox(width: 6),
                  Icon(
                    _expanded
                        ? LucideIcons.chevronUp
                        : LucideIcons.chevronDown,
                    size: 16,
                    color: colors.muted,
                  ),
                ],
              ),
            ),
          ),
          if (_expanded)
            for (final room in sessions) ...[
              Divider(color: colors.border, height: 1, indent: 72),
              _SessionRow(
                room: room,
                label: _rowLabel(room, sessions),
                isLive: widget.isLive(room),
                isReconnecting: widget.isReconnecting,
                isWorking: widget.isWorking(room),
                isSelected: widget.isSelected(room),
                onOpen: () => widget.onOpen(room),
                onLongPress: () => widget.onLongPress(room),
                onActivate: widget.onActivate(room),
              ),
            ],
        ],
      ),
    );
  }

  /// Disambiguate sessions that share a label (e.g. two renamed rooms) with a
  /// short roomId suffix.
  static String _rowLabel(RoomInfo room, List<RoomInfo> all) {
    final base = HomeProject.sessionLabel(room);
    final dupes = all.where((r) => HomeProject.sessionLabel(r) == base).length;
    return dupes > 1 ? '$base · ${room.roomId}' : base;
  }
}

class _SessionRow extends StatelessWidget {
  final RoomInfo room;
  final String label;
  final bool isLive;
  final bool isReconnecting;
  final bool isWorking;
  final bool isSelected;
  final VoidCallback onOpen;
  final VoidCallback onLongPress;
  final VoidCallback? onActivate;

  const _SessionRow({
    required this.room,
    required this.label,
    required this.isLive,
    required this.isReconnecting,
    required this.isWorking,
    required this.isSelected,
    required this.onOpen,
    required this.onLongPress,
    required this.onActivate,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Material(
      color: isSelected ? colors.accent.withValues(alpha: 0.06) : colors.bg,
      child: InkWell(
        onTap: onOpen,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(72, 10, 18, 10),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: colors.text,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              if (onActivate != null)
                IconButton(
                  tooltip: 'Activate session',
                  onPressed: onActivate,
                  padding: EdgeInsets.zero,
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints(
                    minWidth: 36,
                    minHeight: 36,
                  ),
                  iconSize: 16,
                  icon: Icon(LucideIcons.terminal, color: colors.accent),
                ),
              PresenceDot(
                isLive: isLive,
                isReconnecting: isReconnecting,
                isWorking: isWorking,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProjectAvatar extends StatelessWidget {
  final String name;
  const _ProjectAvatar({required this.name});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final trimmed = name.trim();
    final initial = trimmed.isEmpty ? '?' : trimmed.characters.first.toUpperCase();
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: colors.surface,
        border: Border.all(color: colors.border),
      ),
      alignment: Alignment.center,
      child: Text(
        initial,
        style: TextStyle(
          color: colors.accent,
          fontFamily: kMonoFamily,
          fontSize: 16,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
