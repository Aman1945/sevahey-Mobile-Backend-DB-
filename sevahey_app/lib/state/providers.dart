import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/seva_api.dart';
import '../models.dart';
import '../storage/drafts.dart';
import '../storage/local_store.dart';
import '../storage/photo_vault.dart';
import '../storage/request_cache.dart';
import '../sync/upload_queue.dart';
import '../ui/common.dart' show formatTime;

// ------------------------------------------------------------------ core
//
// These are created in main() (they need async setup: Hive, folders, loading
// the outbox) and handed in with ProviderScope overrides. Tests can override
// them with fakes the same way.

Never _mustOverride(String name) =>
    throw UnimplementedError('$name must be overridden in ProviderScope');

final storeProvider = Provider<KeyValueStore>((ref) => _mustOverride('storeProvider'));
final apiProvider = Provider<SevaApi>((ref) => _mustOverride('apiProvider'));
final apiUrlProvider = Provider<String>((ref) => _mustOverride('apiUrlProvider'));
final vaultProvider = Provider<PhotoVault>((ref) => _mustOverride('vaultProvider'));
final uploadQueueProvider =
    Provider<UploadQueue>((ref) => _mustOverride('uploadQueueProvider'));
final draftsProvider =
    Provider<DraftStore>((ref) => DraftStore(ref.watch(storeProvider)));

// ------------------------------------------------------------------ profile

/// `family` is shown to people as "Public".
enum Role { family, sevak }

extension RoleText on Role {
  String get label => this == Role.family ? 'Public' : 'Sevak';
}

/// The signed-in account. Saved in Hive so the app opens signed in, offline too.
class Profile {
  final Role role;
  final String name;
  final String userId;
  final String loginId;
  final String city;
  final String token;
  const Profile({
    required this.role,
    required this.name,
    required this.userId,
    required this.loginId,
    required this.city,
    required this.token,
  });

  factory Profile.fromLogin(LoginResult r) => Profile(
        role: Role.values.byName(r.role),
        name: r.name,
        userId: r.userId,
        loginId: r.loginId,
        city: r.city,
        token: r.token,
      );

  String toJson() => jsonEncode({
        'role': role.name,
        'name': name,
        'userId': userId,
        'loginId': loginId,
        'city': city,
        'token': token,
      });

  /// Profiles saved before login existed have no token: they sign in again.
  static Profile? tryParse(String? raw) {
    if (raw == null) return null;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      return Profile(
        role: Role.values.byName(j['role'] as String),
        name: j['name'] as String,
        userId: j['userId'] as String,
        loginId: j['loginId'] as String,
        city: (j['city'] as String?) ?? '',
        token: j['token'] as String,
      );
    } catch (_) {
      return null;
    }
  }
}

/// Profile read from Hive at startup (overridden in main).
final initialProfileProvider = Provider<Profile?>((ref) => null);

class ProfileNotifier extends Notifier<Profile?> {
  static const _key = 'profile_v1';

  static Future<Profile?> load(KeyValueStore store) async =>
      Profile.tryParse(await store.read(_key));

  @override
  Profile? build() => ref.read(initialProfileProvider);

  /// Message for the login screen after the server rejected the saved token.
  String? signedOutReason;

  Future<void> signIn(Profile p) async {
    await ref.read(storeProvider).write(_key, p.toJson());
    ref.read(apiProvider).token = p.token;
    signedOutReason = null;
    state = p;
  }

  Future<void> signOut({String? reason}) async {
    if (state == null) return;
    signedOutReason = reason;
    ref.read(apiProvider).token = null;
    await ref.read(storeProvider).delete(_key);
    state = null;
  }
}

final profileProvider =
    NotifierProvider<ProfileNotifier, Profile?>(ProfileNotifier.new);

// ------------------------------------------------------------------ outbox

/// An immutable view of the upload queue for widgets to watch.
class OutboxSnapshot {
  final List<OutboxItem> items;
  final int pending;
  final int needsAttention;
  final bool online;
  const OutboxSnapshot(this.items, this.pending, this.needsAttention, this.online);

  List<OutboxItem> forRequest(String requestId) =>
      items.where((i) => i.requestId == requestId).toList();

  int pendingFor(String requestId) =>
      items.where((i) => i.requestId == requestId && !i.isFinished).length;
}

/// Rebuilds whenever the queue changes. The queue itself stays a plain
/// ChangeNotifier so it has no Riverpod dependency and is easy to unit test.
final outboxProvider = Provider<OutboxSnapshot>((ref) {
  final q = ref.watch(uploadQueueProvider);
  void onChange() => ref.invalidateSelf();
  q.addListener(onChange);
  ref.onDispose(() => q.removeListener(onChange));
  return OutboxSnapshot(q.items, q.pendingCount, q.needsAttentionCount, q.isOnline);
});

// ------------------------------------------------------------------ requests

class RequestsState {
  final List<SevaRequest> items;

  /// Plain-language note shown above the list (offline, stale copy...).
  final String? notice;
  const RequestsState(this.items, [this.notice]);
}

/// Network first; on failure falls back to the last copy saved in Hive.
/// When the phone is known to be offline the saved copy is shown at once
/// instead of waiting for a request to time out.
Future<RequestsState> _loadRequests(
  Ref ref, {
  required String cacheKey,
  required Future<List<SevaRequest>> Function(SevaApi api) fetch,
  String offlineHint = '',
}) async {
  final cache = RequestCache(ref.read(storeProvider), cacheKey);
  if (!ref.read(uploadQueueProvider).isOnline) {
    final c = await cache.read();
    if (c != null) {
      return RequestsState(c.items,
          'No internet. Showing what was saved at ${formatTime(c.at)}.$offlineHint');
    }
  }
  try {
    final items = await fetch(ref.read(apiProvider));
    await cache.save(items);
    return RequestsState(items);
  } on NetworkException catch (e) {
    final c = await cache.read();
    return c == null
        ? RequestsState(const [], '${e.message} Pull down to try again.')
        : RequestsState(c.items,
            '${e.message} Showing what was saved at ${formatTime(c.at)}.$offlineHint');
  } on ApiException catch (e) {
    final c = await cache.read();
    return RequestsState(c?.items ?? const [], e.message);
  }
}

final familyRequestsProvider = FutureProvider<RequestsState>((ref) {
  final name = ref.watch(profileProvider)?.name ?? '';
  return _loadRequests(
    ref,
    cacheKey: 'cache_family_$name',
    fetch: (api) => api.listRequests(familyName: name),
  );
});

final sevakRequestsProvider = FutureProvider<RequestsState>((ref) {
  final name = ref.watch(profileProvider)?.name ?? '';
  return _loadRequests(
    ref,
    cacheKey: 'cache_sevak_$name',
    fetch: (api) => api.listRequests(sevakName: name),
    offlineHint: ' You can still write updates; they will send later.',
  );
});

/// Updates for one seva, as the family sees them. Loading this tells the
/// server the family has seen them ("Family received it" for the Sevak).
final familyUpdatesProvider =
    FutureProvider.autoDispose.family<List<ServerUpdate>, String>(
  (ref, requestId) =>
      ref.read(apiProvider).listUpdates(requestId, asFamily: true),
);

// ------------------------------------------------------------------ shifts

class ShiftsNotifier extends AsyncNotifier<Map<String, bool>> {
  @override
  Future<Map<String, bool>> build() {
    final name = ref.watch(profileProvider)?.name ?? '';
    return ref.read(apiProvider).getShifts(name);
  }

  /// Optimistic: the chip flips at once and flips back if saving fails.
  /// Rethrows so the screen can tell the Sevak.
  Future<void> toggle(String day, String slot, bool available) async {
    final key = '$day|$slot';
    final before = state.requireValue[key] ?? false;
    state = AsyncData({...state.requireValue, key: available});
    try {
      final name = ref.read(profileProvider)!.name;
      await ref.read(apiProvider).setShift(name, day, slot, available);
    } catch (_) {
      if (state.hasValue) state = AsyncData({...state.requireValue, key: before});
      rethrow;
    }
  }
}

final shiftsProvider =
    AsyncNotifierProvider<ShiftsNotifier, Map<String, bool>>(ShiftsNotifier.new);

/// Turns an error from a provider into words for the user.
String friendlyError(Object? e) => switch (e) {
      NetworkException(:final message) => '$message Pull down to try again.',
      ApiException(:final message) => message,
      _ => 'Something went wrong. Pull down to try again.',
    };
