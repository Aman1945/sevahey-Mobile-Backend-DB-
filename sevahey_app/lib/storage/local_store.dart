import 'package:hive_flutter/hive_flutter.dart';

/// Tiny key-value interface so tests can swap in memory storage and
/// "restart" the app by building new objects over the same store.
abstract class KeyValueStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

/// Hive-backed store. Values are JSON strings, so no type adapters are needed.
/// `put` is awaited and Hive appends to its file on disk, so data written here
/// survives the OS killing the app in the background.
class HiveStore implements KeyValueStore {
  final Box<String> _box;
  HiveStore(this._box);

  static Future<HiveStore> open() async {
    await Hive.initFlutter();
    return HiveStore(await Hive.openBox<String>('sevahey'));
  }

  @override
  Future<String?> read(String key) async => _box.get(key);

  @override
  Future<void> write(String key, String value) async {
    await _box.put(key, value);
    await _box.flush();
  }

  @override
  Future<void> delete(String key) => _box.delete(key);
}

class MemoryStore implements KeyValueStore {
  final Map<String, String> data = {};

  @override
  Future<String?> read(String key) async => data[key];

  @override
  Future<void> write(String key, String value) async => data[key] = value;

  @override
  Future<void> delete(String key) async => data.remove(key);
}
