// Plan/73 — grava o arquivo baixado em Downloads e abre depois.
//
// A ponte nativa (MainActivity.kt) usa MediaStore.Downloads + ACTION_VIEW.
// minSdk 34 ⇒ nenhuma permissão de storage é necessária.

import 'dart:io';

import 'package:flutter/services.dart';

class DownloadsChannel {
  static const MethodChannel _ch = MethodChannel('remote_pi/downloads');

  /// Copia `path` pro Downloads do sistema e devolve o content:// URI.
  Future<String?> save({
    required String name,
    required String mime,
    required String path,
  }) {
    return _ch.invokeMethod<String>('save', {
      'name': name,
      'mime': mime,
      'path': path,
    });
  }

  /// ACTION_VIEW no URI salvo (instala o APK / abre no app padrão).
  Future<void> open({required String uri, required String mime}) {
    return _ch.invokeMethod<void>('open', {'uri': uri, 'mime': mime});
  }
}

/// MIME por extensão — o suficiente pros tipos que o usuário baixa de um Mac.
String mimeForName(String name) {
  final dot = name.lastIndexOf('.');
  final ext = dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
  return switch (ext) {
    'apk' => 'application/vnd.android.package-archive',
    'pdf' => 'application/pdf',
    'png' => 'image/png',
    'jpg' || 'jpeg' => 'image/jpeg',
    'gif' => 'image/gif',
    'webp' => 'image/webp',
    'txt' || 'log' || 'md' => 'text/plain',
    'json' => 'application/json',
    'zip' => 'application/zip',
    'gz' || 'tgz' => 'application/gzip',
    'mp4' => 'video/mp4',
    'mp3' => 'audio/mpeg',
    _ => 'application/octet-stream',
  };
}

/// Último segmento de um caminho POSIX.
String baseNameOf(String path) {
  final clean = path.split('?').first;
  final parts = clean.split('/');
  for (var i = parts.length - 1; i >= 0; i--) {
    if (parts[i].isNotEmpty) return parts[i];
  }
  return 'arquivo';
}

/// Diretório de trabalho do `.part` (injetável nos testes).
typedef PartDirProvider = Future<Directory> Function();
