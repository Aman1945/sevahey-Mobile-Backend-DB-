import 'dart:convert';

import 'local_store.dart';

/// What a Sevak has typed / attached but not sent yet, per seva.
/// Saved on every change so it survives the app being killed in the
/// background (for example while the camera app is open on a low-memory phone).
class Draft {
  final String text;
  final String? photoPath;
  const Draft({this.text = '', this.photoPath});

  bool get isEmpty => text.trim().isEmpty && photoPath == null;

  Map<String, dynamic> toJson() => {'text': text, 'photoPath': photoPath};
  factory Draft.fromJson(Map<String, dynamic> j) =>
      Draft(text: j['text'] as String? ?? '', photoPath: j['photoPath'] as String?);
}

class DraftStore {
  static const _key = 'drafts_v1';
  static const _pendingPickKey = 'pending_photo_pick_v1';
  final KeyValueStore store;
  DraftStore(this.store);

  // Parsed once, then kept in memory; Hive is only written to.
  Map<String, Draft>? _cache;

  Future<Map<String, Draft>> _all() async {
    if (_cache != null) return _cache!;
    final raw = await store.read(_key);
    if (raw == null) return _cache = {};
    final m = jsonDecode(raw) as Map<String, dynamic>;
    return _cache = m.map(
        (k, v) => MapEntry(k, Draft.fromJson(v as Map<String, dynamic>)));
  }

  Future<void> _saveAll(Map<String, Draft> all) => store.write(
      _key, jsonEncode(all.map((k, v) => MapEntry(k, v.toJson()))));

  Future<Draft> get(String requestId) async =>
      (await _all())[requestId] ?? const Draft();

  Future<void> put(String requestId, Draft d) async {
    final all = await _all();
    if (d.isEmpty) {
      all.remove(requestId);
    } else {
      all[requestId] = d;
    }
    await _saveAll(all);
  }

  Future<void> clear(String requestId) => put(requestId, const Draft());

  Future<Set<String>> photoPaths() async => {
        for (final d in (await _all()).values)
          if (d.photoPath != null) d.photoPath!,
      };

  /// Remembers which seva the camera was opened for, so a photo returned
  /// after Android killed the app can still be put in the right draft.
  Future<void> markPhotoPick(String requestId) =>
      store.write(_pendingPickKey, requestId);
  Future<String?> pendingPhotoPick() => store.read(_pendingPickKey);
  Future<void> clearPhotoPick() => store.delete(_pendingPickKey);
}
