import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../api/seva_api.dart';
import '../models.dart';
import '../storage/local_store.dart';

/// On-device outbox for Sevak visit updates.
///
/// Rules that make it safe on a crowded street with bad signal:
/// 1. An update is written to Hive *before* any network call, so "Saved on
///    this phone" is always true when we show it.
/// 2. Every state change is written to Hive before the next step, so if the
///    OS kills the app we restart from the last known state.
/// 3. The item id is sent as the Idempotency-Key. If the app dies after the
///    server stored the update but before we heard back, sending again
///    returns the same server id instead of creating a duplicate.
/// 4. Temporary failures retry with backoff. Permanent ones (photo gone,
///    seva deleted) stop and ask the Sevak to act, in plain words.
class UploadQueue extends ChangeNotifier {
  static const storageKey = 'outbox_v1';

  final KeyValueStore store;
  final SevaApi api;
  final DateTime Function() now;
  final Future<List<int>?> Function(String path) readPhoto;
  final Future<void> Function(String path)? onPhotoSent;
  final int maxAutoAttempts;
  final Duration seenPollInterval;

  List<OutboxItem> _items = [];
  bool _online = true;
  Future<void>? _current;
  bool _rerun = false;
  bool _disposed = false;
  Timer? _timer;

  UploadQueue({
    required this.store,
    required this.api,
    required this.readPhoto,
    this.onPhotoSent,
    DateTime Function()? now,
    this.maxAutoAttempts = 6,
    this.seenPollInterval = const Duration(seconds: 30),
  }) : now = now ?? DateTime.now;

  // Sorted copy, rebuilt only after a change (the UI reads it on every frame).
  List<OutboxItem>? _sorted;
  int _pending = 0;
  int _attention = 0;

  List<OutboxItem> get items {
    if (_sorted == null) {
      final list = [..._items]
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      _sorted = List.unmodifiable(list);
      _pending = _items.where((i) => !i.isFinished).length;
      _attention =
          _items.where((i) => i.status == OutboxStatus.needsAttention).length;
    }
    return _sorted!;
  }

  List<OutboxItem> itemsFor(String requestId) =>
      items.where((i) => i.requestId == requestId).toList();

  int get pendingCount {
    items; // refresh counters if stale
    return _pending;
  }

  int get needsAttentionCount {
    items;
    return _attention;
  }

  bool get isOnline => _online;

  Set<String> get photoPathsInUse =>
      {for (final i in _items) if (i.photoPath != null && !i.isFinished) i.photoPath!};

  /// Finished updates are kept for a while so the Sevak can see them, then
  /// dropped so the outbox (rewritten to Hive on every change) stays small.
  static const keepFinishedFor = Duration(days: 7);

  /// Call once at startup.
  Future<void> load() async {
    final raw = await store.read(storageKey);
    final stored = raw == null
        ? <OutboxItem>[]
        : (jsonDecode(raw) as List)
            .map((e) => OutboxItem.fromJson(e as Map<String, dynamic>))
            .toList();

    final cutoff = now().subtract(keepFinishedFor);
    var changed = false;
    _items = [];
    for (final i in stored) {
      if (i.isFinished && i.createdAt.isBefore(cutoff)) {
        changed = true; // old and done: drop it
        continue;
      }
      if (i.status == OutboxStatus.sending) {
        // The app was killed mid-upload. We can't know whether the server
        // stored it, but the idempotency key makes a resend harmless.
        changed = true;
        _items.add(i.copyWith(
          status: OutboxStatus.savedOnDevice,
          lastError: 'The app closed while sending. Sending again; '
              'the family will not get it twice.',
        ));
        continue;
      }
      _items.add(i);
    }
    if (changed) await _save();
    _notify();
  }

  /// Saves the update on the phone and starts sending it.
  /// Throws if the phone could not save it (e.g. storage full).
  Future<OutboxItem> enqueue({
    required String requestId,
    required String text,
    String? photoPath,
  }) async {
    final item = OutboxItem(
      id: const Uuid().v4(),
      requestId: requestId,
      text: text,
      photoPath: photoPath,
      createdAt: now(),
    );
    _items.add(item);
    try {
      await _save();
    } catch (_) {
      _items.removeWhere((i) => i.id == item.id);
      rethrow;
    }
    _notify();
    unawaited(processNow());
    return item;
  }

  void setOnline(bool online) {
    final cameBack = online && !_online;
    _online = online;
    _notify();
    if (cameBack) unawaited(retryWaitingNow());
  }

  /// Sevak tapped "Retry" on one item.
  Future<void> retry(String id) async {
    final i = _find(id);
    if (i == null || i.isFinished || i.status == OutboxStatus.sending) return;
    _put(i.copyWith(
        status: OutboxStatus.savedOnDevice, attempts: 0, clearNextAttempt: true));
    await _save();
    _notify();
    await processNow();
  }

  /// Skip the backoff wait (signal came back, app reopened).
  Future<void> retryWaitingNow() async {
    var changed = false;
    for (final i in [..._items]) {
      if (i.status == OutboxStatus.waiting) {
        _put(i.copyWith(clearNextAttempt: true));
        changed = true;
      }
    }
    if (changed) await _save();
    await processNow();
  }

  /// Only items that are stuck can be removed; never one mid-flight or sent.
  Future<void> remove(String id) async {
    final i = _find(id);
    if (i == null || i.status != OutboxStatus.needsAttention) return;
    _items.removeWhere((x) => x.id == id);
    await _save();
    _notify();
  }

  /// Sends everything that is due. Safe to call often: only one run happens
  /// at a time, and a call during a run waits for that run (plus one more
  /// pass) to finish.
  Future<void> processNow() {
    if (_disposed) return Future.value();
    final running = _current;
    if (running != null) {
      _rerun = true;
      return running;
    }
    final run = _run();
    _current = run;
    return run.whenComplete(() => _current = null);
  }

  Future<void> _run() async {
    _timer?.cancel();
    try {
      do {
        _rerun = false;
        await _drain();
        await _refreshSeen();
      } while (_rerun && !_disposed);
    } finally {
      _current = null;
      _scheduleNext();
    }
  }

  Future<void> _drain() async {
    while (_online && !_disposed) {
      final t = now();
      final due = _items.where((i) {
        if (i.status == OutboxStatus.savedOnDevice) return true;
        if (i.status != OutboxStatus.waiting) return false;
        return i.nextAttemptAt == null || !i.nextAttemptAt!.isAfter(t);
      }).toList()
        ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
      if (due.isEmpty) return;
      final keepGoing = await _sendOne(due.first);
      if (!keepGoing) return; // network trouble: stop, back off, try later
    }
  }

  /// Returns false when the network looks down, so the drain loop stops.
  Future<bool> _sendOne(OutboxItem item) async {
    final sending = item.copyWith(
      status: OutboxStatus.sending,
      attempts: item.attempts + 1,
      clearNextAttempt: true,
    );
    _put(sending);
    await _save(); // persist "sending" first: lets load() recover after a kill
    _notify();

    List<int>? bytes;
    if (item.photoPath != null) {
      bytes = await readPhoto(item.photoPath!);
      if (bytes == null) {
        await _finish(sending.copyWith(
          status: OutboxStatus.needsAttention,
          lastError: 'The photo is no longer on this phone. '
              'Remove this update and attach the photo again.',
        ));
        return true;
      }
    }

    var keepGoing = true;
    OutboxItem result;
    try {
      final serverId = await api.uploadUpdate(
        idempotencyKey: item.id,
        requestId: item.requestId,
        text: item.text,
        photoBytes: bytes,
        photoName: item.photoPath?.split(RegExp(r'[\\/]')).last,
      );
      result = sending.copyWith(
          status: OutboxStatus.sent, serverId: serverId, clearError: true);
    } on NetworkException catch (e) {
      result = _backoff(sending, e.message);
      keepGoing = false;
    } on ApiException catch (e) {
      if (e.retriable) {
        result = _backoff(sending, e.message);
        keepGoing = false;
      } else {
        result = sending.copyWith(
            status: OutboxStatus.needsAttention, lastError: e.message);
      }
    } catch (e) {
      result = _backoff(sending, 'Something went wrong while sending.');
      keepGoing = false;
    }
    await _finish(result);
    if (result.status == OutboxStatus.sent && item.photoPath != null) {
      try {
        await onPhotoSent?.call(item.photoPath!);
      } catch (_) {}
    }
    return keepGoing;
  }

  OutboxItem _backoff(OutboxItem i, String reason) {
    if (i.attempts >= maxAutoAttempts) {
      return i.copyWith(
        status: OutboxStatus.needsAttention,
        lastError: 'Tried ${i.attempts} times. $reason',
      );
    }
    // 5s, 10s, 20s, 40s ... capped at 5 minutes, plus a little jitter.
    final secs = min(300, 5 * pow(2, i.attempts - 1).toInt());
    final jitterMs = Random().nextInt(1000);
    return i.copyWith(
      status: OutboxStatus.waiting,
      nextAttemptAt: now().add(Duration(seconds: secs, milliseconds: jitterMs)),
      lastError: reason,
    );
  }

  Future<void> _finish(OutboxItem i) async {
    _put(i);
    await _save();
    _notify();
  }

  /// Asks the server which sent updates the family has opened.
  Future<void> _refreshSeen() async {
    if (!_online) return;
    final sent = _items
        .where((i) => i.status == OutboxStatus.sent && i.serverId != null)
        .toList();
    if (sent.isEmpty) return;
    try {
      final seen = await api.seenStatus([for (final i in sent) i.serverId!]);
      var changed = false;
      for (final i in sent) {
        if (seen[i.serverId] == true) {
          _put(i.copyWith(status: OutboxStatus.delivered));
          changed = true;
        }
      }
      if (changed) {
        await _save();
        _notify();
      }
    } catch (_) {
      // Not critical: we'll ask again on the next poll.
    }
  }

  void _scheduleNext() {
    _timer?.cancel();
    if (_disposed) return;
    final t = now();
    Duration? wait;
    for (final i in _items) {
      if (i.status == OutboxStatus.waiting && i.nextAttemptAt != null) {
        final d = i.nextAttemptAt!.difference(t);
        if (wait == null || d < wait) wait = d;
      }
    }
    if (_items.any((i) => i.status == OutboxStatus.sent)) {
      if (wait == null || seenPollInterval < wait) wait = seenPollInterval;
    }
    if (wait == null) return;
    _timer = Timer(wait.isNegative ? Duration.zero : wait, processNow);
  }

  OutboxItem? _find(String id) {
    for (final i in _items) {
      if (i.id == id) return i;
    }
    return null;
  }

  void _put(OutboxItem updated) {
    final idx = _items.indexWhere((i) => i.id == updated.id);
    if (idx != -1) _items[idx] = updated;
    _sorted = null;
  }

  // Every change to _items is saved, so this is also where the cached
  // sorted view is thrown away.
  Future<void> _save() {
    _sorted = null;
    return store.write(
        storageKey, jsonEncode([for (final i in _items) i.toJson()]));
  }

  void _notify() {
    _sorted = null;
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}
