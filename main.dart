import 'dart:io';
import 'dart:convert';
import 'package:csv/csv.dart';

// QA 테스트 케이스
class TestCase {
  final int id;
  final String title;
  final String status;

  TestCase(this.id, this.title, this.status);
}

void main() {
  stdout.encoding = utf8;
  // 예시 데이터 (실제 테스트 결과 X)
  final cases = <TestCase>[
    TestCase(1, '건반 입력 시 소리 출력', 'PASS'),
    TestCase(2, '빠른 연타 시 소리 누락 확인', 'FAIL'),
    TestCase(3, '앱 재실행 후 설정 유지', 'BLOCKED'),
  ];

  while (true) {
    print('\n===== QA 테스트 관리 =====');
    print('1. 테스트 결과 조회');
    print('2. 테스트 케이스 추가');
    print('3. 테스트 통계');
    print('4. CSV 파일 저장');
    print('0. 종료');
    stdout.write('선택: ');

    final choice = stdin.readLineSync();

    switch (choice) {
      case '1':
        print('\n[테스트 결과]');
        for (final item in cases) {
          print('${item.id}. ${item.title} - ${item.status}');
        }
        break;

      case '2':
        stdout.write('테스트 이름: ');
        final title = stdin.readLineSync(encoding: utf8)?.trim() ?? '';

        if (title.isEmpty) {
          print('테스트 이름을 입력하세요.');
          break;
        }

        stdout.write('결과 (PASS/FAIL/BLOCKED): ');
        final status =
            stdin.readLineSync()?.trim().toUpperCase() ?? '';

        if (!['PASS', 'FAIL', 'BLOCKED'].contains(status)) {
          print('올바른 결과를 입력하세요.');
          break;
        }

        final id = cases.length + 1;
        cases.add(TestCase(id, title, status));
        print('테스트 케이스가 추가되었습니다.');
        break;

      case '3':
        final total = cases.length;
        final passed =
            cases.where((item) => item.status == 'PASS').length;
        final failed =
            cases.where((item) => item.status == 'FAIL').length;
        final blocked =
            cases.where((item) => item.status == 'BLOCKED').length;

        final executed = passed + failed;
        final passRate = executed == 0
            ? 0.0
            : passed / executed * 100;

        print('\n[테스트 통계]');
        print('전체: $total');
        print('PASS: $passed');
        print('FAIL: $failed');
        print('BLOCKED: $blocked');
        print('실행된 테스트 기준 PASS 비율: '
            '${passRate.toStringAsFixed(1)}%');
        break;

      case '4':
        final rows = <List<dynamic>>[
          ['ID', '테스트 항목', '결과'],
          for (final item in cases)
            [item.id, item.title, item.status],
        ];

        final csv = const ListToCsvConverter().convert(rows);
        File('qa_results.csv').writeAsStringSync('\uFEFF$csv');
        print('qa_results.csv 저장 완료!');
        break;

      case '0':
        print('프로그램을 종료합니다.');
        return;

      default:
        print('올바른 번호를 입력하세요.');
    }
  }
}