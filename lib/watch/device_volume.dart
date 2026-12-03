import 'package:flutter/services.dart';

import '../core/log.dart';

/// The phone's media volume: a [level] from 0 to [max].
typedef VolumeLevel = ({int level, int max});

/// The volume the phone's own buttons change (not the app's gain), for the
/// watch to turn.
abstract class DeviceVolume {
  /// Null when it can't be told.
  Future<VolumeLevel?> read();

  Future<void> set(int level);
}

/// [DeviceVolume] over WatchPlugin.kt.
class AndroidDeviceVolume implements DeviceVolume {
  AndroidDeviceVolume([this._method = const MethodChannel('songies/watch')]);

  final MethodChannel _method;

  @override
  Future<VolumeLevel?> read() async {
    try {
      final v = await _method.invokeListMethod<int>('volume');
      return v == null || v.length != 2 ? null : (level: v[0], max: v[1]);
    } on Exception catch (e) {
      AppLog.i('watch: volume not read ($e)');
      return null;
    }
  }

  @override
  Future<void> set(int level) async {
    try {
      await _method.invokeMethod<void>('setVolume', {'level': level});
    } on Exception catch (e) {
      AppLog.i('watch: volume not set ($e)');
    }
  }
}
