// 완료한 루틴(반복 할일) 기록 - routine-log.csv
// 반복 할일을 완료할 때마다 한 줄씩 덧붙인다. (todo_store.dart 의 TodoList.update 가 호출)
import 'dart:convert';
import 'dart:io';

import 'package:csv/csv.dart';

import 'todo_store.dart';
import 'csv_storage.dart';

// 기록 파일 (실행 위치 기준, todo-lists.csv 옆)
const routineLogFileName = 'routine-log.csv';
const routineLogHeader = ['완료일', '시각', 'ID', '할일', '예정일', '반복'];

String formatTime(DateTime time) =>
    '${time.hour.toString().padLeft(2, '0')}:'
    '${time.minute.toString().padLeft(2, '0')}';

// 완료 기록 한 줄
class RoutineRecord {
  final String date; // 완료한 날 yyyy-MM-dd
  final String time; // 완료한 시각 HH:mm (모르면 빈 값)
  final int id; // 할일 ID (todo-lists.csv 의 ID)
  final String title; // 완료할 때의 할일 이름
  final String? due; // 이번에 완료한 회차의 예정일
  final String repeat; // 완료할 때의 반복 규칙 (예: 매주 월,수,금)

  RoutineRecord({
    required this.date,
    required this.time,
    required this.id,
    required this.title,
    required this.due,
    required this.repeat,
  });

  // 예정일보다 며칠 늦게(+) / 일찍(-) 했는지. 예정일이 없으면 null.
  int? get daysLate =>
      due == null ? null : parseDate(date).difference(parseDate(due!)).inDays;

  List<Object> toRow() => [date, time, id, title, due ?? '', repeat];

  Map<String, Object?> toJson() => {
    'date': date,
    'time': time,
    'id': id,
    'title': title,
    'due': due,
    'repeat': repeat,
    'daysLate': daysLate,
  };
}

// 루틴 하나의 기록 요약
class RoutineSummary {
  final int id;
  final String title;
  final String repeat;
  final bool active; // 지금도 반복 할일로 남아 있는지 (삭제/반복 해제되면 false)
  final int total;
  final int thisWeek; // 이번 주(월요일부터) 완료 횟수
  final int thisMonth;
  final String? lastDate;

  RoutineSummary({
    required this.id,
    required this.title,
    required this.repeat,
    required this.active,
    required this.total,
    required this.thisWeek,
    required this.thisMonth,
    required this.lastDate,
  });

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'repeat': repeat,
    'active': active,
    'total': total,
    'thisWeek': thisWeek,
    'thisMonth': thisMonth,
    'lastDate': lastDate,
  };
}

class RoutineLog {
  final File file;
  final List<RoutineRecord> records; // 파일에 적힌 순서 (오래된 것부터)

  RoutineLog(this.file, this.records);

  // routine-log.csv 를 연다. 파일이 없으면 헤더만 있는 빈 파일을 만든다.
  // 직접 고친 파일에서 읽을 수 없는 줄은 건너뛰고 onWarning 으로 알린다.
  factory RoutineLog.open({
    String path = routineLogFileName,
    void Function(String message)? onWarning,
    bool createIfMissing = true,
  }) {
    final storage = CsvStorage(path);
    return storage.run(() {
      final file = File(path);
      if (!file.existsSync()) {
        if (createIfMissing) storage.commit({path: _headerBytes()});
        return RoutineLog(file, []);
      }

      var content = file.readAsStringSync(encoding: utf8);
      if (content.startsWith(utf8Bom)) content = content.substring(1);
      content = content.replaceAll('\r\n', '\n');
      final rows = const CsvToListConverter(
        eol: '\n',
        shouldParseNumbers: false,
      ).convert(content);

      validateCsvHeader(rows, routineLogHeader, file.path);

      final records = <RoutineRecord>[];
      var lineNo = 1;
      for (final row in rows.skip(1)) {
        lineNo++;
        final cells = [for (final cell in row) cell.toString().trim()];
        if (cells.every((cell) => cell.isEmpty)) continue;
        while (cells.length < routineLogHeader.length) {
          cells.add('');
        }

        String? date;
        try {
          date = normalizeDue(cells[0]);
        } on TodoException {
          date = null;
        }
        final id = int.tryParse(cells[2]);
        if (date == null || id == null || cells[3].isEmpty) {
          onWarning?.call('기록 $lineNo번째 줄: 완료일/ID/할일을 읽을 수 없어 건너뜁니다.');
          continue;
        }

        String? due;
        try {
          due = normalizeDue(cells[4]);
        } on TodoException {
          onWarning?.call('기록 $lineNo번째 줄: 예정일 "${cells[4]}" 을(를) 비워 둡니다.');
        }

        final time = RegExp(r'^\d{1,2}:\d{2}$').hasMatch(cells[1])
            ? cells[1].padLeft(5, '0')
            : '';

        records.add(
          RoutineRecord(
            date: date,
            time: time,
            id: id,
            title: cells[3],
            due: due,
            repeat: cells[5],
          ),
        );
      }
      return RoutineLog(file, records);
    });
  }

  static List<int> _headerBytes() {
    final header = const ListToCsvConverter().convert([routineLogHeader]);
    return utf8.encode('$utf8Bom$header\r\n');
  }

  // 저장 전에는 기록 전체를 파싱하지 않고 첫 줄만 확인한다.
  static void validateHeaderOnly(String path) {
    final storage = CsvStorage(path);
    storage.run(() => validateCsvFileHeader(File(path), routineLogHeader));
  }

  // 기록에 나온 가장 큰 할일 ID (파일이 없으면 0).
  // 새 할일 ID 가 예전에 지운 루틴의 ID 와 겹쳐 기록이 섞이지 않도록 쓴다.
  static int maxIdIn(String path) {
    final ids = RoutineLog.open(
      path: path,
      createIfMissing: false,
    ).records.map((r) => r.id);
    return ids.isEmpty ? 0 : ids.reduce((a, b) => a > b ? a : b);
  }

  // 기존 기록을 복사하지 않고 마지막 줄에 붙일 바이트만 준비한다.
  List<int> appendBytes(RoutineRecord record) => appendBytesTo(file, record);

  static List<int> appendBytesTo(File file, RoutineRecord record) {
    if (!file.existsSync()) {
      final row = const ListToCsvConverter().convert([record.toRow()]);
      return [..._headerBytes(), ...utf8.encode('$row\r\n')];
    }
    final input = file.openSync();
    late String prefix;
    try {
      final length = input.lengthSync();
      input.setPositionSync(length - 1);
      prefix = input.readByteSync() == 10 ? '' : '\r\n';
    } finally {
      input.closeSync();
    }
    final row = const ListToCsvConverter().convert([record.toRow()]);
    return utf8.encode('$prefix$row\r\n');
  }

  // 단독 기록 저장도 임시 파일 교체와 복구 기록을 사용한다.
  void add(RoutineRecord record) {
    final storage = CsvStorage(file.path);
    storage.run(() {
      final latest = RoutineLog.open(path: file.path, createIfMissing: false);
      storage.commit({}, appends: {file.path: latest.appendBytes(record)});
      records
        ..clear()
        ..addAll(latest.records)
        ..add(record);
    });
  }

  // 최근 기록부터
  List<RoutineRecord> get newestFirst {
    final indexed = records.asMap().entries.toList();
    indexed.sort((a, b) {
      final byTime = '${b.value.date} ${b.value.time}'.compareTo(
        '${a.value.date} ${a.value.time}',
      );
      return byTime != 0 ? byTime : b.key - a.key;
    });
    return [for (final entry in indexed) entry.value];
  }

  // 루틴별 요약. 지금 있는 반복 할일(기록 0회 포함)을 먼저, 그다음 기록만 남은 루틴.
  List<RoutineSummary> summarize(List<TodoItem> items, {String? today}) {
    final now = today ?? todayString();
    final t = parseDate(now);
    final weekStart = formatDate(
      DateTime(t.year, t.month, t.day - (t.weekday - 1)),
    );
    final month = now.substring(0, 7);

    final ids = <int>[
      for (final item in items)
        if (item.repeat != null) item.id,
    ];
    for (final record in newestFirst) {
      if (!ids.contains(record.id)) ids.add(record.id);
    }

    return [
      for (final id in ids) _summaryFor(id, items, now, weekStart, month),
    ];
  }

  RoutineSummary _summaryFor(
    int id,
    List<TodoItem> items,
    String today,
    String weekStart,
    String month,
  ) {
    final mine = records.where((r) => r.id == id).toList();
    final item = items.where((i) => i.id == id).firstOrNull;
    final latest = mine.isEmpty
        ? null
        : (List.of(mine)..sort((a, b) => a.date.compareTo(b.date))).last;
    return RoutineSummary(
      id: id,
      title: item?.title ?? latest!.title,
      repeat: item?.repeat?.label ?? latest?.repeat ?? '',
      active: item?.repeat != null,
      total: mine.length,
      thisWeek: mine
          .where(
            (r) =>
                r.date.compareTo(weekStart) >= 0 &&
                r.date.compareTo(today) <= 0,
          )
          .length,
      thisMonth: mine.where((r) => r.date.startsWith(month)).length,
      lastDate: latest?.date,
    );
  }
}
