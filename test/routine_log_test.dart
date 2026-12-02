import 'dart:io';

import 'package:git_bash_dart/routine_log.dart';
import 'package:git_bash_dart/todo_store.dart';
import 'package:test/test.dart';

void main() {
  late Directory tempDir;
  late String todoPath;
  late String logPath;

  // 각 테스트는 임시 폴더 안의 파일만 쓴다. (실제 todo-lists.csv / routine-log.csv 는 건드리지 않음)
  // 테스트 파일들이 동시에 돌기 때문에 Directory.current 는 바꾸지 않는다.
  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('routine_log_test');
    todoPath = '${tempDir.path}/$todoFileName';
    logPath = '${tempDir.path}/$routineLogFileName';
  });

  tearDown(() => tempDir.deleteSync(recursive: true));

  TodoList openList({void Function(String)? onWarning}) =>
      TodoList.open(path: todoPath, logPath: logPath, onWarning: onWarning);
  RoutineLog openLog({void Function(String)? onWarning}) =>
      RoutineLog.open(path: logPath, onWarning: onWarning);

  // 2026-11-30 월, 12-02 수, 12-04 금, 12-07 월
  DateTime at(String date, String time) => DateTime.parse('${date}T$time:00');

  test('반복 할일을 완료하면 routine-log.csv 에 한 줄 덧붙인다', () {
    final list = openList();
    list.add('운동', repeat: '월수금', today: '2026-11-29'); // 첫 마감 11-30
    list.add('장보기', due: '2026-11-30');

    // 월요일 예정분을 화요일 저녁에 완료 (1일 늦게)
    list.update(1, done: true, at: at('2026-12-01', '19:05'));
    // 반복 아닌 할일 완료는 기록하지 않음
    list.update(2, done: true, at: at('2026-12-01', '19:10'));

    final file = File(logPath);
    expect(file.readAsBytesSync().take(3), [0xEF, 0xBB, 0xBF]);
    expect(
      file.readAsStringSync(),
      '완료일,시각,ID,할일,예정일,반복\r\n'
      '2026-12-01,19:05,1,운동,2026-11-30,"매주 월,수,금"\r\n',
    );

    final record = openLog().records.single;
    expect(record.toJson(), {
      'date': '2026-12-01',
      'time': '19:05',
      'id': 1,
      'title': '운동',
      'due': '2026-11-30',
      'repeat': '매주 월,수,금',
      'daysLate': 1,
    });
    // 할일은 다음 반복 날짜(수요일)로 넘어감
    expect(openList().find(1).due, '2026-12-02');
  });

  test('루틴별 요약: 이번 주(월요일부터) / 이번 달 / 전체 / 마지막 완료일', () {
    final list = openList();
    list.add('운동', repeat: '매일', due: '2026-11-27');
    list.add('독서', repeat: '평일', due: '2026-12-01');
    list.update(1, done: true, at: at('2026-11-27', '08:00')); // 지난주, 11월
    list.update(1, done: true, at: at('2026-11-30', '08:00')); // 이번 주 월요일
    list.update(1, done: true, at: at('2026-12-02', '08:00')); // 이번 주, 12월

    final summary = openLog().summarize(list.items, today: '2026-12-02');
    expect(summary.map((s) => s.toJson()), [
      {
        'id': 1,
        'title': '운동',
        'repeat': '매일',
        'active': true,
        'total': 3,
        'thisWeek': 2,
        'thisMonth': 1,
        'lastDate': '2026-12-02',
      },
      {
        'id': 2,
        'title': '독서',
        'repeat': '평일',
        'active': true,
        'total': 0,
        'thisWeek': 0,
        'thisMonth': 0,
        'lastDate': null,
      },
    ]);
  });

  test('지운 루틴도 기록과 요약에 남고, 그 ID 는 새 할일이 다시 쓰지 않는다', () {
    final list = openList();
    list.add('물 마시기', repeat: '매일', due: '2026-12-01');
    list.update(1, done: true, at: at('2026-12-01', '09:00'));
    list.delete(1);

    // 할일 목록은 비었지만 기록에 ID 1 이 있으므로 새 할일은 2번
    expect(list.add('새 할일').id, 2);

    final summary = openLog().summarize(list.items, today: '2026-12-01');
    expect(summary.single.title, '물 마시기');
    expect(summary.single.active, isFalse);
    expect(summary.single.total, 1);
  });

  test('최근 기록부터 정렬한다 (같은 날이면 시각 순)', () {
    final list = openList();
    list.add('A', repeat: '매일', due: '2026-12-01');
    list.add('B', repeat: '매일', due: '2026-12-01');
    list.update(2, done: true, at: at('2026-12-01', '21:00'));
    list.update(1, done: true, at: at('2026-12-01', '07:00'));
    list.update(1, done: true, at: at('2026-12-02', '07:00'));

    final order = openLog().newestFirst.map((r) => '${r.date} ${r.title}');
    expect(order, ['2026-12-02 A', '2026-12-01 B', '2026-12-01 A']);
  });

  test('엑셀에서 고쳐 마지막 줄바꿈이 없어도 기록이 붙지 않는다', () {
    File(logPath).writeAsStringSync(
      '$utf8Bom완료일,시각,ID,할일,예정일,반복\r\n'
      '2026-11-30,7:30,1,운동,2026-11-30,매일',
    );
    final list = openList();
    list.add('운동', repeat: '매일', due: '2026-12-01');
    expect(list.items.single.id, 2); // 기록에 1 이 있으므로
    list.update(2, done: true, at: at('2026-12-01', '07:30'));

    final records = openLog().records;
    expect(records.map((r) => '${r.date} ${r.time} ${r.id}'), [
      '2026-11-30 07:30 1',
      '2026-12-01 07:30 2',
    ]);
  });

  test('읽을 수 없는 기록 줄은 건너뛰고 경고한다', () {
    File(logPath).writeAsStringSync(
      '$utf8Bom완료일,시각,ID,할일,예정일,반복\r\n'
      '2026-11-30,07:00,1,정상,2026-11-30,매일\r\n'
      '어제,07:00,1,날짜 이상,,매일\r\n'
      '2026-11-30,07:00,x,ID 이상,,매일\r\n'
      '2026-11-30,아침,1,시각 이상,모름,매일\r\n',
    );
    final warnings = <String>[];
    final log = openLog(onWarning: warnings.add);
    expect(log.records.map((r) => r.title), ['정상', '시각 이상']);
    expect(log.records.last.time, '');
    expect(log.records.last.due, isNull);
    // 날짜 이상, ID 이상, 예정일 이상
    expect(warnings, hasLength(3));
  });

  for (final header in [
    '',
    '2026-12-01,07:00,1,운동,2026-12-01,매일',
    '시각,완료일,ID,할일,예정일,반복',
    '완료일,시각,ID,제목,예정일,반복',
    '완료일,시각,ID,할일,예정일',
    '완료일,시각,ID,할일,예정일,반복,추가',
  ]) {
    test('기록 헤더 오류 시 두 파일을 변경하지 않는다: $header', () {
      final list = openList();
      list.add('운동', repeat: '매일', due: '2026-12-01');
      final before = File(todoPath).readAsBytesSync();
      final file = File(logPath)..writeAsStringSync(header);
      final logBefore = file.readAsBytesSync();
      expect(openLog, throwsA(isA<TodoException>()));
      expect(
        () => list.update(1, done: true, at: at('2026-12-01', '07:00')),
        throwsA(isA<TodoException>()),
      );
      expect(list.items.single.due, '2026-12-01');
      expect(File(todoPath).readAsBytesSync(), before);
      expect(file.readAsBytesSync(), logBefore);
    });
  }

  test('열어 둔 기록도 외부에서 헤더가 손상되면 추가하지 않는다', () {
    final log = openLog();
    File(logPath).writeAsStringSync('잘못된 헤더');
    expect(
      () => log.add(
        RoutineRecord(
          date: '2026-12-01',
          time: '07:00',
          id: 1,
          title: '운동',
          due: '2026-12-01',
          repeat: '매일',
        ),
      ),
      throwsA(isA<TodoException>()),
    );
    expect(File(logPath).readAsStringSync(), '잘못된 헤더');
  });
}
