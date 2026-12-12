import 'dart:async';
import 'dart:io';

import '../player/audio_backend.dart';

/// Longer songs (mixes, albums in one video) are streamed, not fetched.
const int kMaxPreviewBytes = 15 * 1024 * 1024;

/// Copies a stream to [to]; false when it is too big, was [cancelled] or the
/// server refused. Asks for a piece at a time: YouTube slows requests for a
/// whole file down to about the speed it plays at.
Future<bool> fetchPreview(
  UrlSource source,
  File to, {
  bool Function()? cancelled,
  int pieceBytes = 4 * 1024 * 1024,
  int maxBytes = kMaxPreviewBytes,
  Duration timeout = const Duration(seconds: 15),
}) async {
  final client = HttpClient()..connectionTimeout = timeout;
  IOSink? sink;
  var whole = false;
  try {
    sink = to.openWrite();
    var at = 0;
    int? total;
    while (total == null || at < total) {
      if (cancelled?.call() ?? false) return false;
      final req = await client.getUrl(source.url);
      source.headers.forEach(req.headers.set);
      req.headers.set(
        HttpHeaders.rangeHeader,
        'bytes=$at-${at + pieceBytes - 1}',
      );
      final res = await req.close().timeout(timeout);
      final partial = res.statusCode == HttpStatus.partialContent;
      // A server that ignores ranges sends all of it, once.
      if (!partial && (res.statusCode != HttpStatus.ok || at > 0)) return false;
      total = partial
          ? int.tryParse(
              res.headers
                      .value(HttpHeaders.contentRangeHeader)
                      ?.split('/')
                      .last ??
                  '',
            )
          : res.contentLength;
      if (total == null || total <= 0 || total > maxBytes) return false;
      final before = at;
      await for (final bytes in res.timeout(timeout)) {
        if (cancelled?.call() ?? false) return false;
        sink.add(bytes);
        at += bytes.length;
      }
      if (at == before) return false;
    }
    await sink.flush();
    return whole = at == total;
  } finally {
    client.close(force: true);
    try {
      await sink?.close();
      if (!whole && to.existsSync()) to.deleteSync();
    } on FileSystemException {
      // The folder goes as a whole later.
    }
  }
}
