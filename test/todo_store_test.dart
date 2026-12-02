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
    tempDir = Directory.systemTemp.createTempSync('todo_store_test');
    todoPath = '${tempDir.path}/$todoFileName';
    logPath = '${tempDir.path}/$routineLogFileName';
  });

  tearDown(() => tempDir.deleteSync(recursive: true));

  TodoList openList({void Function(String)? onWarning}) =>
      TodoList.open(path: todoPath, logPath: logPath, onWarning: onWarning);

  test('파일이 없으면 BOM + 헤더만 있는 todo-lists.csv 를 만든다', () {
    final list = openList();
    expect(list.items, isEmpty);
    final file = File(todoPath);
    expect(file.existsSync(), isTrue);
    expect(file.readAsBytesSync().take(3), [0xEF, 0xBB, 0xBF]);
    expect(file.readAsStringSync(), 'ID,할일,완료,중요도,마감일,메모,반복');
  });

  test('이미 있는 파일은 덮어쓰지 않고 불러온다', () {
    File(todoPath)
        .writeAsStringSync('\uFEFFID,할일,완료,중요도,마감일,메모\r\n1,기존 할일,N,보통,,\r\n');
    expect(openList().items.single.title, '기존 할일');
  });

  test('추가/수정/삭제가 파일에 저장되고 다시 읽힌다', () {
    final list = openList();
    list.add('우유, "저지방" 사기', priority: '높음', due: '2026-12-1');
    list.add('메모 있는 일', memo: '첫 줄\n둘째 줄');
    list.add('지울 일');
    list.update(1, done: true, memo: '마트에서');
    list.update(2, due: '2026-12-31', priority: '낮음');
    list.delete(3);

    final reloaded = TodoList.load(list.file, logPath: logPath);
    expect(reloaded.items.map((item) => item.toJson()), [
      {
        'id': 1,
        'title': '우유, "저지방" 사기',
        'done': true,
        'priority': '높음',
        'due': '2026-12-01',
        'memo': '마트에서',
        'repeat': null,
        'repeatDays': null,
      },
      {
        'id': 2,
        'title': '메모 있는 일',
        'done': false,
        'priority': '낮음',
        'due': '2026-12-31',
        'memo': '첫 줄\n둘째 줄',
        'repeat': null,
        'repeatDays': null,
      },
    ]);
    // 삭제한 3번 대신 새 ID 는 최대 ID + 1
    expect(reloaded.add('새 일').id, 3);
  });

  for (final header in [
    '',
    '1,첫 할일,N,보통,,,',
    '할일,ID,완료,중요도,마감일,메모,반복',
    'ID,제목,완료,중요도,마감일,메모,반복',
    'ID,할일,완료,중요도,마감일',
    'ID,할일,완료,중요도,마감일,메모,반복,추가',
  ]) {
    test('잘못된 할일 헤더를 거부하고 원본을 보존한다: $header', () {
      final file = File(todoPath)..writeAsStringSync(header);
      final before = file.readAsBytesSync();
      expect(
        openList,
        throwsA(
          isA<TodoException>().having((e) => e.message, '안내', contains('헤더')),
        ),
      );
      expect(file.readAsBytesSync(), before);
    });
  }

  test('BOM과 헤더 공백을 허용하고 구형 파일을 현재 형식으로 저장한다', () {
    for (final suffix in ['', ', 반복 ']) {
      File(todoPath).writeAsStringSync(
        '$utf8Bom ID , 할일 , 완료 , 중요도 , 마감일 , 메모 $suffix\n'
        '1,기존 할일,N,보통,,\n',
      );
      final list = openList();
      expect(list.items.single.repeat, isNull);
      list.add('새 할일');
      expect(openList().items, hasLength(2));
      expect(
        File(todoPath).readAsStringSync(),
        startsWith(csvHeader.join(',')),
      );
    }
  });

  test('열어 둔 목록도 외부에서 헤더가 손상되면 저장하지 않는다', () {
    final list = openList();
    File(todoPath).writeAsStringSync('잘못된 헤더');
    expect(() => list.add('새 할일'), throwsA(isA<TodoException>()));
    expect(File(todoPath).readAsStringSync(), '잘못된 헤더');
  });

  test('마감일/메모에 빈 값을 주면 지우고, null 이면 그대로 둔다', () {
    final list = openList();
    list.add('a', due: '2026-12-01', memo: 'm');
    list.update(1, title: '바뀜');
    expect(list.find(1).due, '2026-12-01');
    expect(list.find(1).memo, 'm');
    list.update(1, due: '', memo: '');
    expect(list.find(1).due, isNull);
    expect(list.find(1).memo, '');
  });

  test('잘못된 값이면 아무것도 바뀌지 않는다', () {
    final list = openList();
    list.add('a');
    expect(() => list.add(' '), throwsA(isA<TodoException>()));
    expect(() => list.add('b', priority: '급함'), throwsA(isA<TodoException>()));
    expect(
      () => list.add('b', due: '2026-02-30'),
      throwsA(isA<TodoException>()),
    );
    expect(
      () => list.update(1, title: '바뀜', due: '내일'),
      throwsA(isA<TodoException>()),
    );
    expect(() => list.update(9, done: true), throwsA(isA<TodoException>()));
    final reloaded = TodoList.load(list.file, logPath: logPath);
    expect(reloaded.items.single.title, 'a');
  });

  test('직접 고친 CSV 도 너그럽게 읽고 문제는 경고로 알린다', () {
    File(todoPath).writeAsStringSync(
      '\uFEFFID,할일,완료,중요도,마감일,메모\r\n'
      '7,정상,완료,높음,2026-12-01,\r\n'
      '8,열이 모자람\r\n'
      'x,ID 잘못,N,보통,,\r\n'
      '7,ID 중복,N,보통,,\r\n'
      '9,값이 이상함,몰라,급함,내일,메모\r\n',
    );
    final warnings = <String>[];
    final list = openList(onWarning: warnings.add);

    expect(list.items.map((item) => item.id), [7, 8, 9]);
    expect(list.items[0].done, isTrue);
    expect(list.items[1].priority, defaultPriority);
    final odd = list.items[2];
    expect(
      [odd.done, odd.priority, odd.due, odd.memo],
      [false, '보통', null, '메모'],
    );
    // ID 잘못 1, ID 중복 1, 9번 줄의 완료/중요도/마감일 3
    expect(warnings, hasLength(5));
  });

  test('통계: 기한 지남은 완료하지 않은 일 중 마감일이 오늘보다 이전인 것', () {
    final items = [
      TodoItem(1, 'a', due: '2026-11-28'),
      TodoItem(2, 'b', due: '2026-11-28', done: true),
      TodoItem(3, 'c', due: '2026-11-29'),
      TodoItem(4, 'd'),
    ];
    final stats = TodoStats(items, today: '2026-11-29');
    expect(stats.toJson(), {
      'total': 4,
      'done': 1,
      'remaining': 3,
      'overdue': 1,
      'completionRate': 25.0,
    });
    expect(TodoStats([]).completionRate, 0.0);
  });

  group('반복', () {
    // 2026-11-29 는 일요일, 11-30 월, 12-02 수, 12-04 금
    const sunday = '2026-11-29';

    test('여러 가지 표기를 읽고 같은 이름으로 정리한다', () {
      final cases = {
        '매일': '매일',
        '평일': '평일',
        '주말': '주말',
        '매주 월,수,금': '매주 월,수,금',
        '월수금': '매주 월,수,금',
        '매주 금, 월': '매주 월,금',
        '매주 월요일, 수요일': '매주 월,수',
        '매주 월,화,수,목,금': '평일',
        '월화수목금토일': '매일',
        '매주 일': '매주 일',
      };
      cases.forEach((input, label) {
        expect(Repeat.parse(input)?.label, label, reason: input);
      });
      expect(Repeat.parse(''), isNull);
      expect(Repeat.parse('없음'), isNull);
      expect(Repeat.parse('매주 월,수,금')!.weekdays, [1, 3, 5]);
      for (final bad in ['매주', '매달', '매주 월,x', '격주']) {
        expect(
          () => Repeat.parse(bad),
          throwsA(isA<TodoException>()),
          reason: bad,
        );
      }
    });

    test('다음 마감일: 마감일 다음 반복 날짜, 단 지난 날짜면 오늘 이후로', () {
      final mwf = Repeat.parse('매주 월,수,금')!;
      final daily = Repeat.daily;
      // 월요일 할일을 미리(일요일에) 끝냄 → 수요일
      expect(mwf.nextDue('2026-11-30', sunday), '2026-12-02');
      // 금요일 할일을 금요일에 끝냄 → 다음 주 월요일
      expect(mwf.nextDue('2026-12-04', '2026-12-04'), '2026-12-07');
      // 오래 밀린 월수금 할일 → 오늘 이후 첫 반복 날짜 (월요일)
      expect(mwf.nextDue('2026-11-20', sunday), '2026-11-30');
      // 매일: 오늘 할일을 끝내면 내일, 3일 밀린 할일을 끝내면 오늘
      expect(daily.nextDue(sunday, sunday), '2026-11-30');
      expect(daily.nextDue('2026-11-26', sunday), sunday);
      // 마감일이 없으면 오늘 이후 첫 반복 날짜
      expect(mwf.nextDue(null, sunday), '2026-11-30');
    });

    test('반복 할일을 추가하면 마감일이 자동으로 정해진다', () {
      final list = openList();
      expect(list.add('운동', repeat: '월수금', today: sunday).due, '2026-11-30');
      expect(list.add('물 마시기', repeat: '매일', today: sunday).due, sunday);
      expect(
        list.add('보고', repeat: '평일', due: '2026-12-25', today: sunday).due,
        '2026-12-25',
      );
    });

    test('반복 할일을 완료하면 다음 날짜로 넘어가고 미완료로 남는다', () {
      final list = openList();
      list.add('운동', repeat: '매주 월,수,금', today: sunday);
      final item = list.update(1, done: true, today: '2026-11-30');
      expect(item.done, isFalse);
      expect(item.due, '2026-12-02');

      final reloaded = TodoList.load(list.file, logPath: logPath);
      expect(reloaded.find(1).repeat?.label, '매주 월,수,금');
      expect(reloaded.find(1).due, '2026-12-02');
      expect(list.file.readAsStringSync(), contains('"매주 월,수,금"'));

      // 반복을 지우면 보통 할일처럼 완료된다
      reloaded.update(1, repeat: '');
      expect(reloaded.update(1, done: true).done, isTrue);
    });

    test('반복 값이 잘못된 CSV 행은 반복 없이 읽고 경고한다', () {
      File(todoPath).writeAsStringSync(
        '\uFEFFID,할일,완료,중요도,마감일,메모,반복\r\n'
        '1,운동,N,보통,2026-11-30,,매주 월,수\r\n'
        '2,이상함,N,보통,,,격주\r\n',
      );
      final warnings = <String>[];
      final list = openList(onWarning: warnings.add);
      // 따옴표 없이 쓴 "매주 월,수" 는 쉼표로 나뉘어 '매주 월' 만 남는다
      expect(list.find(1).repeat?.label, '매주 월');
      expect(list.find(2).repeat, isNull);
      expect(warnings, hasLength(1));
    });
  });

  test('화면 순서: 남은 일(마감일 → 중요도 → ID), 완료한 일은 아래', () {
    final items = [
      TodoItem(1, '완료함', done: true, due: '2026-11-01'),
      TodoItem(2, '마감 없음 높음', priority: '높음'),
      TodoItem(3, '12/5 낮음', priority: '낮음', due: '2026-12-05'),
      TodoItem(4, '12/5 높음', priority: '높음', due: '2026-12-05'),
      TodoItem(5, '11/30', due: '2026-11-30'),
      TodoItem(6, '마감 없음 보통'),
      TodoItem(0, '완료함 0', done: true),
    ]..sort(compareForDisplay);
    expect(items.map((item) => item.title), [
      '11/30',
      '12/5 높음',
      '12/5 낮음',
      '마감 없음 높음',
      '마감 없음 보통',
      '완료함 0',
      '완료함',
    ]);
  });
}
