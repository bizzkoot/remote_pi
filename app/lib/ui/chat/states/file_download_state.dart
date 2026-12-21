/// Plan/73 — estado do download de um arquivo do Mac (um por vez).
///
/// Transitório: não vai pro histórico, não persiste. Serve só pra UI (linha de
/// progresso no chat + snackbar com "Abrir").
sealed class FileDownloadState {
  const FileDownloadState();
}

/// Nada baixando e nada pra anunciar.
final class FileDownloadIdle extends FileDownloadState {
  const FileDownloadIdle();
}

/// Requisição enviada / recebendo chunks. [total] == 0 enquanto o `file_meta`
/// não chegou (tamanho ainda desconhecido).
final class FileDownloadRunning extends FileDownloadState {
  const FileDownloadRunning({
    required this.name,
    required this.received,
    required this.total,
  });

  final String name;
  final int received;
  final int total;

  double? get fraction => total > 0 ? (received / total).clamp(0.0, 1.0) : null;

  @override
  bool operator ==(Object other) =>
      other is FileDownloadRunning &&
      other.name == name &&
      other.received == received &&
      other.total == total;

  @override
  int get hashCode => Object.hash(name, received, total);
}

/// Gravado em Downloads.
final class FileDownloadSaved extends FileDownloadState {
  const FileDownloadSaved({
    required this.name,
    required this.uri,
    required this.mime,
  });

  final String name;
  final String uri;
  final String mime;

  @override
  bool operator ==(Object other) =>
      other is FileDownloadSaved &&
      other.name == name &&
      other.uri == uri &&
      other.mime == mime;

  @override
  int get hashCode => Object.hash(name, uri, mime);
}

/// Falhou. [message] é o que o usuário lê na UI.
final class FileDownloadFailed extends FileDownloadState {
  const FileDownloadFailed({required this.name, required this.message});

  final String name;
  final String message;

  @override
  bool operator ==(Object other) =>
      other is FileDownloadFailed &&
      other.name == name &&
      other.message == message;

  @override
  int get hashCode => Object.hash(name, message);
}
