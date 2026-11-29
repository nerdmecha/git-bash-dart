// 할일 파일(todo-lists.csv)과 루틴 기록 파일(routine-log.csv)이 있는 폴더 찾기.
//
// 개발 중에는 저장소 루트의 파일을 웹/터미널 버전과 같이 쓴다.
// flutter run 은 flutter_app/ 에서, 빌드한 exe 는 flutter_app/build/... 에서 실행되므로
// 위쪽 폴더로 올라가며 저장소 루트(이름이 git_bash_dart 인 pubspec.yaml 이 있는 곳)를 찾는다.
import 'dart:io';

import 'package:git_bash_dart/routine_log.dart';
import 'package:git_bash_dart/todo_store.dart';

class DataLocation {
  final String dir;

  const DataLocation(this.dir);

  String get todoPath => '$dir${Platform.pathSeparator}$todoFileName';
  String get logPath => '$dir${Platform.pathSeparator}$routineLogFileName';

  // 찾는 순서:
  //  1. 환경 변수 TODO_DATA_DIR (다른 폴더의 파일을 쓰고 싶을 때)
  //  2. 현재 폴더에서 위로 올라가며 찾은 저장소 루트
  //  3. 실행 파일(exe) 폴더에서 위로 올라가며 찾은 저장소 루트
  //  4. 못 찾으면 현재 폴더
  static DataLocation resolve() {
    final fromEnv = Platform.environment['TODO_DATA_DIR'];
    if (fromEnv != null && fromEnv.trim().isNotEmpty) {
      return DataLocation(Directory(fromEnv.trim()).absolute.path);
    }
    final starts = [
      Directory.current,
      File(Platform.resolvedExecutable).parent,
    ];
    for (final start in starts) {
      final root = _findRepoRoot(start);
      if (root != null) return DataLocation(root.path);
    }
    return DataLocation(Directory.current.absolute.path);
  }

  static Directory? _findRepoRoot(Directory start) {
    final isRootPubspec = RegExp(
      r'^name:\s*git_bash_dart\s*$',
      multiLine: true,
    );
    var dir = start.absolute;
    while (true) {
      final pubspec = File('${dir.path}${Platform.pathSeparator}pubspec.yaml');
      if (pubspec.existsSync() &&
          isRootPubspec.hasMatch(pubspec.readAsStringSync())) {
        return dir;
      }
      final parent = dir.parent;
      if (parent.path == dir.path) return null; // 드라이브 맨 위까지 올라감
      dir = parent;
    }
  }
}
