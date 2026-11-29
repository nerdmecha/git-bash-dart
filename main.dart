// QA 테스트 관리 - 터미널 버전
// 웹 UI 버전은 server.dart 를 실행한다.
import 'dart:io';
import 'dart:convert';

import 'package:git_bash_dart/qa_store.dart';
import 'package:path/path.dart' as p;

String readInput(String prompt) {
  stdout.write(prompt);
  return stdin.readLineSync(encoding: utf8)?.trim() ?? '';
}

void printCases(List<TestCase> cases) {
  if (cases.isEmpty) {
    print('등록된 테스트 케이스가 없습니다.');
    return;
  }
  for (final item in cases) {
    print('${item.id}. ${item.title} - ${item.status}');
  }
}

// 파일 목록을 보여주고 번호로 하나를 고른다. 취소하면 null.
File? selectTestFile() {
  final files = listTestFiles();
  if (files.isEmpty) {
    print('$testsDirName 폴더에 테스트 파일이 없습니다. 먼저 새 파일을 만드세요.');
    return null;
  }

  print('\n[테스트 파일 목록]');
  for (var i = 0; i < files.length; i++) {
    print('${i + 1}. ${p.basename(files[i].path)}');
  }

  final input = readInput('열 파일 번호 (취소하려면 Enter): ');
  if (input.isEmpty) return null;

  final index = int.tryParse(input);
  if (index == null || index < 1 || index > files.length) {
    print('올바른 번호를 입력하세요.');
    return null;
  }
  return files[index - 1];
}

// 새 테스트 파일(헤더만 있는 빈 CSV)을 만든다. 실패하면 null.
File? promptCreateTestFile() {
  final name = readInput('새 테스트 파일 이름 (예: 로그인_테스트): ');
  try {
    final file = createTestFile(name);
    print('$testsDirName/${p.basename(file.path)} 파일을 만들었습니다.');
    return file;
  } on QaException catch (e) {
    print(e.message);
    return null;
  }
}

// 선택한 테스트 파일 하나를 다루는 메뉴
void manageTestFile(File file) {
  final fileName = p.basename(file.path);
  final cases =
      loadCases(file, onSkip: (row) => print('잘못된 행을 건너뜁니다: $row'));

  while (true) {
    print('\n===== $fileName =====');
    print('1. 테스트 결과 조회');
    print('2. 테스트 케이스 추가');
    print('3. 테스트 케이스 수정');
    print('4. 테스트 통계');
    print('0. 파일 목록으로 돌아가기');

    final choice = readInput('선택: ');

    try {
      switch (choice) {
        case '1':
          print('\n[테스트 결과]');
          printCases(cases);
          break;

        case '2':
          final title = readInput('테스트 이름: ');
          if (title.isEmpty) {
            print('테스트 이름을 입력하세요.');
            break;
          }
          final status = readInput('결과 (PASS/FAIL/BLOCKED): ');
          addCase(file, cases, title, status);
          print('테스트 케이스가 추가되어 $fileName 에 저장되었습니다.');
          break;

        case '3':
          if (cases.isEmpty) {
            print('수정할 테스트 케이스가 없습니다.');
            break;
          }

          print('\n[테스트 결과]');
          printCases(cases);

          final id = int.tryParse(readInput('수정할 테스트 ID: '));
          final matches = cases.where((item) => item.id == id);
          if (id == null || matches.isEmpty) {
            print('해당 ID의 테스트 케이스가 없습니다.');
            break;
          }
          final target = matches.first;

          final newTitle =
              readInput('새 테스트 이름 (그대로 두려면 Enter) [${target.title}]: ');
          final newStatus = readInput(
            '새 결과 PASS/FAIL/BLOCKED (그대로 두려면 Enter) [${target.status}]: ',
          );

          updateCase(file, cases, id, title: newTitle, status: newStatus);
          print('테스트 케이스가 수정되어 $fileName 에 저장되었습니다.');
          break;

        case '4':
          final stats = QaStats(cases);
          print('\n[테스트 통계]');
          print('전체: ${stats.total}');
          print('PASS: ${stats.passed}');
          print('FAIL: ${stats.failed}');
          print('BLOCKED: ${stats.blocked}');
          print('실행된 테스트 기준 PASS 비율: '
              '${stats.passRate.toStringAsFixed(1)}%');
          break;

        case '0':
          return;

        default:
          print('올바른 번호를 입력하세요.');
      }
    } on QaException catch (e) {
      print(e.message);
    }
  }
}

void main() {
  stdout.encoding = utf8;

  while (true) {
    print('\n===== QA 테스트 관리 =====');
    print('1. 테스트 파일 열기');
    print('2. 새 테스트 파일 만들기');
    print('0. 종료');

    final choice = readInput('선택: ');

    switch (choice) {
      case '1':
        final file = selectTestFile();
        if (file != null) manageTestFile(file);
        break;

      case '2':
        final file = promptCreateTestFile();
        if (file != null) manageTestFile(file);
        break;

      case '0':
        print('프로그램을 종료합니다.');
        return;

      default:
        print('올바른 번호를 입력하세요.');
    }
  }
}
