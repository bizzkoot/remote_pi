import 'package:app/data/actions/actions_repository.dart' show ActionFailure;
import 'package:app/data/transport/epk_encoding.dart';
import 'package:app/pairing/storage.dart';
import 'package:app/protocol/protocol.dart' show RoomInfo;
import 'package:app/routing/adaptive.dart';
import 'package:app/ui/core/themes/themes.dart';
import 'package:app/ui/home/states/home_state.dart';
import 'package:app/ui/settings/settings_sheet.dart';
import 'package:app/ui/home/viewmodels/home_viewmodel.dart';
import 'package:app/ui/home/widgets/open_folder_sheet.dart';
import 'package:app/ui/home/widgets/widgets.dart';
import 'package:app/ui/update/widgets/update_banner.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

/// Plan-18 follow-up — iOS-style large title that collapses into a
/// compact bar when scrolled. Built with `SliverAppBar +
/// FlexibleSpaceBar`. Subtitle shows the first paired Mac + relay
/// status. Body is sectioned by pairing always (single peer also
/// gets the pairing header, per the mock).
class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final vm = context.watch<HomeViewModel>();
    final state = vm.state;

    // Plan/tablet — tell the adaptive shell whether Home has anything to
    // list. On a zero-state (no Pi paired / empty list) the shell drops
    // the two-pane split and shows this page full-width + centered. Done
    // post-frame so we never notify mid-build.
    final isZeroState = switch (state) {
      HomeLoading() => false,
      HomeNoPeer() => true,
      HomeList() => state.items(normalizeEpk: toStandardB64).isEmpty,
    };
    final shell = context.read<ShellLayout>();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      shell.setZeroState(isZeroState);
    });

    return Scaffold(
      backgroundColor: colors.bg,
      body: SafeArea(
        // Pull-to-refresh — hard reconnect to the relay (drops a half-dead
        // WS), re-subscribes presence/rooms and reloads the tiles.
        child: RefreshIndicator.adaptive(
          onRefresh: vm.refresh,
          backgroundColor: colors.surface,
          color: colors.accent,
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onHorizontalDragEnd: (details) {
              if (state is! HomeList) return;
              final vx = details.primaryVelocity ?? 0;
              if (vx.abs() < 200) return;
              final values = HomeFilter.values;
              final idx = values.indexOf(state.filter);
              if (vx < 0 && idx < values.length - 1) {
                vm.setFilter(values[idx + 1]);
              } else if (vx > 0 && idx > 0) {
                vm.setFilter(values[idx - 1]);
              }
            },
            child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              _buildLargeTitleBar(context, vm, state),
              // Plan 44 — Android-only update notice. Sits at the top of the
              // scroll content (below the title, above the list); shrinks to
              // zero height when there's nothing to announce, so it's invisible
              // on iOS and when no newer version exists.
              const SliverToBoxAdapter(child: UpdateBanner()),
              switch (state) {
                HomeLoading() => SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: CircularProgressIndicator(color: colors.accent),
                  ),
                ),
                HomeNoPeer() => const SliverFillRemaining(
                  hasScrollBody: false,
                  child: _EmptyState(),
                ),
                HomeList() => _buildListSlivers(context, vm, state),
              },
            ],
          ),
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Large title (iOS-style)
  // ---------------------------------------------------------------------------

  Widget _buildLargeTitleBar(
    BuildContext context,
    HomeViewModel vm,
    HomeState state,
  ) {
    final colors = context.colors;
    final subtitle = _subtitleFor(context, vm, state);
    const maxExpanded = 124.0;
    return SliverAppBar(
      backgroundColor: colors.bg,
      surfaceTintColor: colors.bg,
      elevation: 0,
      scrolledUnderElevation: 0,
      pinned: true,
      stretch: false,
      expandedHeight: maxExpanded,
      collapsedHeight: 56,
      toolbarHeight: 56,
      automaticallyImplyLeading: false,
      actions: [
        if (state is HomeList)
          IconButton(
            tooltip: 'Open folder',
            icon: Icon(LucideIcons.folderPlus, color: colors.muted2),
            onPressed: () => showOpenFolderSheet(context),
          ),
        IconButton(
          tooltip: 'Settings',
          icon: Icon(LucideIcons.settings, color: colors.muted2),
          // Tablet → bottom sheet (keeps the chat in context); phone →
          // full-screen push. See openSettings.
          onPressed: () => openSettings(context),
        ),
        const SizedBox(width: 4),
      ],
      // Title rendering happens entirely inside flexibleSpace so we
      // can cross-fade between the large form (expanded) and the
      // compact form (collapsed). Using `SliverAppBar.title` here
      // would overlay the compact title on top of the large one
      // while expanded — that was the "two app bars" bug.
      flexibleSpace: LayoutBuilder(
        builder: (ctx, constraints) {
          final maxH = constraints.maxHeight;
          const minH = 56.0;
          // t=1 → fully expanded; t=0 → fully collapsed.
          final t = ((maxH - minH) / (maxExpanded - minH)).clamp(0.0, 1.0);
          return Stack(
            fit: StackFit.expand,
            children: [
              Container(color: colors.bg),
              // Large title block — fades OUT as we collapse.
              Positioned(
                left: 20,
                right: 20,
                bottom: 8,
                child: IgnorePointer(
                  ignoring: t < 0.05,
                  child: Opacity(
                    opacity: t,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Remote Pi',
                          style: brandTextStyle(
                            fontSize: 32,
                            fontWeight: FontWeight.w700,
                            color: colors.text,
                            letterSpacing: -0.5,
                            height: 1.05,
                          ),
                        ),
                        const SizedBox(height: 6),
                        subtitle,
                      ],
                    ),
                  ),
                ),
              ),
              // Compact title — fades IN as we collapse.
              Positioned(
                left: 20,
                right: 64, // leave space for the actions icon
                top: 0,
                height: 56,
                child: IgnorePointer(
                  ignoring: t > 0.95,
                  child: Opacity(
                    opacity: 1 - t,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'Remote Pi',
                        style: brandTextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: colors.text,
                          letterSpacing: -0.2,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              // Bottom divider — only shows once collapsed.
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Opacity(
                  opacity: 1 - t,
                  child: Divider(color: colors.border, height: 1, thickness: 1),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  /// Subtitle line under "Remote Pi": ● Relay · [Connected|Awaiting pairing|Offline].
  /// Reflects the app→relay WS state (not per-Pi presence) so the
  /// user always knows whether the app itself is reachable.
  ///
  /// `HomeNoPeer` is the special case where no peer is paired yet —
  /// the WS is never opened (its URL embeds the destination peer's
  /// pubkey), so `isRelayConnected` is false but that doesn't mean
  /// the relay is down. Render a neutral "Awaiting pairing" instead
  /// of the alarming amber "Offline".
  Widget _subtitleFor(BuildContext context, HomeViewModel vm, HomeState state) {
    final colors = context.colors;
    final connected = vm.isRelayConnected;
    final awaitingPairing = state is HomeNoPeer;
    final Color dotColor;
    final String statusLabel;
    final Color statusColor;
    if (connected) {
      dotColor = colors.success;
      statusLabel = 'Connected';
      statusColor = colors.muted;
    } else if (awaitingPairing) {
      dotColor = colors.muted;
      statusLabel = 'Awaiting pairing';
      statusColor = colors.muted;
    } else {
      dotColor = colors.warning;
      statusLabel = 'Offline';
      statusColor = colors.warning;
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(shape: BoxShape.circle, color: dotColor),
        ),
        const SizedBox(width: 8),
        Text(
          'Relay',
          style: TextStyle(
            fontFamily: kMonoFamily,
            color: colors.text,
            fontSize: 13,
          ),
        ),
        const SizedBox(width: 6),
        Text(
          '·',
          style: TextStyle(
            fontFamily: kMonoFamily,
            color: colors.muted,
            fontSize: 13,
          ),
        ),
        const SizedBox(width: 6),
        Text(
          statusLabel,
          style: TextStyle(
            fontFamily: kMonoFamily,
            color: statusColor,
            fontSize: 13,
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // List body
  // ---------------------------------------------------------------------------

  Widget _buildListSlivers(
    BuildContext context,
    HomeViewModel vm,
    HomeList state,
  ) {
    final counts = vm.counts;
    // Globally empty (paired Pi, no rooms at all): keep the original lonely
    // state and DON'T show the tabs — there's nothing to filter.
    if (counts.all == 0) {
      return const SliverFillRemaining(
        hasScrollBody: false,
        child: _LonelyEmptyState(),
      );
    }

    // Plan-38 Fase 3 — presence filter at the top of the list. Pure view:
    // tapping a tab only swaps `state.filter` → `vm.visibleItems` re-derives.
    final tabs = SliverToBoxAdapter(
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragEnd: (details) {
          final vx = details.primaryVelocity ?? 0;
          if (vx.abs() < 200) return;
          final values = HomeFilter.values;
          final idx = values.indexOf(state.filter);
          if (vx < 0 && idx < values.length - 1) {
            vm.setFilter(values[idx + 1]);
          } else if (vx > 0 && idx > 0) {
            vm.setFilter(values[idx - 1]);
          }
        },
        child: HomeFilterTabs(
          filter: state.filter,
          counts: counts,
          onSelected: vm.setFilter,
        ),
      ),
    );

    final projects = vm.visibleProjects;
    if (projects.isEmpty) {
      // Items exist, but none match this tab → per-tab empty state beneath
      // the tabs (which stay visible so the user can switch back).
      return SliverMainAxisGroup(
        slivers: [
          tabs,
          SliverFillRemaining(
            hasScrollBody: false,
            child: HomeFilterEmptyState(filter: state.filter),
          ),
        ],
      );
    }

    // Build the per-peer groups over the VISIBLE projects: each group is
    // [header, project card, project card, …]. Plan-18 follow-up — always
    // include a header even when there's a single Mac, per the mock. A peer
    // with no visible session in this filter contributes no header (the
    // `lastEpk` cursor only advances on rows we actually render).
    final children = <Widget>[];
    String? lastEpk;
    for (final p in projects) {
      if (p.peer.remoteEpk != lastEpk) {
        children.add(PeerSectionHeader(peer: p.peer));
        lastEpk = p.peer.remoteEpk;
      }
      children.add(_buildProjectCard(context, vm, p));
    }
    return SliverMainAxisGroup(
      slivers: [
        tabs,
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(0, 0, 0, 24),
          sliver: SliverList(
            delegate: SliverChildBuilderDelegate(
              (ctx, i) => children[i],
              childCount: children.length,
            ),
          ),
        ),
      ],
    );
  }

  /// One project: a plain session tile when it has a single session (keeps
  /// tap-to-open + long-press where it always was), or a project card with
  /// nested session rows when the folder runs several sessions.
  Widget _buildProjectCard(
    BuildContext context,
    HomeViewModel vm,
    HomeProject project,
  ) {
    final colors = context.colors;
    final peer = project.peer;
    final isReconnecting = !vm.isRelayConnected;
    // Plan/tablet — highlight the open session, but only in the two-pane
    // layout (on phone the list is covered by the pushed chat, so a
    // persistent highlight would be meaningless).
    final selection = isWideLayout(context)
        ? context.watch<SessionSelection>()
        : null;
    bool isSelected(RoomInfo r) =>
        selection != null && selection.matches(peer.remoteEpk, r.roomId);

    if (project.sessions.length == 1) {
      final room = project.sessions.single;
      final it = HomeItem(peer: peer, room: room);
      final isLive = vm.isRoomLive(peer.remoteEpk, room.roomId);
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SessionTile(
            peer: peer,
            isLive: isLive,
            isReconnecting: isReconnecting,
            isWorking: vm.isRoomWorking(peer.remoteEpk, room.roomId),
            isSelected: isSelected(room),
            room: room,
            onOpen: () => _open(context, vm, peer, room),
            onLongPress: () =>
                _showSessionMenu(context, vm, it, isLive: isLive),
            onActivate: !isReconnecting && room.cwd != null
                ? () => _activate(context, vm, it)
                : null,
          ),
          Divider(color: colors.border, height: 1),
        ],
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ProjectCard(
          project: project,
          isLive: (r) => vm.isRoomLive(peer.remoteEpk, r.roomId),
          isReconnecting: isReconnecting,
          isWorking: (r) => vm.isRoomWorking(peer.remoteEpk, r.roomId),
          isSelected: isSelected,
          onOpen: (r) => _open(context, vm, peer, r),
          onLongPress: (r) {
            final it = HomeItem(peer: peer, room: r);
            _showSessionMenu(
              context,
              vm,
              it,
              isLive: vm.isRoomLive(peer.remoteEpk, r.roomId),
            );
          },
          onActivate: (r) => !isReconnecting && r.cwd != null
              ? () => _activate(context, vm, HomeItem(peer: peer, room: r))
              : null,
        ),
        Divider(color: colors.border, height: 1),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Long-press menu (preserved from prior plan-17 wiring)
  // ---------------------------------------------------------------------------

  void _showSessionMenu(
    BuildContext context,
    HomeViewModel vm,
    HomeItem it, {
    required bool isLive,
  }) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: context.colors.bg,
      builder: (sheetCtx) {
        final colors = sheetCtx.colors;
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: Icon(LucideIcons.pencil, color: colors.accent),
                title: Text(
                  'Rename session',
                  style: TextStyle(color: colors.text),
                ),
                onTap: () {
                  Navigator.of(sheetCtx).pop();
                  _promptRename(context, vm, it);
                },
              ),
              ListTile(
                leading: Icon(
                  LucideIcons.power,
                  color: !isLive || it.room.cwd == null
                      ? colors.muted
                      : colors.error,
                ),
                enabled: isLive && it.room.cwd != null,
                title: Text(
                  'Stop session',
                  style: TextStyle(
                    color: !isLive || it.room.cwd == null
                        ? colors.muted
                        : colors.error,
                  ),
                ),
                subtitle: Text(
                  it.room.cwd == null
                      ? 'Folder path unknown'
                      : !isLive
                          ? 'Session is offline — use Delete session below'
                          : 'Stop the daemon — stays in Offline with history intact',
                  style: TextStyle(color: colors.muted, fontSize: 11),
                ),
                onTap: !isLive || it.room.cwd == null
                    ? null
                    : () {
                        Navigator.of(sheetCtx).pop();
                        _confirmCloseSession(context, vm, it);
                      },
              ),
              Builder(builder: (_) {
                // Delete needs a live relay connection: it asks the Mac to
                // unregister the daemon owning this room (offline rooms
                // only; during a WS blip every room looks offline).
                final relayUp = vm.isRelayConnected;
                final canDelete = !isLive && relayUp;
                final subtitle = isLive
                    ? 'Only available when the room is offline'
                    : !relayUp
                        ? 'Reconnect to the relay to delete'
                        : 'Removes its local history and unregisters its daemon '
                              'on the Mac so it stays gone after reboot';
                return ListTile(
                  leading: Icon(
                    LucideIcons.trash2,
                    color: canDelete ? colors.error : colors.muted,
                  ),
                  enabled: canDelete,
                  title: Text(
                    'Delete session',
                    style: TextStyle(
                      color: canDelete ? colors.text : colors.muted,
                    ),
                  ),
                  subtitle: Text(
                    subtitle,
                    style: TextStyle(color: colors.muted, fontSize: 11),
                  ),
                  onTap: canDelete
                      ? () {
                          Navigator.of(sheetCtx).pop();
                          _confirmDelete(context, vm, it);
                        }
                      : null,
                );
              }),
            ],
          ),
        );
      },
    );
  }

  /// Terminal icon on an offline tile: ask the host to start the daemon for
  /// the same folder again. The room re-announces itself and the dot turns
  /// green — no navigation, same as the Open folder sheet.
  Future<void> _activate(
    BuildContext context,
    HomeViewModel vm,
    HomeItem it,
  ) async {
    final cwd = it.room.cwd;
    if (cwd == null) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(
      const SnackBar(content: Text('Starting session…')),
    );
    try {
      await vm.activateSession(cwd);
    } on ActionFailure catch (e) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text('Could not start session: ${e.message}')),
        );
    } catch (e) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text('Could not start session: $e')),
        );
    }
  }

  Future<void> _confirmCloseSession(
    BuildContext context,
    HomeViewModel vm,
    HomeItem it,
  ) async {
    final cwd = it.room.cwd;
    if (cwd == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dCtx) {
        final colors = dCtx.colors;
        return AlertDialog(
          backgroundColor: colors.bg,
          title: Text('Stop session?', style: TextStyle(color: colors.text)),
          content: Text(
            'Stops the daemon session for "$cwd" on this Mac. The project '
            'stays in Offline with its conversation history intact so you can '
            'restart it anytime.',
            style: TextStyle(color: colors.muted, fontSize: 12),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dCtx).pop(false),
              child: Text('Cancel', style: TextStyle(color: colors.muted)),
            ),
            TextButton(
              onPressed: () => Navigator.of(dCtx).pop(true),
              child: Text(
                'Stop session',
                style: TextStyle(color: colors.error),
              ),
            ),
          ],
        );
      },
    );
    if (ok != true) return;
    try {
      await vm.closeSession(cwd);
      // If more than one session exists for this folder, remove the closed one
      // locally so only 1 remains available in the list.
      final current = vm.state;
      if (current is HomeList) {
        final sameFolder = current.items().where(
          (item) =>
              item.peer.remoteEpk == it.peer.remoteEpk &&
              item.room.cwd == cwd,
        );
        if (sameFolder.length > 1) {
          // The daemon was already stopped by closeSession above — only
          // purge the stale duplicate tile locally.
          await vm.deleteRoom(
            it.peer.remoteEpk,
            it.room.roomId,
            cwd: cwd,
            unregisterDaemon: false,
          );
        }
      }
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Session stopped')),
      );
    } on ActionFailure catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not stop session: ${e.message}')),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not stop session: $e')),
      );
    }
  }

  Future<void> _promptRename(
    BuildContext context,
    HomeViewModel vm,
    HomeItem it,
  ) async {
    final controller = TextEditingController(text: it.room.name ?? '');
    final result = await showDialog<String?>(
      context: context,
      builder: (dCtx) {
        final colors = dCtx.colors;
        return AlertDialog(
          backgroundColor: colors.bg,
          title: Text('Rename session', style: TextStyle(color: colors.text)),
          content: TextField(
            controller: controller,
            autofocus: true,
            style: TextStyle(color: colors.text, fontFamily: kMonoFamily),
            decoration: InputDecoration(
              hintText: it.room.cwd ?? 'Session',
              hintStyle: TextStyle(color: colors.muted),
              enabledBorder: OutlineInputBorder(
                borderSide: BorderSide(color: colors.border),
              ),
              focusedBorder: OutlineInputBorder(
                borderSide: BorderSide(color: colors.accent),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dCtx).pop(null),
              child: Text('Cancel', style: TextStyle(color: colors.muted)),
            ),
            TextButton(
              onPressed: () => Navigator.of(dCtx).pop(controller.text.trim()),
              child: Text('Save', style: TextStyle(color: colors.accent)),
            ),
          ],
        );
      },
    );
    if (result == null) return;
    await vm.renameRoom(it.peer.remoteEpk, it.room.roomId, result);
  }

  Future<void> _confirmDelete(
    BuildContext context,
    HomeViewModel vm,
    HomeItem it,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dCtx) {
        final colors = dCtx.colors;
        return AlertDialog(
          backgroundColor: colors.bg,
          title: Text('Delete session?', style: TextStyle(color: colors.text)),
          content: Text(
            'Removes this session for good: stops + unregisters its daemon on '
            'the Mac (so it does not come back after reboot) and deletes its '
            'local chat history.',
            style: TextStyle(color: colors.muted, fontSize: 12),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dCtx).pop(false),
              child: Text('Cancel', style: TextStyle(color: colors.muted)),
            ),
            TextButton(
              onPressed: () => Navigator.of(dCtx).pop(true),
              child: Text('Delete', style: TextStyle(color: colors.error)),
            ),
          ],
        );
      },
    );
    if (ok != true) return;
    try {
      await vm.deleteRoom(
        it.peer.remoteEpk,
        it.room.roomId,
        cwd: it.room.cwd,
      );
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Session deleted')),
      );
    } on ActionFailure catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not delete session: ${e.message}')),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not delete session: $e')),
      );
    }
  }

  static Future<void> _open(
    BuildContext context,
    HomeViewModel vm,
    PeerRecord peer,
    RoomInfo room,
  ) async {
    // Sets prefs (selectedPeerEpk + room) + switchRoom so a fresh
    // ChatViewModel binds to this session.
    await vm.openSession(peer.remoteEpk, roomId: room.roomId);
    if (!context.mounted) return;
    final title = _titleFor(peer, room);
    // Plan/32g — the device (Mac) name we already know here. The Chat AppBar's
    // line 2 renders this immediately instead of flickering empty/room-title
    // until the PeerRecord loads async.
    final device = _deviceFor(peer);
    // Plan/32g — the live state of this tile (the green dot). Passed so the
    // Chat AppBar's status dot starts correct instead of flashing
    // "reconnecting" before the runtime is read.
    final online = vm.isRoomLive(peer.remoteEpk, room.roomId);
    // Mark the UI selection — drives the tablet detail pane AND the
    // highlighted tile. Set AFTER openSession so the detail's fresh
    // ChatViewModel reads the already-updated prefs.
    context.read<SessionSelection>().select(
      peer.remoteEpk,
      room.roomId,
      title,
      device,
      online,
    );
    // Phone: full-screen chat (root push → native back/swipe). Tablet:
    // the detail pane reacts to the selection above — no nav needed.
    if (!isWideLayout(context)) {
      context.push(
        '/chat',
        extra: {'title': title, 'device': device, 'online': online},
      );
    }
  }

  /// Plan/32g — the paired-device label for the Chat AppBar's line 2
  /// (nickname → sessionName → epk prefix). Mirrors [ChatPage]'s own peer
  /// resolution so there's no change when the PeerRecord finishes loading.
  static String _deviceFor(PeerRecord peer) =>
      (peer.nickname?.isNotEmpty ?? false)
      ? peer.nickname!
      : peer.sessionName.isNotEmpty
      ? peer.sessionName
      : peer.remoteEpk.substring(0, 8);

  /// Plan/24-fix-title: the peer/room label we already know here, so the
  /// Chat AppBar doesn't show '—' / 'Remote Pi' until the ChatViewModel
  /// loads the PeerRecord + the first room_meta_updated arrives. Prefers
  /// room.name (per-cwd title) → cwd tail → nickname → sessionName.
  static String _titleFor(PeerRecord peer, RoomInfo room) {
    final roomCwdTail = room.cwd
        ?.split('/')
        .where((s) => s.isNotEmpty)
        .lastOrNull;
    return (room.name?.isNotEmpty ?? false)
        ? room.name!
        : (roomCwdTail != null && roomCwdTail.isNotEmpty)
        ? roomCwdTail
        : (peer.nickname?.isNotEmpty ?? false)
        ? peer.nickname!
        : peer.sessionName.isNotEmpty
        ? peer.sessionName
        : peer.remoteEpk.substring(0, 8);
  }
}

/// Plan-17 follow-up — soft empty state for paired-but-no-rooms.
class _LonelyEmptyState extends StatelessWidget {
  const _LonelyEmptyState();

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: kMaxContentWidth),
        child: Opacity(
          opacity: 0.35,
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(LucideIcons.moon, color: colors.muted, size: 56),
                const SizedBox(height: 18),
                Text(
                  'Nothing here…',
                  style: TextStyle(
                    fontFamily: kMonoFamily,
                    color: colors.muted2,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'When a paired Pi opens a session, it shows up here.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: kMonoFamily,
                    color: colors.muted,
                    fontSize: 11,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: kMaxContentWidth),
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(LucideIcons.scanQrCode, color: colors.muted, size: 48),
              const SizedBox(height: 16),
              Text(
                'No pairings yet',
                style: TextStyle(color: colors.muted2, fontSize: 14),
              ),
              const SizedBox(height: 6),
              Text(
                'Scan a QR from your Mac to start.',
                style: TextStyle(color: colors.muted, fontSize: 12),
              ),
              const SizedBox(height: 24),
              FilledButton.icon(
                onPressed: () => context.push('/pair'),
                style: FilledButton.styleFrom(
                  backgroundColor: colors.accent,
                  foregroundColor: colors.onAccent,
                ),
                icon: const Icon(LucideIcons.scanQrCode, size: 18),
                label: const Text('Scan QR'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
