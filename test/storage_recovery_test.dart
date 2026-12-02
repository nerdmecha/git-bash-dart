import 'dart:io';

import 'package:git_bash_dart/csv_storage.dart';
import 'package:git_bash_dart/routine_log.dart';
import 'package:git_bash_dart/todo_store.dart';
import 'package:test/test.dart';

void main() {
  late Directory dir;
  late String todoPath;
  late String logPath;
  TodoList open({CsvStorage? storage}) =>
      TodoList.open(path: todoPath, logPath: logPath, storage: storage);

  setUp(() {
    dir = Directory.systemTemp.createTempSync('todo_recovery_');
    todoPath = '${dir.path}/todo-lists.csv';
    logPath = '${dir.path}/routine-log.csv';
    open().add('운동', repeat: '매일', due: '2026-12-02');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  for (final stage in ['prepared', 'installed:0', 'installed:1']) {
    for (final existingLog in [true, false]) {
      test('$stage 실패 시 두 파일과 메모리를 복구한다 (기록 존재: $existingLog)', () {
        if (existingLog) RoutineLog.open(path: logPath);
        final original = File(todoPath).readAsBytesSync();
        final originalLog = existingLog
            ? File(logPath).readAsBytesSync()
            : null;
        var fail = true;
        final storage = CsvStorage(
          logPath,
          onCheckpoint: (checkpoint) {
            if (fail && checkpoint == stage) {
              throw const FileSystemException('simulated storage failure');
            }
          },
        );
        final list = open(storage: storage);
        final item = list.items.single;
        expect(
          () => list.update(
            1,
            done: true,
            title: '변경',
            at: DateTime(2026, 12, 2, 9),
          ),
          throwsA(isA<FileSystemException>()),
        );
        expect(File(todoPath).readAsBytesSync(), original);
        expect(item.title, '운동');
        expect(item.due, '2026-12-02');
        expect(item.done, isFalse);
        expect(File(logPath).existsSync(), existingLog);
        if (existingLog) expect(File(logPath).readAsBytesSync(), originalLog);
        expect(File(storage.journalPath).existsSync(), isFalse);
        fail = false;
        list.update(1, done: true, at: DateTime(2026, 12, 2, 9));
        expect(RoutineLog.open(path: logPath).records, hasLength(1));
        expect(open().items.single.due, '2026-12-03');
      });
    }
  }

  for (final operation in ['add', 'update', 'delete']) {
    test('$operation 임시 파일 쓰기 실패 시 원본과 메모리를 보존한다', () {
      final list = open();
      final original = File(todoPath).readAsBytesSync();
      final blocker = Directory('$todoPath.pending')..createSync();
      expect(() {
        switch (operation) {
          case 'add':
            list.add('새 할일');
          case 'update':
            list.update(1, title: '변경');
          case 'delete':
            list.delete(1);
        }
      }, throwsA(isA<FileSystemException>()));
      expect(File(todoPath).readAsBytesSync(), original);
      expect(list.items.single.title, '운동');
      expect(File('$logPath.txn').existsSync(), isFalse);
      blocker.deleteSync();
      list.add('재시도');
      expect(open().items, hasLength(2));
    });
  }

  test('두 번째 파일 쓰기가 실제로 실패하면 첫 번째 파일도 복구한다', () {
    final original = File(todoPath).readAsBytesSync();
    final storage = CsvStorage(
      logPath,
      onCheckpoint: (checkpoint) {
        if (checkpoint == 'installed:0') Directory(logPath).createSync();
      },
    );
    expect(
      () => open(storage: storage).update(1, done: true),
      throwsA(isA<FileSystemException>()),
    );
    expect(File(todoPath).readAsBytesSync(), original);
    expect(File(logPath).existsSync(), isFalse);
    expect(File(storage.journalPath).existsSync(), isFalse);
  });

  test('저널 준비 실패 시 CSV를 변경하지 않는다', () {
    final original = File(todoPath).readAsBytesSync();
    Directory('$logPath.txn.pending').createSync();
    expect(() => open().delete(1), throwsA(isA<FileSystemException>()));
    expect(File(todoPath).readAsBytesSync(), original);
  });

  test('복구도 실패하면 저널을 보존하고 다음 기록 조회에서 복구한다', () {
    final original = File(todoPath).readAsBytesSync();
    final storage = CsvStorage(
      logPath,
      onCheckpoint: (checkpoint) {
        if (checkpoint == 'installed:0') {
          Directory('$todoPath.pending').createSync();
          throw const FileSystemException('failure with blocked rollback');
        }
      },
    );
    final list = open(storage: storage);
    expect(
      () => list.update(1, done: true),
      throwsA(isA<StorageRecoveryException>()),
    );
    expect(File(storage.journalPath).existsSync(), isTrue);
    expect(list.items.single.due, '2026-12-02');
    expect(open, throwsA(isA<StorageRecoveryException>()));
    Directory('$todoPath.pending').deleteSync();
    final log = RoutineLog.open(path: logPath, createIfMissing: false);
    expect(log.records, isEmpty);
    expect(File(todoPath).readAsBytesSync(), original);
    expect(File(logPath).existsSync(), isFalse);
    expect(File(storage.journalPath).existsSync(), isFalse);
  });

  Future<void> interrupt(String checkpoint) async {
    final result = await Process.run(Platform.resolvedExecutable, [
      '--packages=${Directory.current.path}/.dart_tool/package_config.json',
      'test/helpers/interrupted_save.dart',
      todoPath,
      logPath,
      checkpoint,
    ]);
    expect(result.exitCode, 17, reason: '${result.stdout}\n${result.stderr}');
    expect(File('$logPath.txn').existsSync(), isTrue);
  }

  for (final stage in ['prepared', 'installed:0', 'installed:1']) {
    test('$stage 직후 프로세스 강제 종료 후 재접근하면 중복 없이 복구된다', () async {
      // 기존 기록의 BOM과 마지막 줄바꿈 유무까지 그대로 보존한다.
      File(logPath).writeAsStringSync(
        '$utf8Bom완료일,시각,ID,할일,예정일,반복\r\n'
        '2026-12-01,07:00,1,운동,2026-12-01,매일',
      );
      final original = File(todoPath).readAsBytesSync();
      final originalLog = File(logPath).readAsBytesSync();
      await interrupt(stage);
      final list = open();
      expect(File(todoPath).readAsBytesSync(), original);
      expect(File(logPath).readAsBytesSync(), originalLog);
      expect(File('$logPath.txn').existsSync(), isFalse);
      list.update(1, done: true, at: DateTime(2026, 12, 2, 9));
      expect(RoutineLog.open(path: logPath).records, hasLength(2));
      expect(open().items.single.due, '2026-12-03');
    });
  }

  test('미완료 저장 후 외부 편집이 있으면 자동 복구로 덮어쓰지 않는다', () async {
    await interrupt('installed:0');
    File(todoPath).writeAsStringSync('외부에서 수정한 내용');
    expect(open, throwsA(isA<StorageRecoveryException>()));
    expect(File(todoPath).readAsStringSync(), '외부에서 수정한 내용');
    expect(File('$logPath.txn').existsSync(), isTrue);
  });

  test('손상된 복구 기록은 보존하고 추가 저장을 차단한다', () {
    final original = File(todoPath).readAsBytesSync();
    File('$logPath.txn').writeAsStringSync('{incomplete');
    expect(open, throwsA(isA<StorageRecoveryException>()));
    expect(File(todoPath).readAsBytesSync(), original);
    expect(File('$logPath.txn').readAsStringSync(), '{incomplete');
  });

  test('큰 완료 기록에도 복구 기록은 추가분만 보관한다', () {
    final log = File(logPath);
    log.writeAsStringSync(
      '$utf8Bom완료일,시각,ID,할일,예정일,반복\r\n'
      '${List.filled(5000, '2026-12-01,07:00,1,운동,2026-12-01,매일\r\n').join()}',
    );
    final original = log.readAsBytesSync();
    var journalSize = 0;
    final storage = CsvStorage(
      logPath,
      onCheckpoint: (checkpoint) {
        if (checkpoint == 'prepared') {
          journalSize = File('$logPath.txn').lengthSync();
          throw const FileSystemException('stop before save');
        }
      },
    );
    expect(
      () => open(storage: storage).update(1, done: true),
      throwsA(isA<FileSystemException>()),
    );
    expect(journalSize, lessThan(2000));
    expect(log.readAsBytesSync(), original);
  });

  test('완료 기록이 일부만 추가된 상태에서 실패해도 원본 길이로 복구한다', () {
    final log = RoutineLog.open(path: logPath).file;
    final original = log.readAsBytesSync();
    final storage = CsvStorage(
      logPath,
      onCheckpoint: (checkpoint) {
        if (checkpoint == 'installed:0') {
          log.writeAsStringSync('2026-12-02,09:00,1,', mode: FileMode.append);
          throw const FileSystemException('interrupted append');
        }
      },
    );
    expect(
      () =>
          open(storage: storage)
              .update(1, done: true, at: DateTime(2026, 12, 2, 9)),
      throwsA(isA<FileSystemException>()),
    );
    expect(log.readAsBytesSync(), original);
    expect(File(storage.journalPath).existsSync(), isFalse);
  });
}
