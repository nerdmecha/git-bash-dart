import 'dart:io';

import 'package:git_bash_dart/qa_store.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory tempDir;
  late Directory originalCwd;

  // 각 테스트는 임시 폴더를 작업 폴더로 삼아 실제 qa_tests 를 건드리지 않는다.
  setUp(() {
    originalCwd = Directory.current;
    tempDir = Directory.systemTemp.createTempSync('qa_store_test');
    Directory.current = tempDir;
  });

  tearDown(() {
    Directory.current = originalCwd;
    tempDir.deleteSync(recursive: true);
  });

  test('normalizeFileName 은 .csv 를 붙이고 잘못된 이름을 막는다', () {
    expect(normalizeFileName(' 로그인 '), '로그인.csv');
    expect(normalizeFileName('a.CSV'), 'a.CSV');
    expect(() => normalizeFileName(''), throwsA(isA<QaException>()));
    expect(() => normalizeFileName('../x'), throwsA(isA<QaException>()));
    expect(() => normalizeFileName('a/b'), throwsA(isA<QaException>()));
    expect(() => normalizeFileName('.hidden'), throwsA(isA<QaException>()));
  });

  test('새 파일은 BOM + 헤더만 있고, 같은 이름은 다시 만들 수 없다', () {
    final file = createTestFile('건반');
    expect(p.basename(file.path), '건반.csv');
    // readAsString 은 BOM 을 지우므로 바이트로 확인한다.
    final bytes = file.readAsBytesSync();
    expect(bytes.take(3), [0xEF, 0xBB, 0xBF]);
    expect(file.readAsStringSync(), 'ID,테스트 항목,결과');
    expect(loadCases(file), isEmpty);
    expect(() => createTestFile('건반.csv'), throwsA(isA<QaException>()));
    expect(listTestFiles().map((f) => p.basename(f.path)), ['건반.csv']);
  });

  test('추가/수정 내용이 파일에 저장되고 다시 읽힌다', () {
    final file = createTestFile('t');
    final cases = loadCases(file);
    addCase(file, cases, '소리, "따옴표" 포함', 'pass');
    addCase(file, cases, '두 번째', 'FAIL');
    updateCase(file, cases, 2, title: '', status: 'blocked');

    final reloaded = loadCases(file);
    expect(reloaded.map((c) => c.toJson()), [
      {'id': 1, 'title': '소리, "따옴표" 포함', 'status': 'PASS'},
      {'id': 2, 'title': '두 번째', 'status': 'BLOCKED'},
    ]);
  });

  test('잘못된 결과 값이면 아무것도 바뀌지 않는다', () {
    final file = createTestFile('t');
    final cases = loadCases(file);
    addCase(file, cases, 'a', 'PASS');
    expect(() => addCase(file, cases, 'b', 'SKIP'), throwsA(isA<QaException>()));
    expect(() => updateCase(file, cases, 1, title: '바뀜', status: 'X'),
        throwsA(isA<QaException>()));
    expect(loadCases(file).single.title, 'a');
  });

  test('잘못된 행은 건너뛰고, 새 ID 는 최대 ID + 1', () {
    final file = File(p.join(testsDir().path, 'hand.csv'))
      ..writeAsStringSync('﻿ID,테스트 항목,결과\r\n'
          '7,정상,PASS\r\n'
          'x,ID 잘못,PASS\r\n'
          '8,결과 잘못,SKIP\r\n');
    final skipped = <List<dynamic>>[];
    final cases = loadCases(file, onSkip: skipped.add);
    expect(cases.map((c) => c.id), [7]);
    expect(skipped, hasLength(2));
    expect(addCase(file, cases, '새 항목', 'FAIL').id, 8);
  });

  test('QaStats PASS 비율은 BLOCKED 를 제외한다', () {
    final stats = QaStats([
      TestCase(1, 'a', 'PASS'),
      TestCase(2, 'b', 'FAIL'),
      TestCase(3, 'c', 'BLOCKED'),
      TestCase(4, 'd', 'PASS'),
    ]);
    expect(stats.total, 4);
    expect(stats.blocked, 1);
    expect(stats.passRate, closeTo(66.67, 0.01));
    expect(QaStats([]).passRate, 0.0);
  });
}
