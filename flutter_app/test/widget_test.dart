import 'dart:io';

import 'package:flutter_app/data_location.dart';
import 'package:flutter_app/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:git_bash_dart/routine_log.dart';
import 'package:git_bash_dart/todo_store.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late Directory dir;
  late DataLocation location;

  // 각 테스트는 임시 폴더의 파일만 쓴다 (저장소 루트의 실제 데이터는 건드리지 않음)
  setUp(() {
    dir = Directory.systemTemp.createTempSync('flutter_todo_test');
    location = DataLocation(dir.path);
  });

  tearDown(() => dir.deleteSync(recursive: true));

  void writeTodos(List<String> rows) {
    File(location.todoPath).writeAsStringSync(
      '${utf8Bom}ID,할일,완료,중요도,마감일,메모,반복\r\n${rows.join('\r\n')}\r\n',
    );
  }

  // 스낵바 타이머가 남지 않도록 화면을 정리한다
  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  }

  Finder tileOf(String title) => find.ancestor(
    of: find.text(title),
    matching: find.byType(CheckboxListTile),
  );

  testWidgets('빈 목록에서 할일을 추가하고 완료 체크하면 파일에 저장된다', (tester) async {
    await tester.pumpWidget(TodoApp(location: location));
    expect(find.text('아직 할일이 없습니다. 아래에서 추가해 보세요.'), findsOneWidget);
    expect(File(location.todoPath).existsSync(), isTrue);

    // 빈 내용은 추가되지 않음
    await tester.tap(find.text('추가'));
    await tester.pump();
    expect(find.text('할일 내용을 입력하세요.'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '장보기');
    await tester.testTextInput.receiveAction(TextInputAction.done); // Enter
    await tester.pump();
    expect(tileOf('장보기'), findsOneWidget);
    expect(File(location.todoPath).readAsStringSync(), contains('1,장보기,N,보통'));
    expect(find.text('1개 중 0개 완료 · 남은 일 1개'), findsOneWidget);

    await tester.tap(tileOf('장보기'));
    await tester.pump();
    expect(find.text('완료한 일 1개'), findsOneWidget);
    expect(find.text('할일 1개를 모두 끝냈습니다!'), findsOneWidget);
    expect(File(location.todoPath).readAsStringSync(), contains('1,장보기,Y,보통'));

    // 다시 누르면 완료 취소
    await tester.tap(tileOf('장보기'));
    await tester.pump();
    expect(find.text('완료한 일 1개'), findsNothing);
    await finish(tester);
  });

  testWidgets('정렬: 남은 일(마감일 → 중요도 → ID) 먼저, 완료한 일은 아래', (tester) async {
    writeTodos([
      '1,끝난 일,Y,높음,2000-01-01,,',
      '2,마감 없음,N,보통,,,',
      '3,나중 마감,N,보통,2099-12-31,,',
      '4,같은 날 보통,N,보통,2099-01-01,,',
      '5,같은 날 높음,N,높음,2099-01-01,,',
      '6,밀린 일,N,낮음,2000-01-01,메모입니다,',
    ]);
    // 기본 테스트 창(800x600)은 작아서 아래 항목이 그려지지 않으므로 키운다
    tester.view.physicalSize = const Size(1000, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(TodoApp(location: location));

    final order = ['밀린 일', '같은 날 높음', '같은 날 보통', '나중 마감', '마감 없음', '끝난 일'];
    final ys = [for (final t in order) tester.getTopLeft(find.text(t)).dy];
    for (var i = 1; i < ys.length; i++) {
      expect(
        ys[i],
        greaterThan(ys[i - 1]),
        reason: '${order[i - 1]} → ${order[i]}',
      );
    }
    expect(find.textContaining('일 지남'), findsOneWidget);
    expect(find.text('메모입니다'), findsOneWidget);
    expect(find.textContaining('기한 지남 1개'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('반복 할일을 체크하면 다음 날짜로 넘어가고 루틴 기록이 남는다', (tester) async {
    writeTodos(['1,영양제 먹기,N,보통,${todayString()},,매일']);
    await tester.pumpWidget(TodoApp(location: location));
    expect(find.text('오늘까지'), findsOneWidget);

    await tester.tap(tileOf('영양제 먹기'));
    await tester.pump();

    // 완료 목록으로 가지 않고 내일로 넘어감
    expect(find.text('완료한 일 1개'), findsNothing);
    expect(find.text('내일까지'), findsOneWidget);
    expect(find.textContaining("'영양제 먹기' 완료! 다음: 내일까지"), findsOneWidget);
    final log = RoutineLog.open(path: location.logPath);
    expect(log.records.single.title, '영양제 먹기');
    expect(log.records.single.due, todayString());
    await finish(tester);
  });

  testWidgets('새로고침하면 다른 곳(웹 버전 등)에서 바뀐 파일을 다시 읽는다', (tester) async {
    await tester.pumpWidget(TodoApp(location: location));
    writeTodos(['1,웹에서 추가함,N,보통,,,']);
    expect(find.text('웹에서 추가함'), findsNothing);

    await tester.tap(find.byTooltip('새로고침 (파일 다시 읽기)'));
    await tester.pump();
    expect(find.text('웹에서 추가함'), findsOneWidget);
    expect(find.text('파일을 다시 읽었습니다.'), findsOneWidget);
    await finish(tester);
  });

  test('저장소 루트를 찾아 데이터 파일 경로를 정한다', () {
    final resolved = DataLocation.resolve();
    // 테스트는 flutter_app/ 에서 실행되므로 한 단계 위가 저장소 루트
    expect(
      File('${resolved.dir}${Platform.pathSeparator}pubspec.yaml')
          .readAsStringSync(),
      contains('name: git_bash_dart'),
    );
    expect(resolved.todoPath, endsWith('todo-lists.csv'));
    expect(resolved.logPath, endsWith('routine-log.csv'));
  });

  testWidgets('헤더 오류는 화면에 안내하고 원본을 보존한다', (tester) async {
    File(location.todoPath).writeAsStringSync('잘못된 헤더');
    await tester.pumpWidget(TodoApp(location: location));
    expect(find.textContaining('CSV 헤더'), findsOneWidget);
    expect(File(location.todoPath).readAsStringSync(), '잘못된 헤더');
    expect(tester.takeException(), isNull);
    await finish(tester);
  });

  testWidgets('완료 기록 저장 실패 시 화면과 마감일을 유지하고 재시도할 수 있다', (tester) async {
    writeTodos(['1,운동,N,보통,${todayString()},,매일']);
    await tester.pumpWidget(TodoApp(location: location));
    final original = File(location.todoPath).readAsBytesSync();
    final blocker = Directory('${location.logPath}.pending')..createSync();
    await tester.tap(tileOf('운동'));
    await tester.pump();
    expect(find.textContaining('할일 파일을 읽거나 저장할 수 없습니다'), findsOneWidget);
    expect(find.text('오늘까지'), findsOneWidget);
    expect(File(location.todoPath).readAsBytesSync(), original);
    expect(File(location.logPath).existsSync(), isFalse);
    blocker.deleteSync();
    await tester.tap(tileOf('운동'));
    await tester.pump();
    expect(find.text('내일까지'), findsOneWidget);
    expect(RoutineLog.open(path: location.logPath).records, hasLength(1));
    expect(tester.takeException(), isNull);
    await finish(tester);
  });

  testWidgets('다른 화면에서 완료한 루틴을 오래된 화면으로 중복 완료하지 않는다', (tester) async {
    writeTodos(['1,운동,N,보통,${todayString()},,매일']);
    await tester.pumpWidget(TodoApp(location: location));
    final other = TodoList.open(
      path: location.todoPath,
      logPath: location.logPath,
    );
    other.update(1, done: true);
    await tester.tap(tileOf('운동'));
    await tester.pump();
    expect(find.textContaining('다른 화면에서 데이터가 변경'), findsOneWidget);
    expect(RoutineLog.open(path: location.logPath).records, hasLength(1));
    expect(find.text('내일까지'), findsOneWidget);
    await finish(tester);
  });
}
