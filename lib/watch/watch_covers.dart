import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../core/log.dart';
import '../library/art_cache.dart';

/// Song covers small enough for a message to the watch.
abstract class WatchCovers {
  /// Whether this device has the cover [ref] (a track's `artworkRef`).
  bool has(String ref);

  /// The cover as a square JPEG; null when there is none to be had.
  Future<Uint8List?> jpeg(String ref);
}

/// [WatchCovers] from the [ArtCache].
class ArtCacheCovers implements WatchCovers {
  ArtCacheCovers(this._cache);

  /// About a Galaxy Watch's screen; the cover is a dimmed background there.
  static const int side = 400;

  /// A message holds 100 kB, and base64 makes a third more of this.
  static const int maxBytes = 60000;

  final ArtCache _cache;

  @override
  bool has(String ref) => _cache.fileFor(ref).existsSync();

  @override
  Future<Uint8List?> jpeg(String ref) async {
    final path = _cache.fileFor(ref).path;
    try {
      return await Isolate.run(() => _shrink(path));
    } catch (e) {
      AppLog.i('watch: no cover $ref ($e)');
      return null;
    }
  }
}

Uint8List? _shrink(String path) {
  final image = img.decodeImage(File(path).readAsBytesSync());
  if (image == null) return null;
  for (var size = ArtCacheCovers.side; size >= 100; size ~/= 2) {
    final square = img.copyResizeCropSquare(
      image,
      size: size,
      interpolation: img.Interpolation.average,
    );
    for (final quality in const [75, 50, 30]) {
      final out = img.encodeJpg(square, quality: quality);
      if (out.length <= ArtCacheCovers.maxBytes) return out;
    }
  }
  return null;
}
