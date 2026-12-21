import 'package:app/ui/chat/states/file_download_state.dart';
import 'package:app/ui/chat/viewmodels/file_download_viewmodel.dart';
import 'package:app/ui/core/themes/themes.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

/// Plan/73 — linha de progresso do download de um arquivo do Mac.
///
/// Fica entre o topo do chat e a lista de mensagens: mostra nome + %/MB
/// enquanto baixa, um botão **Abrir** quando salva em Downloads, ou o motivo
/// da falha. Estado 100% transitório (não vai pro histórico).
class DownloadBanner extends StatelessWidget {
  const DownloadBanner({super.key});

  @override
  Widget build(BuildContext context) {
    // Nullable lookup: telas/testes que montam o chat sem o provider do
    // plano 73 simplesmente não mostram a linha (idle).
    final vm = context.watch<FileDownloadViewModel?>();
    if (vm == null) return const SizedBox.shrink();
    final state = vm.state;
    if (state is FileDownloadIdle) return const SizedBox.shrink();

    final colors = context.colors;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(bottom: BorderSide(color: colors.border)),
      ),
      child: switch (state) {
        FileDownloadIdle() => const SizedBox.shrink(),
        FileDownloadRunning() => _RunningRow(state: state),
        FileDownloadSaved() => _SavedRow(state: state),
        FileDownloadFailed() => _FailedRow(state: state),
      },
    );
  }
}

String _mb(int bytes) => (bytes / (1024 * 1024)).toStringAsFixed(1);

class _RunningRow extends StatelessWidget {
  const _RunningRow({required this.state});
  final FileDownloadRunning state;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final typo = context.typo;
    final pct = state.fraction == null
        ? null
        : '${(state.fraction! * 100).round()}%';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(LucideIcons.download, size: 14, color: colors.accent),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                state.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: typo.mono.copyWith(fontSize: 12, color: colors.text),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              pct == null
                  ? 'pedindo…'
                  : '$pct · ${_mb(state.received)}/${_mb(state.total)} MB',
              style: typo.mono.copyWith(fontSize: 11, color: colors.muted),
            ),
            _IconButton(
              icon: LucideIcons.x,
              tooltip: 'Cancelar',
              onTap: context.read<FileDownloadViewModel>().cancel,
            ),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(2),
          child: LinearProgressIndicator(
            value: state.fraction,
            minHeight: 3,
            backgroundColor: colors.border,
            valueColor: AlwaysStoppedAnimation<Color>(colors.accent),
          ),
        ),
      ],
    );
  }
}

class _SavedRow extends StatelessWidget {
  const _SavedRow({required this.state});
  final FileDownloadSaved state;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final typo = context.typo;
    final vm = context.read<FileDownloadViewModel>();
    return Row(
      children: [
        Icon(LucideIcons.check, size: 14, color: colors.success),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            '${state.name} salvo em Downloads',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: typo.mono.copyWith(fontSize: 12, color: colors.text),
          ),
        ),
        TextButton(
          onPressed: vm.openSaved,
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            minimumSize: const Size(0, 28),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: Text(
            'Abrir',
            style: typo.mono.copyWith(
              fontSize: 12,
              color: colors.accent,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        _IconButton(
          icon: LucideIcons.x,
          tooltip: 'Fechar',
          onTap: vm.dismiss,
        ),
      ],
    );
  }
}

class _FailedRow extends StatelessWidget {
  const _FailedRow({required this.state});
  final FileDownloadFailed state;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final typo = context.typo;
    final vm = context.read<FileDownloadViewModel>();
    return Row(
      children: [
        Icon(LucideIcons.circleAlert, size: 14, color: colors.error),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            '${state.name}: ${state.message}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: typo.mono.copyWith(fontSize: 12, color: colors.error),
          ),
        ),
        _IconButton(
          icon: LucideIcons.x,
          tooltip: 'Fechar',
          onTap: vm.dismiss,
        ),
      ],
    );
  }
}

class _IconButton extends StatelessWidget {
  const _IconButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(4),
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Icon(icon, size: 14, color: colors.muted),
        ),
      ),
    );
  }
}
