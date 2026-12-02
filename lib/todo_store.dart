// 할일 목록(todo-lists.csv) 읽기/쓰기 공통 로직
// 터미널 버전(main.dart)과 웹 UI 서버(server.dart)가 함께 사용한다.
import 'dart:convert';
import 'dart:io';

import 'package:csv/csv.dart';

import 'routine_log.dart';
import 'csv_storage.dart';
import 'storage_errors.dart';

export 'storage_errors.dart';

// 할일을 저장하는 파일 (실행 위치 기준)
const todoFileName = 'todo-lists.csv';
const priorities = ['높음', '보통', '낮음'];
const defaultPriority = '보통';
const csvHeader = ['ID', '할일', '완료', '중요도', '마감일', '메모', '반복'];

// Excel 이 한글을 올바르게 읽도록 파일 맨 앞에 붙이는 UTF-8 BOM
final utf8Bom = String.fromCharCode(0xFEFF);

// 컬럼 이름과 순서가 일치해야 위치 기반으로 안전하게 읽을 수 있다.
void validateCsvHeader(
  List<List<dynamic>> rows,
  List<String> expected,
  String path, {
  List<String>? legacy,
}) {
  final actual = rows.isEmpty
      ? <String>[]
      : rows.first.map((cell) => cell.toString().trim()).toList();
  bool matches(List<String> header) =>
      actual.length == header.length &&
      List.generate(
        header.length,
        (i) => i,
      ).every((i) => actual[i] == header[i]);
  if (matches(expected) || (legacy != null && matches(legacy))) return;
  throw TodoException(
    '$path: CSV 헤더가 없거나 올바르지 않습니다. 파일은 변경하지 않았습니다. '
    '첫 줄의 컬럼 이름과 순서를 확인하세요: ${expected.join(',')}'
    '${legacy == null ? '' : ' (이전 형식도 지원: ${legacy.join(',')})'}',
  );
}

// 저장 직전 헤더 확인에 파일 전체 파싱이 필요하지 않다.
void validateCsvFileHeader(
  File file,
  List<String> expected, {
  List<String>? legacy,
}) {
  if (!file.existsSync()) return;
  final input = file.openSync();
  final header = <int>[];
  try {
    while (true) {
      final byte = input.readByteSync();
      if (byte == -1 || byte == 10) break;
      header.add(byte);
      if (header.length > 65536) break;
    }
  } finally {
    input.closeSync();
  }
  var content = utf8.decode(header);
  if (content.startsWith(utf8Bom)) content = content.substring(1);
  final rows = const CsvToListConverter(
    eol: '\n',
    shouldParseNumbers: false,
  ).convert(content);
  validateCsvHeader(rows, expected, file.path, legacy: legacy);
}

// 오늘 날짜 (yyyy-MM-dd). 마감일 비교에 사용한다.
String todayString([DateTime? now]) => formatDate(now ?? DateTime.now());

String formatDate(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

DateTime parseDate(String yyyyMmDd) => DateTime.parse(yyyyMmDd);

// 요일 이름 (DateTime.weekday: 1 = 월요일 ... 7 = 일요일)
const weekdayNames = ['월', '화', '수', '목', '금', '토', '일'];

// 반복 규칙: 어떤 요일마다 반복하는지. 매일 = 7개 요일 모두.
class Repeat {
  final List<int> weekdays; // 1(월) ~ 7(일), 정렬됨

  Repeat(Iterable<int> days) : weekdays = (days.toSet().toList()..sort());

  static final daily = Repeat([1, 2, 3, 4, 5, 6, 7]);
  static final weekdaysOnly = Repeat([1, 2, 3, 4, 5]);

  // '매일', '평일', '주말', '매주 월,수,금', '월수금', '매주 월요일, 수요일' 등을 읽는다.
  // 빈 값이나 '없음' 은 null (반복 안 함). 읽을 수 없으면 TodoException.
  static Repeat? parse(String raw) {
    var value = raw.replaceAll(RegExp(r'\s'), '');
    if (value.isEmpty || value == '없음') return null;
    if (value == '매일') return daily;
    if (value == '평일') return weekdaysOnly;
    if (value == '주말') return Repeat([6, 7]);

    if (value.startsWith('매주')) value = value.substring(2);
    final chars = value
        .replaceAll('요일', '')
        .replaceAll(RegExp(r'[,·/]'), '')
        .split('');
    if (chars.isEmpty || chars.any((c) => !weekdayNames.contains(c))) {
      throw TodoException('반복은 매일, 평일, 주말 또는 "매주 월,수,금" 처럼 입력하세요.');
    }
    return Repeat(chars.map((c) => weekdayNames.indexOf(c) + 1));
  }

  // 화면과 CSV 에 쓰는 이름
  String get label {
    if (weekdays.length == 7) return '매일';
    if (_same(weekdaysOnly.weekdays)) return '평일';
    if (_same([6, 7])) return '주말';
    return '매주 ${weekdays.map((d) => weekdayNames[d - 1]).join(',')}';
  }

  bool _same(List<int> other) =>
      weekdays.length == other.length &&
      Iterable.generate(other.length).every((i) => weekdays[i] == other[i]);

  // date 와 같거나 이후인 첫 반복 날짜
  DateTime firstOnOrAfter(DateTime date) {
    for (var i = 0; i < 7; i++) {
      final candidate = DateTime(date.year, date.month, date.day + i);
      if (weekdays.contains(candidate.weekday)) return candidate;
    }
    throw StateError('요일이 없는 반복 규칙');
  }

  // 반복 할일을 완료했을 때의 다음 마감일.
  //  - 마감일 다음 반복 날짜로 넘기되,
  //  - 그 날짜가 이미 지났으면 오늘(또는 오늘 이후 첫 반복 날짜)로 맞춘다.
  //  예) 월·수·금, 마감 월요일에 완료 → 수요일
  //      매일, 마감 3일 전인 밀린 할일을 오늘 완료 → 오늘
  String nextDue(String? due, String today) {
    var next = firstOnOrAfter(parseDate(today));
    if (due != null) {
      final d = parseDate(due);
      final afterDue = firstOnOrAfter(DateTime(d.year, d.month, d.day + 1));
      if (afterDue.isAfter(next)) next = afterDue;
    }
    return formatDate(next);
  }
}

// 할일 항목 하나
class TodoItem {
  final int id;
  String title;
  bool done;
  String priority;
  String? due; // yyyy-MM-dd, 없으면 null
  String memo;
  Repeat? repeat; // 반복하지 않으면 null

  TodoItem(
    this.id,
    this.title, {
    this.done = false,
    this.priority = defaultPriority,
    this.due,
    this.memo = '',
    this.repeat,
  });

  // 완료되지 않았고 마감일이 오늘보다 이전이면 기한 지남
  bool isOverdue(String today) =>
      !done && due != null && due!.compareTo(today) < 0;

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'done': done,
    'priority': priority,
    'due': due,
    'memo': memo,
    'repeat': repeat?.label,
    'repeatDays': repeat?.weekdays,
  };

  // 화면에 표시했던 항목과 현재 항목을 비교하는 값.
  String get revision => jsonEncode(toJson());
}

// 화면에 보여 줄 순서 (웹 버전 web/app.js 의 compareItems 와 같게 유지할 것)
//  - 남은 일 먼저: 마감일 빠른 순(마감일 없으면 뒤) → 중요도(높음 → 낮음) → ID
//  - 완료한 일은 아래: ID 순
int compareForDisplay(TodoItem a, TodoItem b) {
  if (a.done != b.done) return a.done ? 1 : -1;
  if (!a.done) {
    if (a.due != b.due) {
      if (a.due == null) return 1;
      if (b.due == null) return -1;
      return a.due!.compareTo(b.due!);
    }
    final rank =
        priorities.indexOf(a.priority) - priorities.indexOf(b.priority);
    if (rank != 0) return rank;
  }
  return a.id - b.id;
}

// 목록 통계
class TodoStats {
  final int total;
  final int done;
  final int overdue;

  TodoStats(List<TodoItem> items, {String? today})
    : total = items.length,
      done = items.where((item) => item.done).length,
      overdue = items
          .where((item) => item.isOverdue(today ?? todayString()))
          .length;

  int get remaining => total - done;
  double get completionRate => total == 0 ? 0.0 : done / total * 100;

  Map<String, Object> toJson() => {
    'total': total,
    'done': done,
    'remaining': remaining,
    'overdue': overdue,
    'completionRate': completionRate,
  };
}

// ---------- 값 검사 ----------

String normalizeTitle(String raw) {
  final title = raw.trim();
  if (title.isEmpty) throw TodoException('할일 내용을 입력하세요.');
  return title;
}

// 빈 값이면 '보통'
String normalizePriority(String raw) {
  final value = raw.trim();
  if (value.isEmpty) return defaultPriority;
  if (!priorities.contains(value)) {
    throw TodoException('중요도는 높음, 보통, 낮음 중 하나여야 합니다.');
  }
  return value;
}

// 빈 값이면 null (마감일 없음). 형식은 yyyy-MM-dd, 실제 있는 날짜여야 한다.
String? normalizeDue(String raw) {
  final value = raw.trim();
  if (value.isEmpty) return null;
  final match = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})$').firstMatch(value);
  if (match != null) {
    final y = int.parse(match[1]!), m = int.parse(match[2]!);
    final d = int.parse(match[3]!);
    final date = DateTime(y, m, d);
    // 2026-02-31 처럼 없는 날짜는 DateTime 이 다음 달로 넘겨버리므로 다시 비교한다.
    if (date.year == y && date.month == m && date.day == d) {
      return formatDate(date);
    }
  }
  throw TodoException('마감일은 2026-12-31 같은 형식의 올바른 날짜여야 합니다.');
}

bool? _parseDone(String raw) {
  switch (raw.trim().toUpperCase()) {
    case 'Y':
    case 'O':
    case 'TRUE':
    case '1':
    case '완료':
      return true;
    case '':
    case 'N':
    case 'X':
    case 'FALSE':
    case '0':
    case '미완료':
      return false;
  }
  return null;
}

// ---------- 할일 목록 (todo-lists.csv) ----------

class TodoList {
  final File file;
  final List<TodoItem> items;
  final String logPath; // 완료한 루틴 기록 파일 (routine-log.csv)
  String? _source;
  bool _writing = false;
  final CsvStorage _storage;

  // 직접 만든 목록은 새 파일에만 저장한다. 기존 파일은 load/open으로 읽는다.
  TodoList(
    this.file,
    this.items, {
    this.logPath = routineLogFileName,
    CsvStorage? storage,
  }) : _storage = storage ?? CsvStorage(logPath);

  // todo-lists.csv 를 연다. 파일이 없으면 헤더만 있는 빈 파일을 만든다.
  factory TodoList.open({
    String path = todoFileName,
    String logPath = routineLogFileName,
    void Function(String message)? onWarning,
    CsvStorage? storage,
  }) {
    final persistence = storage ?? CsvStorage(logPath);
    return persistence.run(() {
      final file = File(path);
      if (!file.existsSync()) {
        final list = TodoList(file, [], logPath: logPath, storage: persistence);
        list.save();
        return list;
      }
      return TodoList.load(
        file,
        logPath: logPath,
        onWarning: onWarning,
        storage: persistence,
      );
    }, paths: [path]);
  }

  // CSV 파일에서 불러온다. 문제가 있는 행은 onWarning 으로 알린다.
  //  - ID 가 숫자가 아니거나 할일 내용이 비면 그 행은 건너뛴다 (다음 저장 때 사라짐).
  //  - 완료/중요도/마감일 값이 잘못되면 기본값으로 바꿔서 불러온다.
  factory TodoList.load(
    File file, {
    String logPath = routineLogFileName,
    void Function(String message)? onWarning,
    CsvStorage? storage,
  }) {
    final persistence = storage ?? CsvStorage(logPath);
    return persistence.run(() {
      final source = file.readAsStringSync(encoding: utf8);
      var content = source;
      if (content.startsWith(utf8Bom)) content = content.substring(1);
      content = content.replaceAll('\r\n', '\n');

      final rows = const CsvToListConverter(
        eol: '\n',
        shouldParseNumbers: false,
      ).convert(content);

      validateCsvHeader(
        rows,
        csvHeader,
        file.path,
        legacy: csvHeader.sublist(0, 6),
      );

      final items = <TodoItem>[];
      final seenIds = <int>{};
      var lineNo = 1;
      // 첫 줄은 헤더이므로 건너뛴다.
      for (final row in rows.skip(1)) {
        lineNo++;
        final cells = [for (final cell in row) cell.toString()];
        if (cells.every((cell) => cell.trim().isEmpty)) continue;
        while (cells.length < csvHeader.length) {
          cells.add('');
        }

        final id = int.tryParse(cells[0].trim());
        final title = cells[1].trim();
        if (id == null || title.isEmpty || seenIds.contains(id)) {
          onWarning?.call('$lineNo번째 줄: ID 가 잘못됐거나 중복이거나 할일 내용이 비어 있어 건너뜁니다.');
          continue;
        }
        seenIds.add(id);

        var done = _parseDone(cells[2]);
        if (done == null) {
          onWarning?.call('$lineNo번째 줄: 완료 값 "${cells[2]}" 을(를) 미완료로 읽습니다.');
          done = false;
        }

        var priority = defaultPriority;
        try {
          priority = normalizePriority(cells[3]);
        } on TodoException {
          onWarning?.call('$lineNo번째 줄: 중요도 "${cells[3]}" 을(를) 보통으로 읽습니다.');
        }

        String? due;
        try {
          due = normalizeDue(cells[4]);
        } on TodoException {
          onWarning?.call(
            '$lineNo번째 줄: 마감일 "${cells[4]}" 이(가) 올바르지 않아 비워 둡니다.',
          );
        }

        Repeat? repeat;
        try {
          repeat = Repeat.parse(cells[6]);
        } on TodoException {
          onWarning?.call(
            '$lineNo번째 줄: 반복 "${cells[6]}" 을(를) 읽을 수 없어 반복하지 않습니다.',
          );
        }

        items.add(
          TodoItem(
            id,
            title,
            done: done,
            priority: priority,
            due: due,
            memo: cells[5].trim(),
            repeat: repeat,
          ),
        );
      }
      return TodoList(file, items, logPath: logPath, storage: persistence)
        .._source = source;
    }, paths: [file.path]);
  }

  // 별도 잠금 파일은 삭제하지 않는다. 모든 앱이 같은 잠금을 사용해야 한다.
  T _write<T>(T Function() action) => _storage.run(() {
    final current = file.existsSync()
        ? file.readAsStringSync(encoding: utf8)
        : null;
    if (current != _source) throw TodoConflictException();
    final before = [...items];
    final snapshots = [
      for (final item in items)
        TodoItem(
          item.id,
          item.title,
          done: item.done,
          priority: item.priority,
          due: item.due,
          memo: item.memo,
          repeat: item.repeat,
        ),
    ];
    _writing = true;
    try {
      return action();
    } catch (_) {
      // 디스크 저장 실패 시 기존 참조를 포함한 메모리 상태도 복원한다.
      for (var i = 0; i < before.length; i++) {
        final old = snapshots[i];
        before[i]
          ..title = old.title
          ..done = old.done
          ..priority = old.priority
          ..due = old.due
          ..memo = old.memo
          ..repeat = old.repeat;
      }
      items
        ..clear()
        ..addAll(before);
      rethrow;
    } finally {
      _writing = false;
    }
  }, paths: [file.path]);

  void _checkRevision(TodoItem item, String? expectedRevision) {
    if (expectedRevision != null && item.revision != expectedRevision) {
      throw TodoConflictException();
    }
  }

  // CSV 파일에 저장한다. (Excel 한글 호환을 위해 UTF-8 BOM 포함)
  void save() {
    if (!_writing) return _write(save);
    _save();
  }

  void _save({RoutineRecord? record}) {
    // 실행 중 외부 편집으로 헤더가 손상된 경우에도 덮어쓰지 않는다.
    validateCsvFileHeader(file, csvHeader, legacy: csvHeader.sublist(0, 6));
    final rows = <List<dynamic>>[
      csvHeader,
      for (final item in items)
        [
          item.id,
          item.title,
          item.done ? 'Y' : 'N',
          item.priority,
          item.due ?? '',
          item.memo,
          item.repeat?.label ?? '',
        ],
    ];
    final csv = const ListToCsvConverter().convert(rows);
    final contents = <String, List<int>>{
      file.path: utf8.encode('$utf8Bom$csv'),
    };
    final appends = <String, List<int>>{};
    if (record != null) {
      RoutineLog.validateHeaderOnly(logPath);
      appends[logPath] = RoutineLog.appendBytesTo(File(logPath), record);
    }
    _storage.commit(contents, appends: appends);
    _source = csv;
  }

  TodoStats get stats => TodoStats(items);

  // 삭제/수동 편집으로 ID가 비어 있어도 겹치지 않도록 최대 ID + 1 사용.
  // 지운 루틴의 ID 를 새 할일이 다시 쓰면 기록이 섞이므로 기록 파일의 ID 도 본다.
  int get nextId {
    var max = RoutineLog.maxIdIn(logPath);
    for (final item in items) {
      if (item.id > max) max = item.id;
    }
    return max + 1;
  }

  TodoItem find(int id) {
    final matches = items.where((item) => item.id == id);
    if (matches.isEmpty) throw TodoException('$id번 할일이 없습니다.');
    return matches.first;
  }

  // repeat 를 주고 마감일을 비우면, 오늘 이후 첫 반복 날짜가 마감일이 된다.
  TodoItem add(
    String title, {
    String priority = '',
    String due = '',
    String memo = '',
    String repeat = '',
    String? today,
  }) => _write(() {
    final rule = Repeat.parse(repeat);
    var dueDate = normalizeDue(due);
    if (rule != null && dueDate == null) {
      dueDate = formatDate(
        rule.firstOnOrAfter(parseDate(today ?? todayString())),
      );
    }
    final item = TodoItem(
      nextId,
      normalizeTitle(title),
      priority: normalizePriority(priority),
      due: dueDate,
      memo: memo.trim(),
      repeat: rule,
    );
    items.add(item);
    save();
    return item;
  });

  // null 인 값은 그대로 둔다. due/memo/repeat 에 빈 문자열을 주면 지운다.
  // 반복 할일에 done: true 를 주면 완료 처리 대신 마감일을 다음 반복 날짜로 넘기고,
  // routine-log.csv 에 완료 기록을 남긴다.
  // today/at 은 테스트용 (기본값: 지금)
  TodoItem update(
    int id, {
    String? title,
    bool? done,
    String? priority,
    String? due,
    String? memo,
    String? repeat,
    String? today,
    DateTime? at,
    String? expectedRevision,
  }) => _write(() {
    final item = find(id);
    _checkRevision(item, expectedRevision);
    final moment = at ?? DateTime.now();
    final now = today ?? todayString(moment);
    // 값 검사를 먼저 끝낸 뒤에 바꾼다 (중간에 실패하면 아무것도 바뀌지 않도록)
    final newTitle = title == null ? null : normalizeTitle(title);
    final newPriority = priority == null ? null : normalizePriority(priority);
    final newDue = due == null ? item.due : normalizeDue(due);
    final newRepeat = repeat == null ? item.repeat : Repeat.parse(repeat);

    if (newTitle != null) item.title = newTitle;
    if (newPriority != null) item.priority = newPriority;
    item.due = newDue;
    if (memo != null) item.memo = memo.trim();
    item.repeat = newRepeat;

    RoutineRecord? record;
    if (newRepeat != null) {
      if (done == true) {
        record = RoutineRecord(
          date: now,
          time: formatTime(moment),
          id: item.id,
          title: item.title,
          due: item.due,
          repeat: newRepeat.label,
        );
        item.due = newRepeat.nextDue(item.due, now);
        item.done = false;
      } else {
        if (done != null) item.done = done;
        item.due ??= formatDate(newRepeat.firstOnOrAfter(parseDate(now)));
      }
    } else if (done != null) {
      item.done = done;
    }
    _save(record: record);
    return item;
  });

  TodoItem delete(int id, {String? expectedRevision}) => _write(() {
    final item = find(id);
    _checkRevision(item, expectedRevision);
    items.remove(item);
    save();
    return item;
  });
}
