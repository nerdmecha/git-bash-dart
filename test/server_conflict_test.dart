import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:git_bash_dart/todo_store.dart';
import 'package:test/test.dart';

void main() {
  test('API는 오래된 수정과 삭제를 409로 거부하고 최신 요청만 저장한다', () async {
    final dir = Directory.systemTemp.createTempSync('todo_api_conflict_');
    final client = HttpClient();
    Process? server;
    try {
      Directory('${dir.path}/web').createSync();
      File('${dir.path}/web/index.html').writeAsStringSync('test');
      final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = socket.port;
      await socket.close();
      server = await Process.start(Platform.resolvedExecutable, [
        '--packages=${Directory.current.path}/.dart_tool/package_config.json',
        '${Directory.current.path}/server.dart',
        '$port',
        '--no-open',
      ], workingDirectory: dir.path);
      server.stderr.transform(utf8.decoder).listen(print);
      final ready = Completer<void>();
      server.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) {
            if (line.contains('http://localhost:') && !ready.isCompleted) {
              ready.complete();
            }
          });
      await ready.future.timeout(const Duration(seconds: 20));

      Future<(int, Map<String, dynamic>)> request(
        String method,
        String path, [
        Map<String, dynamic>? body,
      ]) async {
        final req = await client.openUrl(
          method,
          Uri.parse('http://127.0.0.1:$port$path'),
        );
        if (body != null) {
          req.headers.contentType = ContentType.json;
          req.write(jsonEncode(body));
        }
        final response = await req.close();
        final data = jsonDecode(
          await utf8.decoder.bind(response).join(),
        ) as Map<String, dynamic>;
        return (response.statusCode, data);
      }

      expect((await request('POST', '/api/todos', {'title': '기존'})).$1, 201);
      final original = (await request('GET', '/api/todos')).$2['items'][0];
      final other = TodoList.open(
        path: '${dir.path}/todo-lists.csv',
        logPath: '${dir.path}/routine-log.csv',
      );
      other.update(1, title: '다른 화면의 수정');
      other.add('다른 화면의 추가');
      for (final method in ['PUT', 'DELETE']) {
        final response = await request(method, '/api/todos/1', {
          'title': '오래된 수정',
          'expectedRevision': original['revision'],
        });
        expect(response.$1, 409);
      }
      expect(
        (await request('PUT', '/api/todos/1', {'title': '검증 없이 수정'})).$1,
        400,
      );
      final latest = (await request('GET', '/api/todos')).$2['items'];
      expect(latest[0]['title'], '다른 화면의 수정');
      expect(latest[1]['title'], '다른 화면의 추가');
      expect(
        (await request('PUT', '/api/todos/1', {
          'title': '최신 화면의 수정',
          'expectedRevision': latest[0]['revision'],
        })).$1,
        200,
      );
      final updated = (await request('GET', '/api/todos')).$2['items'][0];
      expect(
        (await request('DELETE', '/api/todos/1', {
          'expectedRevision': updated['revision'],
        })).$1,
        200,
      );
      expect((await request('GET', '/api/todos')).$2['items'], hasLength(1));
    } finally {
      client.close(force: true);
      if (server != null) {
        server.kill();
        await server.exitCode;
      }
      dir.deleteSync(recursive: true);
    }
  });
}
