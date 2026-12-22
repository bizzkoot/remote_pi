// Plan/73 — baixa um arquivo do Mac pro Downloads do telefone.
//
// Pedido (`file_request`) → chunks base64 (stop-and-wait, um `file_ack` por
// chunk) → `.part` em disco → sha256 → Downloads (MediaStore).
//
// Retomada: o `.part` sobrevive a reconexão/restart. Ao pedir de novo um
// arquivo que já tem `.part`, o `offset` é o tamanho dele — o Pi continua de
// lá. Frames `file_*` chegam pelo canal efêmero [IFileLink], nunca pelo stream
// de ServerMessage (que o sync_service persiste no Hive).

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app/data/files/downloads_channel.dart';
import 'package:app/data/transport/channel.dart';
import 'package:app/protocol/protocol.dart';
import 'package:app/ui/chat/states/file_download_state.dart';
import 'package:app/ui/core/viewmodel/viewmodel.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:path_provider/path_provider.dart' as path_provider;

class FileDownloadViewModel extends ViewModel<FileDownloadState> {
  FileDownloadViewModel(
    this._channel, {
    DownloadsChannel? downloads,
    PartDirProvider? partDir,
  }) : _downloads = downloads ?? DownloadsChannel(),
       _partDir = partDir ?? _defaultPartDir,
       super(const FileDownloadIdle());

  /// Canal online atual — `null` quando offline/reconectando.
  final IChannel? Function() _channel;
  final DownloadsChannel _downloads;
  final PartDirProvider _partDir;

  static Future<Directory> _defaultPartDir() =>
      path_provider.getApplicationSupportDirectory();

  // Um download por vez (decisão do plano: 1 in-flight por sessão).
  bool _busy = false;
  String? _requestId;
  String? _path;
  String _name = '';
  String _sha256 = '';
  String _mime = '';
  int _total = 0;
  int _received = 0;
  int _expectedSeq = 0;
  bool _retried = false;
  File? _partFile;
  RandomAccessFile? _raf;
  StreamSubscription<FileFrame>? _sub;
  Future<void> _chain = Future.value();
  String? _savedUri;

  /// `true` enquanto há download em voo (a UI usa p/ bloquear um 2º toque).
  bool get busy => _busy;

  /// URI do último arquivo salvo (pro botão "Abrir").
  String? get savedUri => _savedUri;

  Future<void> download(String path) async {
    if (_busy) return;
    _path = path;
    _name = baseNameOf(path);
    _mime = mimeForName(_name);
    _retried = false;
    _savedUri = null;
    final ch = _channel();
    if (ch == null) {
      emit(
        FileDownloadFailed(name: _name, message: 'Not connected to the Mac'),
      );
      return;
    }
    if (ch is! IFileLink) {
      emit(
        FileDownloadFailed(
          name: _name,
          message: 'Pi is outdated (no file support)',
        ),
      );
      return;
    }
    await _begin(ch);
  }

  Future<void> _begin(IChannel link, {bool fromScratch = false}) async {
    _busy = true;
    _expectedSeq = 0;
    _total = 0;
    try {
      final dir = Directory('${(await _partDir()).path}/dl');
      await dir.create(recursive: true);
      _partFile = File('${dir.path}/$_name.part');
      if (fromScratch && await _partFile!.exists()) {
        await _partFile!.delete();
      }
      _received = await _partFile!.exists() ? await _partFile!.length() : 0;
      await _raf?.close();
      _raf = await _partFile!.open(mode: FileMode.append);

      _requestId = 'fq-${DateTime.now().microsecondsSinceEpoch}';
      emit(FileDownloadRunning(name: _name, received: _received, total: 0));

      await _sub?.cancel();
      _sub = (link as IFileLink).fileFrames.listen((f) {
        _chain = _chain.then((_) => _onFrame(f)).catchError((_) {});
      });
      await link.send(
        FileRequest(id: _requestId!, path: _path!, offset: _received),
      );
    } catch (e) {
      _reset();
      emit(FileDownloadFailed(name: _name, message: 'Failed: $e'));
    }
  }

  Future<void> _onFrame(FileFrame f) async {
    final id = _requestId;
    if (id == null) return;
    switch (f) {
      case FileMeta():
        if (f.id != id) return;
        _total = f.size;
        _sha256 = f.sha256;
        // O Pi clampa o offset (arquivo menor) — alinha o `.part` ao que ele
        // realmente vai mandar.
        if (f.offset != _received) {
          await _raf!.truncate(f.offset);
          _received = f.offset;
        }
        emit(
          FileDownloadRunning(name: _name, received: _received, total: _total),
        );
      case FileChunk():
        if (f.id != id || f.seq != _expectedSeq) return;
        final bytes = base64Decode(f.data);
        await _raf!.writeFrom(bytes);
        _received += bytes.length;
        _expectedSeq += 1;
        emit(
          FileDownloadRunning(name: _name, received: _received, total: _total),
        );
        final ch = _channel();
        if (ch != null) {
          await ch.send(
            FileAck(id: 'ack-$_expectedSeq', targetId: id, seq: f.seq),
          );
        }
      case FileEnd():
        if (f.id != id) return;
        await _finish();
      case FileError():
        if (f.id != id) return;
        await _fail(_messageFor(f.reason));
    }
  }

  Future<void> _finish() async {
    await _raf?.close();
    _raf = null;
    final part = _partFile;
    if (part == null) return;

    final actual = await _sha256Of(part);
    if (_sha256.isNotEmpty && actual != _sha256) {
      if (!_retried) {
        // Uma retentativa do zero antes de desistir (arquivo mudou no Mac).
        _retried = true;
        final ch = _channel();
        if (ch != null && ch is IFileLink) {
          await _sub?.cancel();
          await _begin(ch, fromScratch: true);
          return;
        }
      }
      await _fail('File corrupted in transit (sha256)');
      return;
    }

    try {
      final uri = await _downloads.save(
        name: _name,
        mime: _mime,
        path: part.path,
      );
      if (uri == null) {
        await _fail("Couldn't save to Downloads");
        return;
      }
      _savedUri = uri;
      await part.delete().catchError((_) => part);
      _reset();
      emit(FileDownloadSaved(name: _name, uri: uri, mime: _mime));
    } catch (e) {
      await _fail("Couldn't save to Downloads: $e");
    }
  }

  Future<void> _fail(String message) async {
    final ch = _channel();
    final id = _requestId;
    if (ch != null && id != null) {
      try {
        await ch.send(FileCancel(id: 'fc-$_expectedSeq', targetId: id));
      } catch (_) {
        /* canal já caiu — nada a cancelar */
      }
    }
    _reset();
    emit(FileDownloadFailed(name: _name, message: message));
  }

  /// Cancela o download em voo. O `.part` fica (retomada no próximo toque).
  Future<void> cancel() async {
    if (!_busy) {
      if (state is! FileDownloadIdle) emit(const FileDownloadIdle());
      return;
    }
    final ch = _channel();
    final id = _requestId;
    if (ch != null && id != null) {
      try {
        await ch.send(FileCancel(id: 'fc-$_expectedSeq', targetId: id));
      } catch (_) {
        /* canal caiu */
      }
    }
    await _reset();
    emit(const FileDownloadIdle());
  }

  /// ACTION_VIEW no último arquivo salvo.
  Future<void> openSaved() async {
    final uri = _savedUri;
    if (uri == null) return;
    try {
      await _downloads.open(uri: uri, mime: _mime);
    } catch (e) {
      emit(
        FileDownloadFailed(
          name: _name,
          message: 'Could not open: ${e.toString().replaceFirst('PlatformException(open_failed, ', '').split(',').first}',
        ),
      );
    }
  }

  /// Fecha a linha de progresso/snackbar (volta pra idle).
  void dismiss() {
    if (!_busy && state is! FileDownloadIdle) emit(const FileDownloadIdle());
  }

  Future<void> _reset() async {
    _busy = false;
    _requestId = null;
    _expectedSeq = 0;
    await _sub?.cancel();
    _sub = null;
    try {
      await _raf?.close();
    } catch (_) {
      /* já fechado */
    }
    _raf = null;
  }

  @override
  void dispose() {
    _sub?.cancel();
    _raf?.close();
    super.dispose();
  }

  static String _messageFor(String reason) {
    return switch (reason) {
      'not_found' => 'File not found on the Mac',
      'outside_cwd' => 'Outside the project folder',
      'is_dir' => 'That is a folder, not a file',
      'too_large' => 'File too large (>1 GB)',
      'sha_mismatch' => 'File corrupted in transit',
      _ => 'Failed to read the file on the Mac',
    };
  }

  /// sha256 em streaming — nunca carrega o arquivo inteiro na memória.
  static Future<String> _sha256Of(File file) async {
    final completer = Completer<String>();
    final sink = crypto.sha256.startChunkedConversion(
      ChunkedConversionSink<crypto.Digest>.withCallback((digests) {
        completer.complete(digests.single.toString());
      }),
    );
    file.openRead().listen(
      sink.add,
      onError: completer.completeError,
      onDone: sink.close,
    );
    return completer.future;
  }
}
