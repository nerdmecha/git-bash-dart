# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project overview

A small Dart (SDK `^3.14.1`) practice/debugging project (README: used with VS Code, Sourcetree, Git Bash and Claude Code). The real application is a Korean-language single-list to-do app (할일 목록) with routines (repeating items) and a completion history, aimed at non-technical users. It has three front ends over shared logic in `lib/todo_store.dart` and `lib/routine_log.dart`:

- terminal menu — `main.dart`
- local web UI — `server.dart` + `web/`
- Flutter Windows desktop app — `flutter_app/` (MVP: view, add, check off; edit/delete/repeat/history screens not built yet)

## Commands

```bash
dart pub get                      # install dependencies (csv, path; dev: lints, test)
dart run main.dart                # terminal version
dart run server.dart              # web UI at http://localhost:8080 (opens browser); args: [port] [--no-open]
dart analyze                      # lint (package:lints/recommended.yaml)
dart format .
dart test                         # all tests
dart test test/routine_log_test.dart
dart test test/todo_store_test.dart --name 통계   # single test by name substring
```

Flutter app (uses the Flutter SDK at `C:\flutter`; its own `pubspec.yaml`, analysis and tests):

```bash
cd flutter_app
flutter pub get
flutter run -d windows            # debug run (first build takes ~1 min)
flutter analyze
flutter test                      # widget tests
flutter build windows             # release exe → build/windows/x64/runner/Release/
```

`main.dart` and `server.dart` live in the repo root and resolve `todo-lists.csv`, `routine-log.csv` and `web/` relative to the current working directory — run them from the repo root. `.vscode/launch.json` has a launch config for each.

## Architecture

**Data = two CSV files in the repo root (user data, also edited by hand / in Excel).** There is no in-memory state between operations: every terminal action and every HTTP request re-opens the files.

- `todo-lists.csv` — `ID,할일,완료,중요도,마감일,메모,반복`. Owned by `TodoList` (`lib/todo_store.dart`). Every `add`/`update`/`delete` rewrites the whole file, prefixed with a UTF-8 BOM (`utf8Bom`) so Excel shows Korean correctly. Older 6-column files still load (missing cells are padded).
- `routine-log.csv` — `완료일,시각,ID,할일,예정일,반복`. Owned by `RoutineLog` (`lib/routine_log.dart`). Append-only: `add` writes one row at the end (inserting a newline first if Excel left none) and never rewrites the file.

Both loaders are lenient: unreadable rows are skipped and bad field values fall back to defaults, each reported through an `onWarning` callback (shown by both UIs). Skipped/corrected rows are lost/normalized on the next rewrite of `todo-lists.csv`. User-facing errors are `TodoException` with Korean messages (server maps them to HTTP 400).

**Routine flow (spans store → log → server → UI):**
- `Repeat` (in `todo_store.dart`) is a set of `DateTime.weekday` numbers; `Repeat.parse` accepts loose input (`월수금`, `매주 월요일, 수요일`, `평일`…) and `label` is the canonical form stored in CSV (`매일`, `평일`, `주말`, `매주 월,수,금`).
- A repeating item always has a due date (defaults to the first matching day on/after today).
- `TodoList.update(done: true)` on a repeating item does **not** mark it done: it appends a `RoutineRecord` (with 예정일 = the due date just completed) to `routine-log.csv` and moves `due` to `Repeat.nextDue` — the later of "first matching day after the old due" and "first matching day on/after today", so overdue routines catch up instead of staying in the past. Consequently routines never count toward "완료" stats.
- New item IDs are `max(item IDs, IDs in routine-log.csv) + 1`, so a deleted routine's ID is never reused and histories don't merge.
- `RoutineLog.summarize(items)` builds per-routine cards: existing routines first (even with 0 records), then log-only routines (`active: false`); counts for this week (Monday start), this month, total.

**Server (`server.dart`):** plain `dart:io` `HttpServer` on loopback. `/` and other static paths serve only `.html/.css/.js` inside `web/` (path-traversal checked, `Cache-Control: no-cache`, so web edits show on refresh without restart). JSON API: `GET/POST /api/todos`, `PUT/DELETE /api/todos/<id>` (`PUT` fields: `null`/absent = keep, `''` clears `due`/`memo`/`repeat`), `GET /api/history`. Responses include the server's `today` so the UI's overdue/date logic matches the server's local date.

**Web (`web/`):** no build step; `app.js` is a plain script (not a module) loaded at the end of `<body>`. Two views switched by URL hash — to-do (default) and `#history` — each re-fetching when shown. `repeatPicker()` builds the repeat control shared by the add form and the inline edit form. User text is rendered via DOM/`textContent`, never `innerHTML`; keep the real `<input type=checkbox>`/`<button>`/`<label>` elements and `aria-*` labels (keyboard/screen-reader use is intentional).

**Flutter (`flutter_app/`):** a separate Flutter package that depends on the root package via `git_bash_dart: path: ..` and reuses `TodoList`/`RoutineLog` directly — don't reimplement data logic there. Display order uses `compareForDisplay` from `todo_store.dart`; `web/app.js` `compareItems` is a JS copy of the same rule, so change both together.
- `lib/data_location.dart` picks the data folder: env `TODO_DATA_DIR`, else walks up from the cwd and then from the exe's folder to the repo root (the dir whose `pubspec.yaml` has `name: git_bash_dart`), else cwd. So during development all three front ends share the root CSVs.
- `lib/todo_page.dart` re-opens the CSV on screen open, on the refresh button, and after every change (`_change` wraps `TodoException`/`FileSystemException` into SnackBars, e.g. when Excel locks the file). It uses `package:material_ui/material_ui.dart` (this Flutter version's Material import), not `package:flutter/material.dart`.
- The root `analysis_options.yaml` excludes `flutter_app/**` (root `dart analyze` can't resolve Flutter packages); analyze it with `flutter analyze`.
- The root `pubspec.yaml` SDK constraint must stay satisfiable by Flutter's bundled Dart (currently 3.14.0), or `flutter pub get` fails on the path dependency.

## Gotchas

- **Tests must not change `Directory.current`.** Test files run concurrently in one process; a cwd race once made tests overwrite the real root CSVs. Tests pass explicit temp paths (`TodoList.open(path:, logPath:)`, `RoutineLog.open(path:)`). Store methods take optional `today`/`at` for deterministic dates.
- The Write/Edit tools turn a U+FEFF escape sequence typed into source into a literal invisible BOM character. In Dart use `utf8Bom` (`String.fromCharCode(0xFEFF)`) instead of writing the escape.
- Dart's `readAsString` strips a leading BOM; check BOM presence via `readAsBytesSync()`.
- Keep `flutter_app/windows/runner/*.cpp` ASCII-only. There is no `/utf-8` compiler flag, and on a Korean-locale (CP949) MSVC UTF-8 Korean even in a `//` comment can corrupt the next line. The Korean window title in `main.cpp` is written as `\x` UTF-16 code units.
- Flutter widget tests: the default test view is 800×600, so `ListView` items below the fold aren't built — enlarge `tester.view.physicalSize` when asserting on them. Finish tests that show a SnackBar by pumping past its timer. `LinearProgressIndicator.semanticsValue` must be numeric (a non-number throws a semantics assertion).
- User-facing strings and comments are Korean; keep UI text plain and friendly. `main.dart` sets `stdout.encoding = utf8` and reads stdin with `encoding: utf8` for Korean in Windows terminals — preserve this when touching I/O.
- When testing the API from Git Bash on Windows, Korean in `curl -d '...'` is not sent as UTF-8 (server replies "요청 형식이 올바르지 않습니다."); send the body from a UTF-8 file with `--data-binary @file`, or use Python `urllib`.
