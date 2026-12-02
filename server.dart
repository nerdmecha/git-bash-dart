// 할일 목록 - 웹 UI 서버
// 실행: dart run server.dart [포트] [--no-open]
// 브라우저에서 http://localhost:8080 을 연다. 데이터는 todo-lists.csv 에 저장된다.
import 'dart:convert';
import 'dart:io';

import 'package:git_bash_dart/routine_log.dart';
import 'package:git_bash_dart/todo_store.dart';
import 'package:path/path.dart' as p;

const defaultPort = 8080;
const webDirName = 'web';
const indexHtmlPath = '$webDirName/index.html';

// web 폴더에서 제공하는 정적 파일 종류
final staticContentTypes = {
  '.html': ContentType.html,
  '.css': ContentType('text', 'css', charset: 'utf-8'),
  '.js': ContentType('text', 'javascript', charset: 'utf-8'),
};

Future<void> main(List<String> args) async {
  stdout.encoding = utf8;

  final portArg = args.where((arg) => !arg.startsWith('--')).firstOrNull;
  final port = int.tryParse(portArg ?? '') ?? defaultPort;
  final openBrowser = !args.contains('--no-open');

  if (!File(indexHtmlPath).existsSync()) {
    print('$indexHtmlPath 파일을 찾을 수 없습니다. 프로젝트 폴더에서 실행하세요.');
    exitCode = 1;
    return;
  }

  final HttpServer server;
  try {
    // 내 PC에서만 접속할 수 있도록 localhost 에만 연다.
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
  } on SocketException {
    print(
      '포트 $port 를 사용할 수 없습니다. 다른 포트를 지정하세요: '
      'dart run server.dart 8081',
    );
    exitCode = 1;
    return;
  }

  // 파일이 없으면 여기서 빈 파일을 만든다.
  try {
    TodoList.open();
  } on TodoException catch (e) {
    stderr.writeln(e.message);
    await server.close(force: true);
    exitCode = 1;
    return;
  }

  final url = 'http://localhost:$port';
  print('할일 목록 실행 중: $url');
  print('할일 파일: ${p.absolute(todoFileName)}');
  print('루틴 기록 파일: ${p.absolute(routineLogFileName)}');
  print('종료하려면 Ctrl+C');
  if (openBrowser) _openInBrowser(url);

  await for (final request in server) {
    try {
      await _handle(request);
    } on TodoConflictException catch (e) {
      await _sendJson(request, HttpStatus.conflict, {'error': e.message});
    } on TodoException catch (e) {
      await _sendJson(request, HttpStatus.badRequest, {'error': e.message});
    } on FormatException {
      await _sendJson(request, HttpStatus.badRequest, {
        'error': '요청 형식이 올바르지 않습니다.',
      });
    } catch (e) {
      print('오류: $e');
      await _sendJson(request, HttpStatus.internalServerError, {
        'error': '서버 오류가 발생했습니다: $e',
      });
    }
  }
}

// 주소 목록
//   GET    /, /style.css, /app.js ...        web 폴더의 정적 파일
//   GET    /api/todos                        할일들 + 통계
//   POST   /api/todos {title, priority?, due?, memo?, repeat?}            할일 추가
//   PUT    /api/todos/<id> {title?, done?, priority?, due?, memo?, repeat?}
//          (반복 할일에 done: true 를 보내면 다음 반복 날짜로 넘어간다)  할일 수정
//   DELETE /api/todos/<id>                   할일 삭제
//   GET    /api/history                      완료한 루틴 기록 (최근 것부터) + 루틴별 요약
Future<void> _handle(HttpRequest request) async {
  final segments = request.uri.pathSegments;
  final method = request.method;

  if (segments.isEmpty || segments.first != 'api') {
    if (method != 'GET') return _notAllowed(request);
    return _serveStatic(request, segments);
  }

  if (segments.length == 2 && segments[1] == 'history') {
    if (method != 'GET') return _notAllowed(request);
    final warnings = <String>[];
    final items = TodoList.open(onWarning: warnings.add).items;
    final log = RoutineLog.open(onWarning: warnings.add);
    return _sendJson(request, HttpStatus.ok, {
      'records': [for (final record in log.newestFirst) record.toJson()],
      'summary': [for (final s in log.summarize(items)) s.toJson()],
      'warnings': warnings,
      'today': todayString(),
    });
  }

  if (segments.length < 2 || segments[1] != 'todos') return _notFound(request);

  // 요청마다 파일을 새로 읽는다 (엑셀 등에서 고친 내용도 바로 반영되도록)
  final warnings = <String>[];
  final list = TodoList.open(onWarning: warnings.add);

  // /api/todos
  if (segments.length == 2) {
    if (method == 'GET') {
      return _sendJson(request, HttpStatus.ok, {
        'items': [
          for (final item in list.items)
            {...item.toJson(), 'revision': item.revision},
        ],
        'stats': list.stats.toJson(),
        'warnings': warnings,
        'today': todayString(),
      });
    }
    if (method == 'POST') {
      final body = await _readJson(request);
      final item = list.add(
        _string(body['title']),
        priority: _string(body['priority']),
        due: _string(body['due']),
        memo: _string(body['memo']),
        repeat: _string(body['repeat']),
      );
      return _sendJson(request, HttpStatus.created, item.toJson());
    }
    return _notAllowed(request);
  }

  // /api/todos/<id>
  if (segments.length == 3) {
    final id = int.tryParse(segments[2]);
    if (id == null || !list.items.any((item) => item.id == id)) {
      return _sendJson(request, HttpStatus.notFound, {
        'error': '${segments[2]}번 할일이 없습니다.',
      });
    }
    if (method == 'PUT') {
      final body = await _readJson(request);
      final done = body['done'];
      final item = list.update(
        id,
        title: _optString(body['title']),
        done: done is bool ? done : null,
        priority: _optString(body['priority']),
        due: _optString(body['due']),
        memo: _optString(body['memo']),
        repeat: _optString(body['repeat']),
        expectedRevision: _requiredRevision(body),
      );
      return _sendJson(request, HttpStatus.ok, item.toJson());
    }
    if (method == 'DELETE') {
      final body = await _readJson(request);
      final item = list.delete(id, expectedRevision: _requiredRevision(body));
      return _sendJson(request, HttpStatus.ok, item.toJson());
    }
    return _notAllowed(request);
  }

  return _notFound(request);
}

// web 폴더의 정적 파일(html/css/js)을 보낸다. / 는 index.html.
Future<void> _serveStatic(HttpRequest request, List<String> segments) async {
  final webDir = p.absolute(webDirName);
  final path = segments.isEmpty
      ? p.join(webDir, 'index.html')
      : p.normalize(p.joinAll([webDir, ...segments]));
  final contentType = staticContentTypes[p.extension(path).toLowerCase()];
  final file = File(path);

  // web 폴더 밖(../ 등)이나 허용하지 않은 확장자는 거부한다.
  if (!p.isWithin(webDir, path) || contentType == null || !file.existsSync()) {
    request.response
      ..statusCode = HttpStatus.notFound
      ..headers.contentType = ContentType.text
      ..write('파일을 찾을 수 없습니다.');
    await request.response.close();
    return;
  }

  request.response.headers
    ..contentType = contentType
    // 파일을 고친 뒤 새로고침하면 바로 반영되도록 캐시하지 않는다.
    ..set(HttpHeaders.cacheControlHeader, 'no-cache');
  await request.response.addStream(file.openRead());
  await request.response.close();
}

String _string(Object? value) => value is String ? value : '';
String? _optString(Object? value) => value is String ? value : null;

String _requiredRevision(Map<String, dynamic> body) {
  final revision = body['expectedRevision'];
  if (revision is! String) {
    throw TodoException('최신 목록을 불러온 뒤 expectedRevision과 함께 요청하세요.');
  }
  return revision;
}

Future<Map<String, dynamic>> _readJson(HttpRequest request) async {
  final text = await utf8.decoder.bind(request).join();
  final decoded = jsonDecode(text.isEmpty ? '{}' : text);
  if (decoded is! Map<String, dynamic>) {
    throw const FormatException('JSON 객체가 아닙니다.');
  }
  return decoded;
}

Future<void> _sendJson(HttpRequest request, int status, Object body) async {
  final response = request.response;
  response.statusCode = status;
  response.headers.contentType = ContentType.json;
  response.write(jsonEncode(body));
  await response.close();
}

Future<void> _notFound(HttpRequest request) =>
    _sendJson(request, HttpStatus.notFound, {'error': '없는 주소입니다.'});

Future<void> _notAllowed(HttpRequest request) => _sendJson(
  request,
  HttpStatus.methodNotAllowed,
  {'error': '지원하지 않는 요청입니다.'},
);

void _openInBrowser(String url) {
  // 브라우저를 못 열어도 주소는 위에 출력했으므로 실패는 무시한다.
  if (Platform.isWindows) {
    Process.run('cmd', ['/c', 'start', '', url]).ignore();
  } else if (Platform.isMacOS) {
    Process.run('open', [url]).ignore();
  } else {
    Process.run('xdg-open', [url]).ignore();
  }
}
