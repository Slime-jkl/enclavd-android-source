import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

/// A not-yet-posted composer draft: the text plus the baked (edited) image
/// bytes. Kept in the app's private support directory so abandoning the
/// composer never loses work.
class ComposeDraft {
  const ComposeDraft({
    this.text = '',
    this.images = const <Uint8List>[],
    this.imagePaths = const <String>[],
  });

  final String text;
  final List<Uint8List> images;

  /// On-disk paths of [images], parallel to that list. Only populated by
  /// [ComposeDraftStore.load]; a draft built for saving leaves it empty.
  final List<String> imagePaths;

  bool get isEmpty => text.trim().isEmpty && images.isEmpty;
}

/// Reads and writes the single new-post draft under
/// `<application support>/compose_draft/`.
///
/// Storage failures are swallowed: a draft is a convenience, and losing it
/// must never stop someone writing a post.
class ComposeDraftStore {
  ComposeDraftStore();

  static const int _version = 1;
  static const String _manifestName = 'draft.json';
  static const String _imagePrefix = 'image_';

  List<Uint8List>? _savedImages;
  Future<void> _queue = Future<void>.value();

  Future<Directory> _directory() async {
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}${Platform.pathSeparator}compose_draft');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// The stored draft, or null when there is none or it cannot be read.
  Future<ComposeDraft?> load() async {
    try {
      final dir = await _directory();
      final manifest =
          File('${dir.path}${Platform.pathSeparator}$_manifestName');
      if (!await manifest.exists()) return null;
      final decoded = jsonDecode(await manifest.readAsString());
      if (decoded is! Map) return null;
      final rawText = decoded['text'];
      final text = rawText is String ? rawText : '';
      final names = decoded['images'];
      final images = <Uint8List>[];
      final paths = <String>[];
      if (names is List) {
        for (final name in names.whereType<String>()) {
          final file = File('${dir.path}${Platform.pathSeparator}$name');
          if (!await file.exists()) continue;
          images.add(await file.readAsBytes());
          paths.add(file.path);
        }
      }
      _savedImages = images;
      final draft = ComposeDraft(text: text, images: images, imagePaths: paths);
      return draft.isEmpty ? null : draft;
    } catch (_) {
      // A corrupt or half-written draft must never block composing.
      return null;
    }
  }

  /// Persists [draft] after any writes already in flight. An empty draft
  /// clears the stored copy.
  Future<void> save(ComposeDraft draft) {
    _queue = _queue.then((_) => _save(draft)).catchError((Object _) {});
    return _queue;
  }

  /// Deletes the stored draft.
  Future<void> clear() {
    _queue = _queue.then((_) => _clear()).catchError((Object _) {});
    return _queue;
  }

  Future<void> _save(ComposeDraft draft) async {
    if (draft.isEmpty) {
      await _clear();
      return;
    }
    final dir = await _directory();
    final images = draft.images;
    final previous = _savedImages;
    final names = <String>[];
    for (var i = 0; i < images.length; i++) {
      final name = '$_imagePrefix$i.jpg';
      names.add(name);
      final file = File('${dir.path}${Platform.pathSeparator}$name');
      // Tapping through the strip (edit/remove) keeps the same buffer for
      // untouched slides, so avoid rewriting bytes that are already there.
      final unchanged = previous != null &&
          i < previous.length &&
          identical(previous[i], images[i]) &&
          await file.exists();
      if (!unchanged) {
        await file.writeAsBytes(images[i], flush: true);
      }
    }
    if (previous != null && previous.length > images.length) {
      for (var i = images.length; i < previous.length; i++) {
        final file =
            File('${dir.path}${Platform.pathSeparator}$_imagePrefix$i.jpg');
        if (await file.exists()) {
          try {
            await file.delete();
          } catch (_) {}
        }
      }
    }
    final manifest = File('${dir.path}${Platform.pathSeparator}$_manifestName');
    await manifest.writeAsString(
      jsonEncode(<String, Object>{
        'version': _version,
        'text': draft.text,
        'images': names,
      }),
      flush: true,
    );
    _savedImages = List<Uint8List>.of(images);
  }

  Future<void> _clear() async {
    _savedImages = null;
    try {
      final dir = await _directory();
      final manifest =
          File('${dir.path}${Platform.pathSeparator}$_manifestName');
      if (await manifest.exists()) await manifest.delete();
      await for (final entity in dir.list()) {
        final name = entity.uri.pathSegments.last;
        if (entity is File && name.startsWith(_imagePrefix)) {
          try {
            await entity.delete();
          } catch (_) {}
        }
      }
    } catch (_) {
      // Nothing stored, or storage unavailable.
    }
  }
}
