// Plan/73 — download de arquivo do Mac: máquina de estados do viewmodel.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app/data/files/downloads_channel.dart';
import 'package:app/data/transport/channel.dart';
import 'package:app/protocol/protocol.dart';
import 'package:app/ui/chat/states/file_download_state.dart';
import 'package:app/ui/chat/viewmodels/file_download_viewmodel.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';

class _FakeChannel implements IChannel, IFileLink {
  final _files = StreamController<FileFrame>.broadcast();
  final sent = <ClientMessage>[];

  @override
  Stream<FileFrame> get fileFrames => _files.stream;

  @override
  Stream<ServerMessage> get serverMessages => const Stream.empty();

  @override
  Future<void> send(ClientMessage msg) async => sent.add(msg);

  @override
  Future<void> close() async {}

  void push(FileFrame f) => _files.add(f);

  Future<void> closeStream() => _files.close();
}

class _FakeDownloads implements DownloadsChannel {
  final saves = <Map<String, String>>[];
  String? openedUri;

  @override
  Future<String?> save({
    required String name,
    required String mime,
    required String path,
  }) async {
    saves.add({'name': name, 'mime': mime, 'path': path});
    return 'content://downloads/$name';
  }

  @override
  Future<void> open({required String uri, required String mime}) async {
    openedUri = uri;
  }
}

String _sha(List<int> bytes) => crypto.sha256.convert(bytes).toString();

void main() {
  late Directory tmp;
  late _FakeChannel ch;
  late _FakeDownloads downloads;
  late FileDownloadViewModel vm;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('rp-dl-test');
    ch = _FakeChannel();
    downloads = _FakeDownloads();
    vm = FileDownloadViewModel(
      () => ch,
      downloads: downloads,
      partDir: () async => tmp,
    );
  });

  tearDown(() async {
    vm.dispose();
    await ch.closeStream();
    await tmp.delete(recursive: true);
  });

  /// Deixa o I/O assíncrono do `.part` e o encadeamento de frames assentarem.
  Future<void> settle() async {
    for (var i = 0; i < 10; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  test('happy path: request → meta → chunks → ack → end → salvo', () async {
    final body = List<int>.generate(600, (i) => i % 251);
    final name = 'app-debug.apk';
    await vm.download('/Users/me/proj/app-debug.apk');
    await settle();

    final req = ch.sent.whereType<FileRequest>().single;
    expect(req.path, '/Users/me/proj/app-debug.apk');
    expect(req.offset, 0);

    ch.push(
      FileMeta(
        id: req.id,
        name: name,
        size: body.length,
        sha256: _sha(body),
        chunkBytes: 300,
        offset: 0,
      ),
    );
    await settle();

    // 2 chunks de 300 bytes; cada um precisa de um ack antes do próximo.
    ch.push(
      FileChunk(id: req.id, seq: 0, data: base64Encode(body.sublist(0, 300))),
    );
    await settle();
    expect(ch.sent.whereType<FileAck>().map((a) => a.seq), [0]);

    ch.push(
      FileChunk(id: req.id, seq: 1, data: base64Encode(body.sublist(300))),
    );
    await settle();
    expect(ch.sent.whereType<FileAck>().map((a) => a.seq), [0, 1]);

    ch.push(FileEnd(id: req.id, seq: 1, sha256: _sha(body)));
    await settle();

    expect(vm.state, isA<FileDownloadSaved>());
    final saved = vm.state as FileDownloadSaved;
    expect(saved.name, name);
    expect(saved.mime, 'application/vnd.android.package-archive');
    expect(downloads.saves.single['name'], name);
    expect(File(downloads.saves.single['path']!).existsSync(), isFalse);
  });

  test('retomada: .part existente vira offset no file_request', () async {
    final dlDir = Directory('${tmp.path}/dl')..createSync(recursive: true);
    File('${dlDir.path}/big.apk.part').writeAsBytesSync(List.filled(120, 7));

    await vm.download('/Users/me/proj/big.apk');
    await settle();

    final req = ch.sent.whereType<FileRequest>().single;
    expect(req.offset, 120);
  });

  test('sha mismatch → retenta do zero; segunda falha → estado failed', () async {
    final body = List<int>.generate(300, (i) => i % 256);
    await vm.download('/Users/me/proj/x.bin');
    await settle();
    final req = ch.sent.whereType<FileRequest>().single;

    ch.push(
      FileMeta(
        id: req.id,
        name: 'x.bin',
        size: body.length,
        sha256: 'deadbeef',
        chunkBytes: 300,
        offset: 0,
      ),
    );
    await settle();
    ch.push(FileChunk(id: req.id, seq: 0, data: base64Encode(body)));
    await settle();
    ch.push(FileEnd(id: req.id, seq: 0, sha256: 'deadbeef'));
    await settle();

    // Retentativa do zero = segundo file_request com offset 0.
    final requests = ch.sent.whereType<FileRequest>().toList();
    expect(requests, hasLength(2));
    expect(requests.last.offset, 0);

    // Segunda tentativa também com sha errado → failed.
    final id2 = requests.last.id;
    ch.push(
      FileMeta(
        id: id2,
        name: 'x.bin',
        size: body.length,
        sha256: 'deadbeef',
        chunkBytes: 300,
        offset: 0,
      ),
    );
    await settle();
    ch.push(FileChunk(id: id2, seq: 0, data: base64Encode(body)));
    await settle();
    ch.push(FileEnd(id: id2, seq: 0, sha256: 'deadbeef'));
    await settle();

    expect(vm.state, isA<FileDownloadFailed>());
    expect((vm.state as FileDownloadFailed).message, contains('corrupted'));
  });

  test('file_error vira estado failed com motivo legível', () async {
    await vm.download('/Users/me/proj/nope.bin');
    await settle();
    final req = ch.sent.whereType<FileRequest>().single;

    ch.push(FileError(id: req.id, reason: 'outside_cwd'));
    await settle();

    expect(vm.state, isA<FileDownloadFailed>());
    expect(
      (vm.state as FileDownloadFailed).message,
      contains('Outside the project folder'),
    );
  });

  test('offline (sem canal) → failed imediato', () async {
    final offline = FileDownloadViewModel(
      () => null,
      downloads: downloads,
      partDir: () async => tmp,
    );
    await offline.download('/Users/me/proj/x.bin');
    expect(offline.state, isA<FileDownloadFailed>());
    offline.dispose();
  });

  test('cancel envia file_cancel e volta pra idle', () async {
    await vm.download('/Users/me/proj/y.bin');
    await settle();
    final req = ch.sent.whereType<FileRequest>().single;

    await vm.cancel();
    await settle();

    expect(ch.sent.whereType<FileCancel>().single.targetId, req.id);
    expect(vm.state, isA<FileDownloadIdle>());
  });
}
