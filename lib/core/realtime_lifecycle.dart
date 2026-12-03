import 'dart:async';

import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:supabase_flutter/supabase_flutter.dart';

import 'log.dart';

/// The one connection all realtime channels share.
abstract class RealtimeSocket {
  /// Connects unless connected, and joins the channels again.
  Future<void> connect();

  Future<void> disconnect();
}

/// Keeps the realtime connection while the app is on screen or [busy]
/// (playing, or in a Listen together room), and closes it once the app has
/// been neither for [grace].
///
/// Supabase's own handling closes it as soon as Android puts the app in the
/// background, so a phone playing with its screen off was gone from the
/// other devices (SON-51). [connectSupabase] turns that off.
class RealtimeLifecycle {
  RealtimeLifecycle({
    required this._socket,
    required this._busy,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  /// Long enough to switch apps, or to pause the phone from another device
  /// and play on.
  static const Duration grace = Duration(minutes: 5);

  final RealtimeSocket _socket;
  final bool Function() _busy;
  final DateTime Function() _now;

  bool _background = false;

  /// What the socket was last asked to be.
  bool _on = true;
  Timer? _idle;
  DateTime? _idleSince;
  Future<void> _tail = Future<void>.value();

  void onLifecycle(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        _background = false;
        // Android may have frozen the app, timer included: the socket is
        // likely dead, though the client hasn't noticed.
        final since = _idleSince;
        final stale = since != null && _now().difference(since) >= grace;
        _stopIdle();
        if (stale) _ask(on: false);
        // Also when it should be connected already: a client waiting to
        // retry does so now.
        _ask(on: true);
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        _background = true;
        update();
      case AppLifecycleState.inactive:
      case AppLifecycleState.hidden:
        break;
    }
  }

  /// Call when [busy] may have changed; cheap when it hasn't.
  void update() {
    if (!_background) return;
    if (_busy()) {
      _stopIdle();
      if (!_on) _ask(on: true);
    } else if (_on && _idle == null) {
      _idleSince = _now();
      _idle = Timer(grace, () {
        _stopIdle();
        _ask(on: false);
      });
    }
  }

  void dispose() => _stopIdle();

  void _stopIdle() {
    _idle?.cancel();
    _idle = null;
    _idleSince = null;
  }

  /// One at a time, so connecting and disconnecting never overlap.
  void _ask({required bool on}) {
    _on = on;
    _tail = _tail.then((_) async {
      try {
        await (on ? _socket.connect() : _socket.disconnect());
      } on Object catch (e, s) {
        AppLog.w('realtime: ${on ? 'connect' : 'disconnect'} failed', e, s);
      }
    });
  }
}

/// [RealtimeSocket] on the Supabase client, done the way supabase_flutter
/// does it on pause and resume (hence the internal members).
class SupabaseRealtimeSocket implements RealtimeSocket {
  SupabaseRealtimeSocket(this._client);

  final RealtimeClient Function() _client;

  @override
  Future<void> connect() async {
    final client = _client();
    if (client.channels.isEmpty || client.isConnected) return;
    // ignore: invalid_use_of_internal_member
    await client.connect();
    // The channels still count as joined, but the new connection knows
    // nothing of them.
    for (final channel in client.channels) {
      // ignore: invalid_use_of_internal_member
      if (channel.isJoined) channel.forceRejoin();
    }
  }

  @override
  Future<void> disconnect() => _client().disconnect();
}
