import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:git_bash_dart/todo_store.dart';
import 'package:test/test.dart';

void main() {
  late Directory dir;
  late String path;
  late String logPath;
  TodoList open() => TodoList.open(path: path, logPath: logPath);

  setUp(() {
    dir = Directory.systemTemp.createTempSync('todo_concurrency_');
    path = '${dir.path}/todo-lists.csv';
    logPath = '${dir.path}/routine-log.csv';
    open();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  for (final operation in ['add', 'update', 'delete', 'save']) {
    test('오래된 목록의 $operation 저장은 외부 변경을 보존한다', () {
      final stale = open();
      stale.add('기존');
      final other = open();
      other.add('다른 화면에서 추가');
      final before = File(path).readAsBytesSync();
      expect(() {
        switch (operation) {
          case 'add':
            stale.add('오래된 화면에서 추가');
          case 'update':
            stale.update(1, title: '덮어쓰기');
          case 'delete':
            stale.delete(1);
          case 'save':
            stale.save();
        }
      }, throwsA(isA<TodoConflictException>()));
      expect(File(path).readAsBytesSync(), before);
      expect(stale.items.single.title, '기존');
      final fresh = open();
      fresh.add('다시 불러온 뒤 추가');
      expect(open().items.map((item) => item.id), [1, 2, 3]);
    });
  }

  test('오래된 화면에서 반복 완료나 삭제를 요청하면 기록도 변경하지 않는다', () {
    final list = open();
    final item = list.add('운동', repeat: '매일', due: '2026-12-01');
    final revision = item.revision;
    open().update(item.id, done: true, today: '2026-12-01');
    final before = File(logPath).readAsBytesSync();
    expect(
      () => open().update(item.id, done: true, expectedRevision: revision),
      throwsA(isA<TodoConflictException>()),
    );
    expect(
      () => open().delete(item.id, expectedRevision: revision),
      throwsA(isA<TodoConflictException>()),
    );
    expect(File(logPath).readAsBytesSync(), before);
    expect(open().items.single.due, '2026-12-02');
  });

  test('외부에서 삭제한 파일을 오래된 목록으로 복원하지 않는다', () {
    final stale = open();
    File(path).deleteSync();
    expect(() => stale.add('추가'), throwsA(isA<TodoConflictException>()));
    expect(File(path).existsSync(), isFalse);
  });

  test('새 목록 초기화 중 다른 화면이 만든 파일을 덮어쓰지 않는다', () {
    File(path).deleteSync();
    final initializing = TodoList(File(path), [], logPath: logPath);
    open().add('먼저 저장된 할일');
    expect(initializing.save, throwsA(isA<TodoConflictException>()));
    expect(open().items.single.title, '먼저 저장된 할일');
    // 이미 생성된 파일을 읽지 않고 새 목록으로 저장하는 경우도 차단한다.
    final empty = TodoList(File(path), [], logPath: logPath);
    expect(empty.save, throwsA(isA<TodoConflictException>()));
  });

  Future<Process> startWriter(String title) async {
    final process = await Process.start(Platform.resolvedExecutable, [
      '--packages=${Directory.current.path}/.dart_tool/package_config.json',
      'test/helpers/concurrent_writer.dart',
      path,
      logPath,
      title,
    ]);
    addTearDown(() => process.kill());
    final lines = StreamIterator(
      process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
    );
    process.stderr.transform(utf8.decoder).listen(print);
    expect(await lines.moveNext().timeout(const Duration(seconds: 20)), isTrue);
    expect(lines.current, 'ready');
    await lines.cancel();
    return process;
  }

  test('두 프로세스가 같은 목록을 저장하면 하나만 성공한다', () async {
    final first = await startWriter('첫 화면');
    final second = await startWriter('둘째 화면');
    first.stdin.writeln('go');
    second.stdin.writeln('go');
    final codes = await Future.wait([first.exitCode, second.exitCode]);
    expect(codes..sort(), [0, 2]);
    expect(open().items, hasLength(1));
  });

  test('다른 프로세스의 저장 잠금이 해제되면 다시 저장할 수 있다', () async {
    final list = open();
    final holder = await startWriter('--hold-lock');
    expect(() => list.add('추가'), throwsA(isA<TodoConflictException>()));
    expect(list.items, isEmpty);
    holder.stdin.writeln('release');
    expect(await holder.exitCode, 0);
    list.add('추가');
    expect(open().items.single.title, '추가');
  });
}
