// 할일 목록 - Flutter 윈도우 데스크톱 버전
// 실행: cd flutter_app && flutter run -d windows
// 데이터는 저장소 루트의 todo-lists.csv / routine-log.csv 를 웹·터미널 버전과 같이 쓴다.
import 'package:material_ui/material_ui.dart';

import 'data_location.dart';
import 'todo_page.dart';

void main() {
  runApp(TodoApp(location: DataLocation.resolve()));
}

class TodoApp extends StatelessWidget {
  const TodoApp({super.key, required this.location});

  final DataLocation location;

  // 웹 버전과 같은 파란 계열
  static const _seedColor = Color(0xFF3B5BDB);

  ThemeData _theme(Brightness brightness) => ThemeData(
    colorScheme: ColorScheme.fromSeed(
      seedColor: _seedColor,
      brightness: brightness,
    ),
    // Windows 기본 글꼴(Segoe UI)에는 한글이 없으므로 맑은 고딕을 쓴다.
    fontFamily: 'Malgun Gothic',
  );

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '할일 목록',
      debugShowCheckedModeBanner: false,
      theme: _theme(Brightness.light),
      darkTheme: _theme(Brightness.dark),
      themeMode: ThemeMode.system,
      home: TodoPage(location: location),
    );
  }
}
