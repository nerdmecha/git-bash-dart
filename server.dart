// QA 테스트 관리 - 웹 UI 서버
// 실행: dart run server.dart [포트] [--no-open]
// 브라우저에서 http://localhost:8080 을 연다. 데이터는 qa_tests/*.csv 에 저장된다.
import 'dart:convert';
import 'dart:io';

import 'package:git_bash_dart/qa_store.dart';
import 'package:path/path.dart' as p;

const defaultPort = 8080;
const indexHtmlPath = 'web/index.html';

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
    print('포트 $port 를 사용할 수 없습니다. 다른 포트를 지정하세요: '
        'dart run server.dart 8081');
    exitCode = 1;
    return;
  }

  final url = 'http://localhost:$port';
  print('QA 테스트 관리 UI 실행 중: $url');
  print('테스트 파일 폴더: ${p.absolute(testsDir().path)}');
  print('종료하려면 Ctrl+C');
  if (openBrowser) _openInBrowser(url);

  await for (final request in server) {
    try {
      await _handle(request);
    } on QaException catch (e) {
      await _sendJson(request, HttpStatus.badRequest, {'error': e.message});
    } on FormatException {
      await _sendJson(
          request, HttpStatus.badRequest, {'error': '요청 형식이 올바르지 않습니다.'});
    } catch (e) {
      print('오류: $e');
      await _sendJson(request, HttpStatus.internalServerError,
          {'error': '서버 오류가 발생했습니다: $e'});
    }
  }
}

// API 목록
//   GET  /api/files                       파일 목록 + 통계
//   POST /api/files            {name}     새 테스트 파일 만들기
//   GET  /api/files/<파일>                 테스트 케이스 + 통계
//   POST /api/files/<파일>/cases {title, status}   테스트 케이스 추가
//   PUT  /api/files/<파일>/cases/<id> {title?, status?}  테스트 케이스 수정
Future<void> _handle(HttpRequest request) async {
  final segments = request.uri.pathSegments;
  final method = request.method;

  if (segments.isEmpty || request.uri.path == '/index.html') {
    if (method != 'GET') return _notAllowed(request);
    request.response.headers.contentType = ContentType.html;
    request.response.write(File(indexHtmlPath).readAsStringSync(encoding: utf8));
    await request.response.close();
    return;
  }

  if (segments.first != 'api' || segments.length < 2 || segments[1] != 'files') {
    return _sendJson(request, HttpStatus.notFound, {'error': '없는 주소입니다.'});
  }

  // /api/files
  if (segments.length == 2) {
    if (method == 'GET') {
      final files = [
        for (final file in listTestFiles())
          {
            'name': p.basename(file.path),
            'stats': QaStats(loadCases(file)).toJson(),
          }
      ];
      return _sendJson(request, HttpStatus.ok, {'files': files});
    }
    if (method == 'POST') {
      final body = await _readJson(request);
      final file = createTestFile(_string(body['name']));
      return _sendJson(
          request, HttpStatus.created, {'name': p.basename(file.path)});
    }
    return _notAllowed(request);
  }

  final file = _findFile(segments[2]);
  if (file == null) {
    return _sendJson(
        request, HttpStatus.notFound, {'error': '${segments[2]} 파일이 없습니다.'});
  }

  // /api/files/<파일>
  if (segments.length == 3) {
    if (method != 'GET') return _notAllowed(request);
    final skipped = <String>[];
    final cases = loadCases(file, onSkip: (row) => skipped.add(row.join(',')));
    return _sendJson(request, HttpStatus.ok, {
      'name': p.basename(file.path),
      'cases': [for (final item in cases) item.toJson()],
      'stats': QaStats(cases).toJson(),
      'skippedRows': skipped,
    });
  }

  if (segments[3] != 'cases') {
    return _sendJson(request, HttpStatus.notFound, {'error': '없는 주소입니다.'});
  }

  final cases = loadCases(file);

  // /api/files/<파일>/cases
  if (segments.length == 4) {
    if (method != 'POST') return _notAllowed(request);
    final body = await _readJson(request);
    final item =
        addCase(file, cases, _string(body['title']), _string(body['status']));
    return _sendJson(request, HttpStatus.created, item.toJson());
  }

  // /api/files/<파일>/cases/<id>
  if (segments.length == 5) {
    if (method != 'PUT') return _notAllowed(request);
    final id = int.tryParse(segments[4]);
    if (id == null) throw QaException('ID는 숫자여야 합니다.');
    final body = await _readJson(request);
    final item = updateCase(file, cases, id,
        title: _optString(body['title']), status: _optString(body['status']));
    return _sendJson(request, HttpStatus.ok, item.toJson());
  }

  return _sendJson(request, HttpStatus.notFound, {'error': '없는 주소입니다.'});
}

File? _findFile(String name) {
  try {
    return findTestFile(name);
  } on QaException {
    return null;
  }
}

String _string(Object? value) => value is String ? value : '';
String? _optString(Object? value) => value is String ? value : null;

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

Future<void> _notAllowed(HttpRequest request) => _sendJson(
    request, HttpStatus.methodNotAllowed, {'error': '지원하지 않는 요청입니다.'});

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
