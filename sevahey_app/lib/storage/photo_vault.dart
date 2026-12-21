import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

/// Keeps a private copy of every photo a Sevak attaches.
///
/// The camera / gallery hands back a file in the cache folder. Android can
/// clear that folder, or kill the app, while it sits in the background for a
/// few minutes. So the photo is copied into the app's documents folder the
/// moment it is picked, and only that copy's path is stored in Hive.
class PhotoVault {
  final Directory dir;
  PhotoVault(this.dir);

  static Future<PhotoVault> open() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}${Platform.pathSeparator}outbox_photos');
    await dir.create(recursive: true);
    return PhotoVault(dir);
  }

  /// Copies [sourcePath] into the vault and returns the new, durable path.
  Future<String> keep(String sourcePath) async {
    final dot = sourcePath.lastIndexOf('.');
    final ext = dot == -1 ? '.jpg' : sourcePath.substring(dot);
    final dest = '${dir.path}${Platform.pathSeparator}${const Uuid().v4()}$ext';
    await File(sourcePath).copy(dest);
    return dest;
  }

  /// Deletes a vault photo. Paths outside the vault are left alone.
  Future<void> discard(String? path) async {
    if (path == null || !path.startsWith(dir.path)) return;
    final f = File(path);
    if (await f.exists()) await f.delete();
  }

  /// Deletes vault photos no draft or outbox item points to any more.
  Future<void> removeUnused(Set<String> inUse) async {
    await for (final e in dir.list()) {
      if (e is File && !inUse.contains(e.path)) {
        try {
          await e.delete();
        } catch (_) {}
      }
    }
  }
}

Future<List<int>?> readPhotoFile(String path) async {
  final f = File(path);
  if (!await f.exists()) return null;
  return f.readAsBytes();
}
