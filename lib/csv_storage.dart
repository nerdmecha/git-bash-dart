import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'storage_errors.dart';

// 같은 기록 파일을 사용하는 저장은 하나의 잠금과 복구 기록으로 조정한다.
// 저널이 남아 있으면 미완료 저장이다. 읽기 전에 원본으로 복구한다.
class CsvStorage {
  final String logPath;
  final void Function(String checkpoint)? onCheckpoint;
  static final _heldLocks = <String>{};

  CsvStorage(String logPath, {this.onCheckpoint})
    : logPath = p.normalize(p.absolute(logPath));

  String get journalPath => '$logPath.txn';

  T run<T>(T Function() action, {List<String> paths = const []}) =>
      _lock(logPath, () {
        _recover();
        T acquire(int index) => index == paths.length
            ? action()
            : _lock(paths[index], () => acquire(index + 1));
        return acquire(0);
      });

  static T _lock<T>(String path, T Function() action) {
    final key = p.normalize(p.absolute(path));
    if (_heldLocks.contains(key)) return action();
    final lock = File('$key.lock').openSync(mode: FileMode.append);
    try {
      try {
        lock.lockSync();
      } on FileSystemException {
        throw TodoConflictException();
      }
      _heldLocks.add(key);
      try {
        return action();
      } finally {
        _heldLocks.remove(key);
      }
    } finally {
      lock.closeSync();
    }
  }

  static List<int>? _read(String path) =>
      File(path).existsSync() ? File(path).readAsBytesSync() : null;

  static bool _same(List<int>? a, List<int>? b) => a == null || b == null
      ? a == b
      : a.length == b.length &&
            Iterable.generate(a.length).every((i) => a[i] == b[i]);

  static void _replace(String path, List<int> bytes) {
    final temporary = File('$path.pending');
    temporary.writeAsBytesSync(bytes, flush: true);
    // 같은 디렉터리에서 교체한다. 기존 파일을 먼저 삭제하지 않는다.
    temporary.renameSync(path);
  }

  // run 안에서만 호출한다. 준비된 저널을 제거하는 시점이 커밋이다.
  void commit(Map<String, List<int>> contents) {
    if (!_heldLocks.contains(logPath)) {
      throw StateError('CsvStorage.commit requires run');
    }
    final entries = [
      for (final entry in contents.entries)
        {
          'path': p.normalize(p.absolute(entry.key)),
          'before': _read(entry.key),
          'after': entry.value,
        },
    ];
    final journal = utf8.encode(
      jsonEncode({
        'version': 1,
        'logPath': logPath,
        'entries': [
          for (final entry in entries)
            {
              'path': entry['path'],
              'before': entry['before'] == null
                  ? null
                  : base64Encode(entry['before'] as List<int>),
              'after': base64Encode(entry['after'] as List<int>),
            },
        ],
      }),
    );
    _replace(journalPath, journal);
    try {
      onCheckpoint?.call('prepared');
      for (var i = 0; i < entries.length; i++) {
        final entry = entries[i];
        _replace(entry['path'] as String, entry['after'] as List<int>);
        onCheckpoint?.call('installed:$i');
      }
      File(journalPath).deleteSync();
    } catch (_) {
      _recover();
      rethrow;
    }
  }

  void _recover() {
    final journal = File(journalPath);
    if (!journal.existsSync()) return;
    try {
      final data =
          jsonDecode(journal.readAsStringSync()) as Map<String, dynamic>;
      if (data['version'] != 1 || data['logPath'] != logPath) {
        throw const FormatException('Invalid journal');
      }
      final entries = (data['entries'] as List).map((raw) {
        final entry = raw as Map<String, dynamic>;
        final path = entry['path'] as String;
        if (!p.isAbsolute(path) ||
            path == journalPath ||
            path.endsWith('.lock')) {
          throw const FormatException('Invalid target');
        }
        return (
          path,
          entry['before'] == null
              ? null
              : base64Decode(entry['before'] as String),
          base64Decode(entry['after'] as String),
        );
      }).toList();
      if (entries.isEmpty ||
          entries.length > 2 ||
          entries.map((e) => e.$1).toSet().length != entries.length) {
        throw const FormatException('Invalid entries');
      }
      void restore(int index) {
        if (index < entries.length) {
          _lock(entries[index].$1, () => restore(index + 1));
          return;
        }
        // 외부 편집이 있으면 자동으로 덮어쓰지 않고 복구 기록을 보존한다.
        for (final entry in entries) {
          final current = _read(entry.$1);
          if (!_same(current, entry.$2) && !_same(current, entry.$3)) {
            throw const FormatException('Data changed outside transaction');
          }
        }
        for (final entry in entries) {
          if (_same(_read(entry.$1), entry.$2)) continue;
          if (entry.$2 == null) {
            File(entry.$1).deleteSync();
          } else {
            _replace(entry.$1, entry.$2!);
          }
        }
        journal.deleteSync();
      }

      restore(0);
    } catch (_) {
      throw StorageRecoveryException(journalPath);
    }
  }
}
