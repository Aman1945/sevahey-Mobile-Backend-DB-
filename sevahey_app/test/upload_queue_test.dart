import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sevahey_app/api/seva_api.dart';
import 'package:sevahey_app/models.dart';
import 'package:sevahey_app/storage/local_store.dart';
import 'package:sevahey_app/sync/upload_queue.dart';

/// Server-side state shared by every "app launch" in a test.
class FakeServer {
  final Map<String, String> byKey = {}; // idempotency key -> update id
  final Set<String> seen = {};
  int stored = 0;

  String store(String key) =>
      byKey.putIfAbsent(key, () => 'srv-${++stored}');
}

enum Mode { ok, offline, hangAfterStoring, badRequest }

class FakeApi implements SevaApi {
  final FakeServer server;
  Mode mode;
  int calls = 0;
  final reached = Completer<void>();
  FakeApi(this.server, [this.mode = Mode.ok]);

  @override
  Future<String> uploadUpdate({
    required String idempotencyKey,
    required String requestId,
    required String text,
    List<int>? photoBytes,
    String? photoName,
  }) async {
    calls++;
    switch (mode) {
      case Mode.offline:
        throw NetworkException('No internet connection.');
      case Mode.badRequest:
        throw ApiException(404, 'This seva no longer exists.');
      case Mode.hangAfterStoring:
        // Server stores it, then the signal drops and we never hear back.
        server.store(idempotencyKey);
        if (!reached.isCompleted) reached.complete();
        return Completer<String>().future;
      case Mode.ok:
        return server.store(idempotencyKey);
    }
  }

  @override
  Future<Map<String, bool>> seenStatus(List<String> ids) async =>
      {for (final id in ids) id: server.seen.contains(id)};

  // Not used by the queue.
  @override
  noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

UploadQueue newQueue(KeyValueStore store, SevaApi api,
        {Future<List<int>?> Function(String)? readPhoto}) =>
    UploadQueue(
      store: store,
      api: api,
      readPhoto: readPhoto ?? (_) async => [1, 2, 3],
      seenPollInterval: const Duration(hours: 1),
    );

void main() {
  test('app killed mid-upload: restart resends once, no duplicate', () async {
    final disk = MemoryStore();
    final server = FakeServer();

    // Launch 1: Sevak saves an update; the upload reaches the server but the
    // reply never comes back, and then Android kills the app.
    final hanging = FakeApi(server, Mode.hangAfterStoring);
    final q1 = newQueue(disk, hanging);
    await q1.load();
    await q1.enqueue(requestId: 'r1', text: 'Reached temple', photoPath: '/p.jpg');
    await hanging.reached.future;
    expect(q1.items.single.status, OutboxStatus.sending);
    // (q1 is simply abandoned: that's the process dying.)

    // Launch 2: same disk, signal is back.
    final api2 = FakeApi(server);
    final q2 = newQueue(disk, api2);
    await q2.load();
    final restored = q2.items.single;
    expect(restored.status, OutboxStatus.savedOnDevice,
        reason: 'an item stuck in "sending" must go back in line');
    expect(restored.lastError, contains('will not get it twice'));

    await q2.processNow();
    final sent = q2.items.single;
    expect(sent.status, OutboxStatus.sent);
    expect(api2.calls, 1);
    expect(server.stored, 1, reason: 'idempotency key prevents a duplicate');
    expect(sent.serverId, server.byKey[sent.id]);
    q2.dispose();
  });

  test('saved before any network call, even when offline', () async {
    final disk = MemoryStore();
    final api = FakeApi(FakeServer(), Mode.offline);
    final q = newQueue(disk, api);
    await q.load();
    q.setOnline(false);
    await q.enqueue(requestId: 'r1', text: 'hello');

    expect(api.calls, 0);
    // A fresh launch sees it on disk.
    final again = newQueue(disk, api);
    await again.load();
    expect(again.items.single.text, 'hello');
    expect(again.items.single.status, OutboxStatus.savedOnDevice);
  });

  test('network failure backs off, then succeeds when signal returns',
      () async {
    final disk = MemoryStore();
    final server = FakeServer();
    final api = FakeApi(server, Mode.offline);
    var clock = DateTime(2026, 12, 21, 10);
    final q = UploadQueue(
      store: disk,
      api: api,
      readPhoto: (_) async => null,
      now: () => clock,
      seenPollInterval: const Duration(hours: 1),
    );
    await q.load();
    await q.enqueue(requestId: 'r1', text: 'note');
    await q.processNow();

    var item = q.items.single;
    expect(item.status, OutboxStatus.waiting);
    expect(item.nextAttemptAt!.isAfter(clock), isTrue);

    // Not due yet: nothing is sent.
    final callsBefore = api.calls;
    await q.processNow();
    expect(api.calls, callsBefore);

    // Time passes, signal is back.
    api.mode = Mode.ok;
    clock = clock.add(const Duration(minutes: 10));
    await q.processNow();
    item = q.items.single;
    expect(item.status, OutboxStatus.sent);
    expect(server.stored, 1);
    q.dispose();
  });

  test('gives up after max attempts and asks the Sevak', () async {
    var clock = DateTime(2026, 12, 21);
    final q = UploadQueue(
      store: MemoryStore(),
      api: FakeApi(FakeServer(), Mode.offline),
      readPhoto: (_) async => null,
      now: () => clock,
      maxAutoAttempts: 3,
      seenPollInterval: const Duration(hours: 1),
    );
    await q.load();
    await q.enqueue(requestId: 'r1', text: 'x');
    for (var i = 0; i < 5; i++) {
      clock = clock.add(const Duration(hours: 1));
      await q.processNow();
    }
    final item = q.items.single;
    expect(item.status, OutboxStatus.needsAttention);
    expect(item.attempts, 3);
    expect(item.lastError, startsWith('Tried 3 times.'));
    q.dispose();
  });

  test('photo deleted from phone: stops and explains', () async {
    final api = FakeApi(FakeServer());
    final q = newQueue(MemoryStore(), api, readPhoto: (_) async => null);
    await q.load();
    await q.enqueue(requestId: 'r1', text: 't', photoPath: '/gone.jpg');
    await q.processNow();
    final item = q.items.single;
    expect(item.status, OutboxStatus.needsAttention);
    expect(item.lastError, contains('photo is no longer on this phone'));
    expect(api.calls, 0);
    q.dispose();
  });

  test('4xx is not retried automatically', () async {
    final api = FakeApi(FakeServer(), Mode.badRequest);
    final q = newQueue(MemoryStore(), api);
    await q.load();
    await q.enqueue(requestId: 'r1', text: 't');
    await q.processNow();
    expect(q.items.single.status, OutboxStatus.needsAttention);
    expect(q.items.single.lastError, 'This seva no longer exists.');
    q.dispose();
  });

  test('marks delivered once the family has opened it', () async {
    final server = FakeServer();
    final q = newQueue(MemoryStore(), FakeApi(server));
    await q.load();
    await q.enqueue(requestId: 'r1', text: 't');
    await q.processNow();
    expect(q.items.single.status, OutboxStatus.sent);

    server.seen.add(q.items.single.serverId!);
    await q.processNow();
    expect(q.items.single.status, OutboxStatus.delivered);
    q.dispose();
  });
}
