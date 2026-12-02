import 'dart:io';

import 'package:git_bash_dart/csv_storage.dart';
import 'package:git_bash_dart/todo_store.dart';

void main(List<String> args) {
  final storage = CsvStorage(
    args[1],
    onCheckpoint: (checkpoint) {
      if (checkpoint == args[2]) exit(17);
    },
  );
  final list = TodoList.open(path: args[0], logPath: args[1], storage: storage);
  list.update(1, done: true, at: DateTime(2026, 12, 2, 9));
}
