import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:songies/core/realtime_lifecycle.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _FakeSocket implements RealtimeSocket {
  final calls = <String>[];

  @override
  Future<void> connect() async => calls.add('connect');

  @override
  Future<void> disconnect() async => calls.add('disconnect');
}

void main() {
  group('RealtimeLifecycle', () {
    late _FakeSocket socket;
    late bool busy;

    void run(void Function(FakeAsync async, RealtimeLifecycle l) body) {
      fakeAsync((async) {
        socket = _FakeSocket();
        busy = false;
        final start = DateTime(2026);
        final l = RealtimeLifecycle(
          socket: socket,
          busy: () => busy,
          now: () => start.add(async.elapsed),
        );
        body(async, l);
        l.dispose();
      });
    }

    test('playing in the background keeps the connection', () {
      run((async, l) {
        busy = true;
        l.onLifecycle(AppLifecycleState.paused);
        async.elapse(const Duration(hours: 2));
        expect(socket.calls, isEmpty);
      });
    });

    test('the app swiped away while it plays keeps the connection', () {
      run((async, l) {
        busy = true;
        l.onLifecycle(AppLifecycleState.paused);
        l.onLifecycle(AppLifecycleState.detached);
        async.elapse(const Duration(hours: 1));
        expect(socket.calls, isEmpty);
      });
    });

    test('idle in the background disconnects after the grace, once', () {
      run((async, l) {
        l.onLifecycle(AppLifecycleState.paused);
        async.elapse(RealtimeLifecycle.grace - const Duration(seconds: 1));
        expect(socket.calls, isEmpty);
        async.elapse(const Duration(seconds: 2));
        expect(socket.calls, ['disconnect']);
        l.update();
        async.elapse(const Duration(hours: 1));
        expect(socket.calls, ['disconnect']);
      });
    });

    test('playback stopping in the background starts the grace then', () {
      run((async, l) {
        busy = true;
        l.onLifecycle(AppLifecycleState.paused);
        async.elapse(const Duration(hours: 1));
        busy = false;
        l.update();
        async.elapse(const Duration(minutes: 1));
        // More idle changes don't push the end back.
        l.update();
        async.elapse(RealtimeLifecycle.grace - const Duration(minutes: 1));
        expect(socket.calls, ['disconnect']);
      });
    });

    test('a short stop does not disconnect', () {
      run((async, l) {
        busy = true;
        l.onLifecycle(AppLifecycleState.paused);
        busy = false;
        l.update();
        async.elapse(const Duration(minutes: 1));
        busy = true;
        l.update();
        async.elapse(const Duration(hours: 1));
        expect(socket.calls, isEmpty);
      });
    });

    test('playback starting in the background connects again', () {
      run((async, l) {
        l.onLifecycle(AppLifecycleState.paused);
        async.elapse(const Duration(hours: 1));
        busy = true;
        l.update();
        l.update();
        async.flushMicrotasks();
        expect(socket.calls, ['disconnect', 'connect']);
      });
    });

    test('opening the app connects again', () {
      run((async, l) {
        l.onLifecycle(AppLifecycleState.paused);
        async.elapse(const Duration(hours: 1));
        l.onLifecycle(AppLifecycleState.hidden);
        l.onLifecycle(AppLifecycleState.inactive);
        async.flushMicrotasks();
        expect(socket.calls, ['disconnect']);
        l.onLifecycle(AppLifecycleState.resumed);
        async.elapse(const Duration(hours: 1));
        expect(socket.calls, ['disconnect', 'connect']);
      });
    });

    test('frozen past the grace: the old socket is replaced on resume', () {
      fakeAsync((async) {
        socket = _FakeSocket();
        var now = DateTime(2026);
        final l = RealtimeLifecycle(
          socket: socket,
          busy: () => false,
          now: () => now,
        );
        l.onLifecycle(AppLifecycleState.paused);
        // Android froze the process: the clock moved, the timer didn't.
        now = now.add(const Duration(hours: 1));
        l.onLifecycle(AppLifecycleState.resumed);
        async.elapse(const Duration(hours: 1));
        expect(socket.calls, ['disconnect', 'connect']);
      });
    });
  });

  // The real client against a local socket: what RealtimeLifecycle relies on.
  test('SupabaseRealtimeSocket joins the channels again', () async {
    final joins = StreamController<String>();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final ws = await WebSocketTransformer.upgrade(request);
      ws.listen((raw) {
        final m = jsonDecode(raw as String) as Map<String, dynamic>;
        ws.add(
          jsonEncode({
            'topic': m['topic'],
            'event': 'phx_reply',
            'ref': m['ref'],
            'payload': {'status': 'ok', 'response': <String, Object?>{}},
          }),
        );
        if (m['event'] == 'phx_join') joins.add(m['topic'] as String);
      });
    });
    final client = RealtimeClient(
      'ws://127.0.0.1:${server.port}',
      params: const {'apikey': 'k'},
      version: RealtimeProtocolVersion.v1,
    );
    addTearDown(() async {
      await client.disconnect();
      await server.close(force: true);
    });
    final socket = SupabaseRealtimeSocket(() => client);
    final joined = StreamIterator(joins.stream);

    // No channels: nothing to connect for.
    await socket.connect();
    expect(client.isConnected, isFalse);

    final subscribed = StreamController<RealtimeSubscribeStatus>();
    final statuses = StreamIterator(subscribed.stream);
    client.channel('remote:u1').subscribe((s, _) => subscribed.add(s));
    expect(await joined.moveNext(), isTrue);
    expect(await statuses.moveNext(), isTrue);
    expect(statuses.current, RealtimeSubscribeStatus.subscribed);

    await socket.disconnect();
    expect(client.isConnected, isFalse);

    await socket.connect();
    expect(client.isConnected, isTrue);
    expect(await joined.moveNext(), isTrue);
    expect(joined.current, 'realtime:remote:u1');
    // Subscribed again, which is when the remote channel announces itself.
    expect(await statuses.moveNext(), isTrue);
    expect(statuses.current, RealtimeSubscribeStatus.subscribed);
  }, timeout: const Timeout(Duration(seconds: 20)));
}
