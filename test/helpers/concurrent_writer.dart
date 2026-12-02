import 'dart:convert';
import 'dart:io';

import 'package:git_bash_dart/todo_store.dart';

Future<void> main(List<String> args) async {
  final list = TodoList.open(path: args[0], logPath: args[1]);
  final holdLock = args[2] == '--hold-lock';
  final lock = holdLock
      ? File('${args[0]}.lock').openSync(mode: FileMode.append)
      : null;
  lock?.lockSync();
  stdout.writeln('ready');
  await stdin.transform(utf8.decoder).transform(const LineSplitter()).first;
  try {
    if (!holdLock) list.add(args[2]);
  } on TodoConflictException {
    exitCode = 2;
  } finally {
    lock?.closeSync();
  }
}
