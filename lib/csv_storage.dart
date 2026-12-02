import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:crypto/crypto.dart';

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
  void commit(
    Map<String, List<int>> contents, {
    Map<String, List<int>> appends = const {},
  }) {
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
    final appendEntries = [
      for (final entry in appends.entries)
        {
          'path': p.normalize(p.absolute(entry.key)),
          'beforeLength': File(entry.key).existsSync()
              ? File(entry.key).lengthSync()
              : null,
          'beforeHash': File(entry.key).existsSync()
              ? _hashPrefix(entry.key, File(entry.key).lengthSync())
              : null,
          'suffix': entry.value,
        },
    ];
    final journal = utf8.encode(
      jsonEncode({
        'version': 2,
        'logPath': logPath,
        'entries': [
          for (final entry in entries)
            {
              'type': 'replace',
              'path': entry['path'],
              'before': entry['before'] == null
                  ? null
                  : base64Encode(entry['before'] as List<int>),
              'after': base64Encode(entry['after'] as List<int>),
            },
          for (final entry in appendEntries)
            {
              'type': 'append',
              'path': entry['path'],
              'beforeLength': entry['beforeLength'],
              'beforeHash': entry['beforeHash'],
              'suffix': base64Encode(entry['suffix'] as List<int>),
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
      for (var i = 0; i < appendEntries.length; i++) {
        final entry = appendEntries[i];
        final file = File(entry['path'] as String);
        final output = file.openSync(mode: FileMode.append);
        try {
          output.writeFromSync(entry['suffix'] as List<int>);
          output.flushSync();
        } finally {
          output.closeSync();
        }
        onCheckpoint?.call('installed:${entries.length + i}');
      }
      File(journalPath).deleteSync();
    } catch (_) {
      _recover();
      rethrow;
    }
  }

  static String _hashPrefix(String path, int length) {
    final input = File(path).openSync();
    final sink = _DigestSink();
    final digest = sha256.startChunkedConversion(sink);
    try {
      var remaining = length;
      while (remaining > 0) {
        final chunk = input.readSync(remaining < 65536 ? remaining : 65536);
        if (chunk.isEmpty) throw const FormatException('Truncated file');
        digest.add(chunk);
        remaining -= chunk.length;
      }
      digest.close();
      return sink.value.toString();
    } finally {
      input.closeSync();
    }
  }

  void _recover() {
    final journal = File(journalPath);
    if (!journal.existsSync()) return;
    try {
      final data =
          jsonDecode(journal.readAsStringSync()) as Map<String, dynamic>;
      if ((data['version'] != 1 && data['version'] != 2) ||
          data['logPath'] != logPath) {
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
        if (entry['type'] == 'append' && data['version'] == 2) {
          final length = entry['beforeLength'] as int?;
          final hash = entry['beforeHash'] as String?;
          final suffix = base64Decode(entry['suffix'] as String);
          if ((length == null) != (hash == null) ||
              (length != null && length < 0) ||
              suffix.isEmpty) {
            throw const FormatException('Invalid append');
          }
          return _JournalEntry(
            path,
            append: suffix,
            beforeLength: length,
            beforeHash: hash,
          );
        }
        if (data['version'] == 2 && entry['type'] != 'replace') {
          throw const FormatException('Invalid entry type');
        }
        return _JournalEntry(
          path,
          before: entry['before'] == null
              ? null
              : base64Decode(entry['before'] as String),
          after: base64Decode(entry['after'] as String),
        );
      }).toList();
      if (entries.isEmpty ||
          entries.length > 2 ||
          entries.map((e) => e.path).toSet().length != entries.length) {
        throw const FormatException('Invalid entries');
      }
      void restore(int index) {
        if (index < entries.length) {
          _lock(entries[index].path, () => restore(index + 1));
          return;
        }
        // 외부 편집이 있으면 자동으로 덮어쓰지 않고 복구 기록을 보존한다.
        for (final entry in entries) {
          if (entry.append != null) {
            final file = File(entry.path);
            final length = entry.beforeLength ?? 0;
            if (!file.existsSync()) {
              if (entry.beforeLength != null) {
                throw const FormatException('Missing append target');
              }
              continue;
            }
            final actualLength = file.lengthSync();
            if (actualLength < length ||
                actualLength > length + entry.append!.length ||
                (entry.beforeLength != null &&
                    _hashPrefix(entry.path, length) != entry.beforeHash)) {
              throw const FormatException('Data changed outside transaction');
            }
            final appendedLength = actualLength - length;
            if (appendedLength > 0) {
              final input = file.openSync();
              try {
                input.setPositionSync(length);
                final tail = input.readSync(appendedLength);
                if (!_same(tail, entry.append!.sublist(0, appendedLength))) {
                  throw const FormatException(
                    'Data changed outside transaction',
                  );
                }
              } finally {
                input.closeSync();
              }
            }
          } else {
            final current = _read(entry.path);
            if (!_same(current, entry.before) && !_same(current, entry.after)) {
              throw const FormatException('Data changed outside transaction');
            }
          }
        }
        for (final entry in entries) {
          if (entry.append != null) {
            final file = File(entry.path);
            if (!file.existsSync()) continue;
            if (entry.beforeLength == null) {
              file.deleteSync();
            } else if (file.lengthSync() != entry.beforeLength) {
              final output = file.openSync(mode: FileMode.writeOnlyAppend);
              try {
                output.truncateSync(entry.beforeLength!);
                output.flushSync();
              } finally {
                output.closeSync();
              }
            }
          } else if (_same(_read(entry.path), entry.before)) {
            continue;
          } else if (entry.before == null) {
            File(entry.path).deleteSync();
          } else {
            _replace(entry.path, entry.before!);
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

class _DigestSink implements Sink<Digest> {
  late Digest value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}

class _JournalEntry {
  final String path;
  final List<int>? before;
  final List<int>? after;
  final List<int>? append;
  final int? beforeLength;
  final String? beforeHash;

  _JournalEntry(
    this.path, {
    this.before,
    this.after,
    this.append,
    this.beforeLength,
    this.beforeHash,
  });
}
