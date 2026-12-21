import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_image_compress/flutter_image_compress.dart';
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

  /// Shorter side of an uploaded photo, in pixels: a 4K photo (3840 x 2160)
  /// becomes 1920 x 1080. Photos at or below this are kept exactly as they are.
  static const maxShortSide = 1080;

  /// Copies [sourcePath] into the vault and returns the new, durable path.
  /// A photo larger than [maxShortSide] is scaled down on the way in, in its
  /// own format (HEIC becomes JPEG so every phone can show it).
  Future<String> keep(String sourcePath) async {
    final kind = await _detect(sourcePath);
    final id = const Uuid().v4();
    String path(String ext) => '${dir.path}${Platform.pathSeparator}$id$ext';

    final size = kind == null || kind == _Kind.gif ? null : await _size(sourcePath);
    if (size != null && size.$1.min(size.$2) > maxShortSide) {
      final (format, ext) = switch (kind!) {
        _Kind.png => (CompressFormat.png, '.png'),
        _Kind.webp when Platform.isAndroid => (CompressFormat.webp, '.webp'),
        _ => (CompressFormat.jpeg, '.jpg'),
      };
      try {
        final out = await FlutterImageCompress.compressAndGetFile(
          sourcePath,
          path(ext),
          // Scales so the shorter side lands on 1080; never scales up.
          minWidth: maxShortSide,
          minHeight: maxShortSide,
          quality: 90,
          format: format,
        );
        if (out != null) return out.path;
      } catch (_) {
        // Fall through and keep the original rather than lose the photo.
      }
    }

    final dot = sourcePath.lastIndexOf('.');
    final ext = kind?.ext ?? (dot == -1 ? '.jpg' : sourcePath.substring(dot));
    final dest = path(ext);
    await File(sourcePath).copy(dest);
    return dest;
  }

  /// Width and height read from the file header, without decoding the pixels.
  static Future<(int, int)?> _size(String path) async {
    try {
      final buffer = await ui.ImmutableBuffer.fromFilePath(path);
      final d = await ui.ImageDescriptor.encoded(buffer);
      final size = (d.width, d.height);
      d.dispose();
      buffer.dispose();
      return size;
    } catch (_) {
      return null;
    }
  }

  /// The real format from the first bytes; picked files often have odd names.
  static Future<_Kind?> _detect(String path) async {
    RandomAccessFile? f;
    try {
      f = await File(path).open();
      final b = await f.read(12);
      if (b.length < 12) return null;
      String ascii(int from, int to) => String.fromCharCodes(b.sublist(from, to));
      if (b[0] == 0xff && b[1] == 0xd8 && b[2] == 0xff) return _Kind.jpeg;
      if (b[0] == 0x89 && ascii(1, 4) == 'PNG') return _Kind.png;
      if (ascii(0, 4) == 'GIF8') return _Kind.gif;
      if (ascii(0, 4) == 'RIFF' && ascii(8, 12) == 'WEBP') return _Kind.webp;
      if (ascii(0, 2) == 'BM') return _Kind.bmp;
      if (ascii(4, 8) == 'ftyp') {
        final brand = ascii(8, 12);
        if (brand == 'avif' || brand == 'avis') return _Kind.avif;
        return _Kind.heic;
      }
      return null;
    } catch (_) {
      return null;
    } finally {
      await f?.close();
    }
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

enum _Kind {
  jpeg('.jpg'),
  png('.png'),
  gif('.gif'),
  webp('.webp'),
  bmp('.bmp'),
  heic('.heic'),
  avif('.avif');

  final String ext;
  const _Kind(this.ext);
}

extension on int {
  int min(int other) => this < other ? this : other;
}
