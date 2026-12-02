// 할일 목록 - 터미널 버전 (데이터: todo-lists.csv)
// 웹 UI 버전은 server.dart 를 실행한다.
import 'dart:io';
import 'dart:convert';

import 'package:git_bash_dart/routine_log.dart';
import 'package:git_bash_dart/todo_store.dart';

String readInput(String prompt) {
  stdout.write(prompt);
  return stdin.readLineSync(encoding: utf8)?.trim() ?? '';
}

bool confirm(String prompt) =>
    ['Y', 'YES', 'ㅛ'].contains(readInput('$prompt (y/N): ').toUpperCase());

// 마감일을 읽기 쉬운 말로 (오늘, 내일, 3일 지남 ...)
String describeDue(TodoItem item, String today) {
  final due = item.due;
  if (due == null) return '';
  final days = DateTime.parse(due).difference(DateTime.parse(today)).inDays;
  if (item.done) return '마감 $due';
  if (days < 0) return '마감 $due, ${-days}일 지남!';
  if (days == 0) return '마감 오늘';
  if (days == 1) return '마감 내일';
  return '마감 $due, $days일 남음';
}

void printItems(TodoList list) {
  if (list.items.isEmpty) {
    print('할일이 없습니다. 2번으로 추가해 보세요.');
    return;
  }
  final today = todayString();
  // 남은 일 먼저, 그다음 완료한 일
  final sorted = [
    ...list.items.where((item) => !item.done),
    ...list.items.where((item) => item.done),
  ];
  for (final item in sorted) {
    final info = [
      if (item.priority != defaultPriority) '중요도 ${item.priority}',
      if (item.due != null) describeDue(item, today),
      if (item.repeat != null) '반복 ${item.repeat!.label}',
    ].join(', ');
    print(
      '[${item.done ? 'v' : ' '}] ${item.id}. ${item.title}'
      '${info.isEmpty ? '' : '  ($info)'}',
    );
    if (item.memo.isNotEmpty) {
      print('       메모: ${item.memo.replaceAll('\n', '\n             ')}');
    }
  }
}

// 완료한 루틴 기록: 루틴별 요약 + 최근 기록 20개
void printRoutineLog(TodoList list) {
  final log = RoutineLog.open(onWarning: (message) => print('주의: $message'));
  final summary = log.summarize(list.items);
  if (summary.isEmpty) {
    print('반복 할일이 없습니다. 할일을 추가할 때 반복을 정해 보세요.');
    return;
  }

  print('');
  print('[루틴별 기록]  (이번 주 / 이번 달 / 전체)');
  for (final s in summary) {
    final state = s.active ? s.repeat : '${s.repeat}, 지금은 반복 안 함';
    final last = s.lastDate == null ? '아직 기록 없음' : '마지막 ${s.lastDate}';
    print(
      '- ${s.title} ($state): '
      '${s.thisWeek}회 / ${s.thisMonth}회 / ${s.total}회, $last',
    );
  }

  final recent = log.newestFirst.take(20).toList();
  if (recent.isEmpty) return;
  print('');
  print('[최근 완료 기록]');
  for (final r in recent) {
    final late = r.daysLate;
    final note = late == null || late == 0
        ? ''
        : late > 0
        ? '  (예정일 ${r.due}, $late일 늦게)'
        : '  (예정일 ${r.due}, ${-late}일 일찍)';
    print('${r.date} ${r.time}  ${r.title}$note');
  }
  if (log.records.length > recent.length) {
    print('... 전체 ${log.records.length}개 기록은 $routineLogFileName 에 있습니다.');
  }
}

const repeatHelp = '예: 매일 / 평일 / 매주 월,수,금';

// 중요도 입력: 1/2/3 또는 높음/보통/낮음. 빈 값은 keep(그대로)으로 돌려준다.
String readPriority(String prompt, String keep) {
  final input = readInput(prompt);
  const byNumber = {'1': '높음', '2': '보통', '3': '낮음'};
  return input.isEmpty ? keep : byNumber[input] ?? input;
}

// 번호로 할일 하나를 고른다. 없으면 null.
TodoItem? selectItem(TodoList list, String action) {
  if (list.items.isEmpty) {
    print('할일이 없습니다.');
    return null;
  }
  printItems(list);
  final id = int.tryParse(readInput('$action 할일 번호: '));
  if (id == null) {
    print('번호를 입력하세요.');
    return null;
  }
  return list.find(id);
}

void main() {
  stdout.encoding = utf8;
  TodoList list;
  try {
    list = TodoList.open(onWarning: (message) => print('주의: $message'));
  } on TodoException catch (e) {
    stderr.writeln(e.message);
    exitCode = 1;
    return;
  } on FileSystemException catch (e) {
    stderr.writeln(
      '데이터 파일에 접근할 수 없습니다. 다른 프로그램에서 파일을 닫고 다시 시도하세요. (${e.path})',
    );
    exitCode = 1;
    return;
  }

  while (true) {
    final stats = list.stats;
    print(
      '\n===== 할일 목록 =====  '
      '남은 일 ${stats.remaining}개'
      '${stats.overdue > 0 ? ' (기한 지남 ${stats.overdue}개)' : ''}',
    );
    print('1. 할일 보기');
    print('2. 할일 추가');
    print('3. 완료 / 완료 취소');
    print('4. 할일 수정');
    print('5. 할일 삭제');
    print('6. 통계');
    print('7. 루틴 기록');
    print('0. 종료');

    final choice = readInput('선택: ');

    try {
      // 메뉴 선택마다 외부 변경을 반영한다. 입력 중 변경은 저장 시 차단한다.
      if (choice != '0') {
        list = TodoList.open(onWarning: (message) => print('주의: $message'));
      }
      switch (choice) {
        case '1':
          print('');
          printItems(list);
          break;

        case '2':
          final title = readInput('할일: ');
          if (title.isEmpty) {
            print('할일 내용을 입력하세요.');
            break;
          }
          final priority = readPriority(
            '중요도 (1 높음 / 2 보통 / 3 낮음, Enter = 보통): ',
            '',
          );
          final due = readInput('마감일 (예: ${todayString()}, Enter = 없음): ');
          final repeat = readInput('반복 ($repeatHelp, Enter = 안 함): ');
          final memo = readInput('메모 (Enter = 없음): ');
          final item = list.add(
            title,
            priority: priority,
            due: due,
            memo: memo,
            repeat: repeat,
          );
          print(
            '${item.id}번 할일을 추가했습니다.'
            '${item.repeat != null ? ' (${item.repeat!.label} 반복, 첫 마감 ${item.due})' : ''}',
          );
          break;

        case '3':
          final item = selectItem(list, '완료 / 완료 취소할');
          if (item == null) break;
          final wasDone = item.done;
          list.update(item.id, done: !wasDone);
          if (item.repeat != null && !wasDone) {
            print('"${item.title}" 완료! 다음 반복: ${item.due}');
          } else {
            print(
              item.done ? '"${item.title}" 완료!' : '"${item.title}" 완료를 취소했습니다.',
            );
          }
          break;

        case '4':
          final item = selectItem(list, '수정할');
          if (item == null) break;
          print('(그대로 두려면 Enter, 마감일/메모/반복을 지우려면 - 입력)');
          final title = readInput('할일 [${item.title}]: ');
          final priority = readPriority(
            '중요도 1 높음 / 2 보통 / 3 낮음 [${item.priority}]: ',
            item.priority,
          );
          final due = readInput('마감일 [${item.due ?? '없음'}]: ');
          final repeat = readInput(
            '반복 $repeatHelp [${item.repeat?.label ?? '안 함'}]: ',
          );
          final memo = readInput(
            '메모 [${item.memo.isEmpty ? '없음' : item.memo}]: ',
          );
          list.update(
            item.id,
            title: title.isEmpty ? null : title,
            priority: priority,
            due: due.isEmpty ? null : (due == '-' ? '' : due),
            memo: memo.isEmpty ? null : (memo == '-' ? '' : memo),
            repeat: repeat.isEmpty ? null : (repeat == '-' ? '' : repeat),
          );
          print('${item.id}번 할일을 수정했습니다.');
          break;

        case '5':
          final item = selectItem(list, '삭제할');
          if (item == null) break;
          if (confirm('"${item.title}" 을(를) 삭제할까요?')) {
            list.delete(item.id);
            print('삭제했습니다.');
          }
          break;

        case '7':
          printRoutineLog(list);
          break;

        case '6':
          final stats = list.stats;
          print('\n[통계]');
          print('전체: ${stats.total}개');
          print('완료: ${stats.done}개');
          print('남은 일: ${stats.remaining}개');
          print('기한 지남: ${stats.overdue}개');
          print('완료율: ${stats.completionRate.toStringAsFixed(1)}%');
          break;

        case '0':
          print('프로그램을 종료합니다.');
          return;

        default:
          print('올바른 번호를 입력하세요.');
      }
    } on TodoException catch (e) {
      print(e.message);
    } on FileSystemException catch (e) {
      print('파일 작업을 완료하지 못했습니다. 다른 프로그램에서 파일을 닫고 다시 시도하세요. (${e.path})');
    }
  }
}
