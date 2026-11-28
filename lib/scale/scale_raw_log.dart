import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../services/connection_log.dart';

/// What the Bluetooth scales send and get, always on, in a file of its own
/// so it never pushes the Diagnostics log's lines out (that one holds
/// ~64 KB). Shared along with it from Settings → About → Diagnostics log.
///
/// Lines: `scale-gatt` (services and characteristics on connecting),
/// `scale-rx` / `scale-tx` (hex), `scale-flow` (a scale's own flow against
/// the app's), `scale-probe` (every notifying characteristic of a scale
/// whose protocol is unknown).
///
/// Cheap: lines wait in memory and go to the file every few seconds in one
/// write. Two files of [maxBytes] each, the older one dropped when the
/// newer is full — at most ~1 MB on the phone. Weight packets, 10 a second,
/// are thinned out by BleScale (see `_logPacket`).
class ScaleRawLog {
  ScaleRawLog._();

  static const fileName = 'scale_packets.log';
  static const olderFileName = 'scale_packets.1.log';

  @visibleForTesting
  static int maxBytes = 512 * 1024;

  static const _flushEvery = Duration(seconds: 3);

  /// For tests: here instead of a file.
  @visibleForTesting
  static void Function(String line)? sink;

  static final _pending = <String>[];
  static Timer? _flushTimer;
  static Future<void> _queue = Future.value();

  static void write(String kind, String detail) {
    final line =
        '${DateTime.now().toIso8601String()} $kind '
        '${ConnectionLog.sanitize(detail)}';
    final testSink = sink;
    if (testSink != null) {
      testSink(line);
      return;
    }
    _pending.add(line);
    _flushTimer ??= Timer(_flushEvery, flush);
  }

  /// Writes what is waiting (also before reading or sharing).
  static Future<void> flush() {
    _flushTimer?.cancel();
    _flushTimer = null;
    if (_pending.isEmpty) return _queue;
    final text = '${_pending.join('\n')}\n';
    _pending.clear();
    return _queue = _queue
        .then((_) => _append(text))
        .catchError((Object e) => debugPrint('ScaleRawLog: $e'));
  }

  static Future<Directory> _dir() => getApplicationDocumentsDirectory();

  static Future<void> _append(String text) async {
    final dir = await _dir();
    final f = File('${dir.path}/$fileName');
    if (await f.exists() && await f.length() > maxBytes) {
      await f.rename('${dir.path}/$olderFileName');
    }
    await f.writeAsString(text, mode: FileMode.append, flush: true);
  }

  /// All lines, oldest first.
  static Future<List<String>> read() async {
    await flush();
    final dir = await _dir();
    final lines = <String>[];
    for (final name in const [olderFileName, fileName]) {
      final f = File('${dir.path}/$name');
      if (await f.exists()) {
        lines.addAll((await f.readAsLines()).where((l) => l.isNotEmpty));
      }
    }
    return lines;
  }

  static Future<void> clear() async {
    _pending.clear();
    await flush();
    final dir = await _dir();
    for (final name in const [olderFileName, fileName]) {
      final f = File('${dir.path}/$name');
      if (await f.exists()) await f.delete();
    }
  }
}
