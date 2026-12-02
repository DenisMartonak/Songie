import 'dart:async';

import 'package:flutter/services.dart';

import '../core/log.dart';

/// A message from a watch: which one ([node]) and its JSON text.
typedef WatchMessage = ({String node, String text});

/// Carries messages between this phone and the watches running Songies.
abstract class WatchLink {
  Stream<WatchMessage> get messages;

  /// Sends [text] to [node]; a watch out of reach just misses it.
  Future<void> send(String node, String text);
}

/// [WatchLink] over Wear OS's Data Layer (WatchPlugin.kt).
class AndroidWatchLink implements WatchLink {
  AndroidWatchLink({
    this._method = const MethodChannel('songies/watch'),
    this._events = const EventChannel('songies/watch/events'),
  });

  final MethodChannel _method;
  final EventChannel _events;

  @override
  late final Stream<WatchMessage> messages = _events
      .receiveBroadcastStream()
      .map((e) {
        final m = e as Map<Object?, Object?>;
        return (node: m['node']! as String, text: m['text']! as String);
      });

  @override
  Future<void> send(String node, String text) async {
    try {
      await _method.invokeMethod<void>('send', {'node': node, 'text': text});
    } on Exception catch (e) {
      AppLog.i('watch: not sent ($e)');
    }
  }
}
