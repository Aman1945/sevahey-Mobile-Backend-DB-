import 'dart:convert';

import '../models.dart';
import 'local_store.dart';

/// Last list of sevas we got from the server, so screens still show
/// something useful with no signal.
class RequestCache {
  final KeyValueStore store;
  final String key;
  RequestCache(this.store, this.key);

  Future<void> save(List<SevaRequest> items) => store.write(
      key,
      jsonEncode({
        'at': DateTime.now().toIso8601String(),
        'items': [for (final r in items) r.toJson()],
      }));

  Future<({List<SevaRequest> items, DateTime at})?> read() async {
    final raw = await store.read(key);
    if (raw == null) return null;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      return (
        items: (j['items'] as List)
            .map((e) => SevaRequest.fromJson(e as Map<String, dynamic>))
            .toList(),
        at: DateTime.parse(j['at'] as String),
      );
    } catch (_) {
      return null;
    }
  }
}
