// QA 테스트 파일(qa_tests/*.csv) 읽기/쓰기 공통 로직
// 터미널 버전(main.dart)과 웹 UI 서버(server.dart)가 함께 사용한다.
import 'dart:convert';
import 'dart:io';

import 'package:csv/csv.dart';
import 'package:path/path.dart' as p;

const testsDirName = 'qa_tests';
const validStatuses = ['PASS', 'FAIL', 'BLOCKED'];
const csvHeader = ['ID', '테스트 항목', '결과'];

// 사용자에게 그대로 보여줄 수 있는 오류 (메시지는 한국어)
class QaException implements Exception {
  final String message;
  QaException(this.message);

  @override
  String toString() => message;
}

// QA 테스트 케이스
class TestCase {
  final int id;
  String title;
  String status;

  TestCase(this.id, this.title, this.status);

  Map<String, Object> toJson() => {'id': id, 'title': title, 'status': status};
}

// 테스트 통계 (PASS 비율은 BLOCKED를 제외한 실행된 테스트 기준)
class QaStats {
  final int total;
  final int passed;
  final int failed;
  final int blocked;

  QaStats(List<TestCase> cases)
      : total = cases.length,
        passed = cases.where((item) => item.status == 'PASS').length,
        failed = cases.where((item) => item.status == 'FAIL').length,
        blocked = cases.where((item) => item.status == 'BLOCKED').length;

  int get executed => passed + failed;
  double get passRate => executed == 0 ? 0.0 : passed / executed * 100;

  Map<String, Object> toJson() => {
        'total': total,
        'passed': passed,
        'failed': failed,
        'blocked': blocked,
        'passRate': passRate,
      };
}

// qa_tests 폴더를 가져온다. 없으면 새로 만든다.
Directory testsDir() {
  final dir = Directory(testsDirName);
  if (!dir.existsSync()) {
    dir.createSync(recursive: true);
  }
  return dir;
}

// qa_tests 폴더 안의 CSV 파일 목록 (이름순)
List<File> listTestFiles() {
  final files = testsDir()
      .listSync()
      .whereType<File>()
      .where((file) => p.extension(file.path).toLowerCase() == '.csv')
      .toList();
  files.sort((a, b) => p.basename(a.path).compareTo(p.basename(b.path)));
  return files;
}

// 파일 이름을 검사하고 .csv 확장자를 붙여 돌려준다. 잘못되면 QaException.
String normalizeFileName(String rawName) {
  var name = rawName.trim();
  if (name.isEmpty) {
    throw QaException('파일 이름을 입력하세요.');
  }
  // Windows 파일 이름에 쓸 수 없는 문자 (경로 구분자 포함)
  if (RegExp(r'[\\/:*?"<>|]').hasMatch(name) || name.startsWith('.')) {
    throw QaException(
        r'파일 이름에 \ / : * ? " < > | 문자는 쓸 수 없고, 점(.)으로 시작할 수 없습니다.');
  }
  if (p.extension(name).toLowerCase() != '.csv') {
    name = '$name.csv';
  }
  return name;
}

// qa_tests 폴더에 있는 기존 테스트 파일을 찾는다. 없으면 QaException.
File findTestFile(String name) {
  final normalized = normalizeFileName(name);
  final file = File(p.join(testsDir().path, normalized));
  if (!file.existsSync()) {
    throw QaException('$normalized 파일이 없습니다.');
  }
  return file;
}

// 새 테스트 파일(헤더만 있는 빈 CSV)을 만든다. 이미 있으면 QaException.
File createTestFile(String rawName) {
  final name = normalizeFileName(rawName);
  final file = File(p.join(testsDir().path, name));
  if (file.existsSync()) {
    throw QaException('$name 파일이 이미 있습니다.');
  }
  saveCases(file, []);
  return file;
}

// CSV 파일에서 테스트 케이스를 불러온다. 잘못된 행은 건너뛰고 onSkip으로 알린다.
List<TestCase> loadCases(File file, {void Function(List<dynamic> row)? onSkip}) {
  var content = file.readAsStringSync(encoding: utf8);
  if (content.startsWith('﻿')) {
    content = content.substring(1);
  }
  content = content.replaceAll('\r\n', '\n');

  final rows = const CsvToListConverter(eol: '\n', shouldParseNumbers: false)
      .convert(content);

  final cases = <TestCase>[];
  // 첫 줄은 헤더이므로 건너뛴다.
  for (final row in rows.skip(1)) {
    if (row.length < 3) {
      if (row.any((cell) => cell.toString().trim().isNotEmpty)) onSkip?.call(row);
      continue;
    }

    final id = int.tryParse(row[0].toString().trim());
    final title = row[1].toString().trim();
    final status = row[2].toString().trim().toUpperCase();

    if (id == null || title.isEmpty || !validStatuses.contains(status)) {
      onSkip?.call(row);
      continue;
    }
    cases.add(TestCase(id, title, status));
  }
  return cases;
}

// 테스트 케이스를 CSV 파일에 저장한다. (Excel 한글 호환을 위해 UTF-8 BOM 포함)
void saveCases(File file, List<TestCase> cases) {
  final rows = <List<dynamic>>[
    csvHeader,
    for (final item in cases) [item.id, item.title, item.status],
  ];

  final csv = const ListToCsvConverter().convert(rows);
  file.writeAsStringSync('﻿$csv', encoding: utf8);
}

// 결과 값을 검사하고 대문자로 돌려준다. 잘못되면 QaException.
String normalizeStatus(String rawStatus) {
  final status = rawStatus.trim().toUpperCase();
  if (!validStatuses.contains(status)) {
    throw QaException('결과는 PASS, FAIL, BLOCKED 중 하나여야 합니다.');
  }
  return status;
}

// 삭제/수동 편집으로 ID가 비어 있어도 겹치지 않도록 최대 ID + 1 사용
int nextId(List<TestCase> cases) => cases.isEmpty
    ? 1
    : cases.map((item) => item.id).reduce((a, b) => a > b ? a : b) + 1;

// 테스트 케이스를 추가하고 파일에 저장한다.
TestCase addCase(File file, List<TestCase> cases, String title, String status) {
  final trimmed = title.trim();
  if (trimmed.isEmpty) {
    throw QaException('테스트 이름을 입력하세요.');
  }
  final item = TestCase(nextId(cases), trimmed, normalizeStatus(status));
  cases.add(item);
  saveCases(file, cases);
  return item;
}

// 테스트 케이스를 수정하고 파일에 저장한다. null이나 빈 값은 기존 값을 유지한다.
TestCase updateCase(
  File file,
  List<TestCase> cases,
  int id, {
  String? title,
  String? status,
}) {
  final matches = cases.where((item) => item.id == id);
  if (matches.isEmpty) {
    throw QaException('ID $id 테스트 케이스가 없습니다.');
  }
  final target = matches.first;

  // 값 검사를 먼저 끝낸 뒤에 바꾼다 (중간에 실패하면 아무것도 바뀌지 않도록)
  final newStatus =
      (status == null || status.trim().isEmpty) ? null : normalizeStatus(status);
  final newTitle = (title == null || title.trim().isEmpty) ? null : title.trim();

  if (newTitle != null) target.title = newTitle;
  if (newStatus != null) target.status = newStatus;
  saveCases(file, cases);
  return target;
}
