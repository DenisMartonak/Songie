import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:songies/player/audio_backend.dart';
import 'package:songies/recap/preview_fetcher.dart';

void main() {
  late HttpServer server;
  late Directory dir;
  late File to;
  final body = List<int>.generate(1000, (i) => i % 251);
  final ranges = <String?>[];
  var ignoresRanges = false;
  var status = 206;

  setUp(() async {
    ranges.clear();
    ignoresRanges = false;
    status = 206;
    dir = Directory.systemTemp.createTempSync('preview');
    to = File(p.join(dir.path, 'a'));
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      final range = req.headers.value('range');
      ranges.add(range);
      expect(req.headers.value('x-test'), 'yes');
      final res = req.response;
      if (ignoresRanges) {
        res
          ..contentLength = body.length
          ..add(body);
      } else {
        final m = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(range!)!;
        final from = int.parse(m[1]!);
        final to = int.parse(m[2]!).clamp(0, body.length - 1);
        res
          ..statusCode = status
          ..headers.set('content-range', 'bytes $from-$to/${body.length}')
          ..add(body.sublist(from, to + 1));
      }
      await res.close();
    });
  });
  tearDown(() async {
    await server.close(force: true);
    dir.deleteSync(recursive: true);
  });

  UrlSource source() => UrlSource(
    Uri.parse('http://127.0.0.1:${server.port}/a'),
    headers: const {'x-test': 'yes'},
  );

  test('copies a stream piece by piece', () async {
    expect(await fetchPreview(source(), to, pieceBytes: 400), isTrue);
    expect(to.readAsBytesSync(), body);
    expect(ranges, ['bytes=0-399', 'bytes=400-799', 'bytes=800-1199']);
  });

  test('takes the whole file from a server without ranges', () async {
    ignoresRanges = true;
    expect(await fetchPreview(source(), to, pieceBytes: 400), isTrue);
    expect(to.readAsBytesSync(), body);
    expect(ranges, hasLength(1));
  });

  test('leaves nothing behind when too big, refused or cancelled', () async {
    expect(await fetchPreview(source(), to, maxBytes: 999), isFalse);
    expect(to.existsSync(), isFalse);
    status = 403;
    expect(await fetchPreview(source(), to), isFalse);
    expect(to.existsSync(), isFalse);
    status = 206;
    expect(
      await fetchPreview(
        source(),
        to,
        pieceBytes: 400,
        cancelled: () => ranges.length > 3,
      ),
      isFalse,
    );
    expect(to.existsSync(), isFalse);
  });
}
