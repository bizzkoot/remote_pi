// Plan/73 — frames `file_*` saem pelo canal efêmero [IFileLink] e NUNCA
// aparecem em `serverMessages` (que o sync_service persiste no Hive).

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:app/data/transport/channel.dart';
import 'package:app/data/transport/peer_channel.dart';
import 'package:app/pairing/pair_request_flow.dart';
import 'package:app/protocol/protocol.dart';
import 'package:flutter_test/flutter_test.dart';

/// Transporte de mentira: bufferiza os frames que o teste empurrar.
class _FakeTransport implements PeerTransport {
  final _buffer = <Uint8List>[];
  final _waiting = <Completer<Uint8List>>[];

  void push(Map<String, dynamic> json) {
    final bytes = Uint8List.fromList(utf8.encode(jsonEncode(json)));
    if (_waiting.isNotEmpty) {
      _waiting.removeAt(0).complete(bytes);
    } else {
      _buffer.add(bytes);
    }
  }

  @override
  Future<void> send(Uint8List data) async {}

  @override
  Future<Uint8List> receive() {
    if (_buffer.isNotEmpty) return Future.value(_buffer.removeAt(0));
    final c = Completer<Uint8List>();
    _waiting.add(c);
    return c.future;
  }

  @override
  Future<void> close() async {}
}

void main() {
  test('file_chunk vai pro fileFrames e não pro serverMessages', () async {
    final t = _FakeTransport();
    final ch = PlainPeerChannel(transport: t);

    final files = <FileFrame>[];
    final messages = <ServerMessage>[];
    final fileSub = ch.fileFrames.listen(files.add);
    final msgSub = ch.serverMessages.listen(messages.add);

    t.push({'type': 'file_chunk', 'id': 'fq-1', 'seq': 0, 'data': 'AAAA'});
    t.push({
      'type': 'file_meta',
      'id': 'fq-1',
      'name': 'app.apk',
      'size': 10,
      'sha256': 'abc',
      'chunk_bytes': 1572864,
      'offset': 0,
    });
    // Um ServerMessage normal continua chegando no stream de sempre.
    t.push({'type': 'pong', 'in_reply_to': 'p-1'});

    await pumpEventQueue(times: 10);

    expect(files, hasLength(2));
    expect(files.first, isA<FileChunk>());
    expect(files.last, isA<FileMeta>());
    expect(messages.whereType<Pong>(), hasLength(1));
    expect(
      messages.where((m) => m.toString().contains('file_')),
      isEmpty,
      reason: 'nenhum frame de arquivo pode vazar pro caminho persistido',
    );

    await fileSub.cancel();
    await msgSub.cancel();
    await ch.close();
  });

  test('canal expõe IFileLink', () {
    final ch = PlainPeerChannel(transport: _FakeTransport());
    expect(ch, isA<IFileLink>());
  });
}
