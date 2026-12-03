import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:songies/library/art_cache.dart';
import 'package:songies/watch/watch_covers.dart';

void main() {
  late Directory dir;
  late ArtCacheCovers covers;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('watch_covers');
    covers = ArtCacheCovers(ArtCache(dir));
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('a cover is a square the size of a watch', () async {
    final wide = img.Image(width: 720, height: 405);
    img.fill(wide, color: img.ColorRgb8(200, 30, 30));
    File('${dir.path}/a.jpg').writeAsBytesSync(img.encodeJpg(wide));
    expect(covers.has('a.jpg'), isTrue);
    final out = img.decodeJpg((await covers.jpeg('a.jpg'))!)!;
    expect((out.width, out.height), (ArtCacheCovers.side, ArtCacheCovers.side));
  });

  test('the noisiest cover still fits a message', () async {
    final random = Random(1);
    final noise = img.Image(width: 720, height: 720);
    for (final p in noise) {
      p.setRgb(random.nextInt(256), random.nextInt(256), random.nextInt(256));
    }
    File('${dir.path}/n.jpg').writeAsBytesSync(img.encodeJpg(noise));
    final out = (await covers.jpeg('n.jpg'))!;
    expect(out.length, lessThanOrEqualTo(ArtCacheCovers.maxBytes));
  });

  test('none for a missing or broken file', () async {
    expect(covers.has('no.jpg'), isFalse);
    expect(await covers.jpeg('no.jpg'), isNull);
    File('${dir.path}/b.jpg').writeAsStringSync('not a picture');
    expect(await covers.jpeg('b.jpg'), isNull);
  });
}
