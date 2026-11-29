# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project overview

A small Dart (SDK `^3.14.1`) practice/debugging project, used alongside VS Code, Sourcetree and Git Bash. The real application is a Korean-language single-list to-do app (할일 목록) aimed at non-technical users, with two front ends — a terminal menu (`main.dart`) and a local web UI (`server.dart` + `web/`) — sharing `lib/todo_store.dart` and `lib/routine_log.dart`. The rest is the `dart create` console template. (It started as a QA test-case manager; the old data in `qa_tests/` is no longer read by any code.)

## Commands

```bash
dart pub get                      # install dependencies (csv, path; dev: lints, test)
dart run main.dart                # terminal version
dart run server.dart              # web UI at http://localhost:8080 (opens browser); args: [port] [--no-open]
dart run                          # run the template entrypoint bin/git_bash_dart.dart
dart analyze                      # lint (package:lints/recommended.yaml)
dart format .                     # format
dart test                         # run all tests
dart test test/todo_store_test.dart --name 통계   # run a single test by name substring
dart test test/routine_log_test.dart
```

Both `main.dart` and `server.dart` resolve `todo-lists.csv` and `routine-log.csv` (and `server.dart` also `web/`) relative to the current working directory, so run them from the repo root. `.vscode/launch.json` has a config for each.

## Structure

- `lib/todo_store.dart`: all data logic. There is exactly one list, stored in `todo-lists.csv` at the repo root (`todoFileName`); `TodoList.open()` creates it header-only if missing. Header `ID,할일,완료,중요도,마감일,메모,반복` (older 6-column files still load; missing cells are padded). 완료 is written `Y`/`N`; 중요도 is `높음`/`보통`/`낮음` (default `보통`); 마감일 is `yyyy-MM-dd` or empty; 반복 is empty or a `Repeat.label` (`매일`, `평일`, `주말`, `매주 월,수,금`). The CSV is the source of truth: it is re-read on every open/request, and every `add`/`update`/`delete` immediately rewrites the whole file with a UTF-8 BOM so Excel opens the Korean text correctly (Dart's `readAsString` strips the BOM on read). Loading is lenient for hand-edited files: rows with a bad/duplicate ID or empty title are skipped; bad 완료/중요도/마감일 values fall back to defaults; both are reported via `onWarning` and the corrections are persisted on the next save. New IDs are max(existing item IDs, IDs in `routine-log.csv`) + 1, so a deleted routine's ID is never reused and its history doesn't get mixed with a new item. In `update`, `null` means keep and `''` clears `due`/`memo`/`repeat`; all values are validated before anything is mutated. Repeat (`Repeat` class, a set of `DateTime.weekday` values): `Repeat.parse` accepts loose input (`월수금`, `매주 월요일, 수요일`, …) and normalizes to `label`. A repeating item always has a due date (if none is given it becomes the first matching day on/after today). Completing a repeating item (`update(done: true)`) does **not** mark it done: it stays undone and `due` moves to `Repeat.nextDue` = the later of (first matching day after the current due) and (first matching day on/after today), so overdue items catch up to today rather than staying in the past. Completing a routine also appends a `RoutineRecord` to `routine-log.csv` (via `TodoList.logPath`). `add`/`update` take optional `today`/`at` for tests. "기한 지남" = not done and due < today (local date). User-facing errors are thrown as `TodoException` with Korean messages.
- `lib/routine_log.dart`: completion history of routines in `routine-log.csv` (header `완료일,시각,ID,할일,예정일,반복`; 예정일 = the due date of the occurrence that was completed, so `daysLate` can be derived). `RoutineLog.add` **appends** a row (never rewrites the file; adds a newline first if the file doesn't end with one, e.g. after Excel). Loading skips unreadable rows with warnings. `summarize(items)` returns one `RoutineSummary` per routine — current repeating items first (even with 0 records), then routines that only exist in the log (`active: false`) — with this week (Monday start) / this month / total counts and last date. Only repeating items are logged; one-off items are not.
- `main.dart` (repo root, **not** in `bin/`): single terminal menu — view, add, toggle done, edit (Enter keeps, `-` clears due/memo/repeat), delete (y/N confirm), stats, 7 = routine history (per-routine summary + latest 20 records).
- `server.dart` (repo root): `dart:io` `HttpServer` bound to loopback only. Serves static files from `web/` (`/` → `index.html`; only `.html`/`.css`/`.js`, must stay inside `web/`, sent with `Cache-Control: no-cache`) and a JSON API: `GET/POST /api/todos`, `PUT/DELETE /api/todos/<id>`, `GET /api/history` (`records` newest first, `summary`, `warnings`, `today`). Items serialize `repeat` (label or null) and `repeatDays` (weekday numbers, used to prefill the edit form). `GET` includes server `today` (so the UI's overdue logic matches the server's) and load `warnings`. `TodoException` → 400, missing item → 404, body `{"error": message}`.
- `web/`: the page, no build step — `index.html` (markup, single column, no sidebar), `style.css` (light/dark via `prefers-color-scheme`), `app.js` (plain script at end of `<body>`, not a module). Two views switched by URL hash: to-do (default) and `#history` (routine cards — click to filter — and records grouped by date, newest first, max 200 shown); each view re-fetches when shown. Remaining items sort by due date (none last) → priority → id; done items go last. Inline edit (click title or 수정; Esc cancels, focus is restored to the item afterwards). `repeatPicker()` builds the repeat control used by both the add form and the edit form (반복 안 함 / 매일 / 평일 / 요일 선택 with toggle buttons). Deletes use `confirm()`. Renders user text via DOM/`textContent`, never `innerHTML`; keep real `<input type=checkbox>`/`<button>`/`<label>` elements and the `aria-*` labels when changing markup.
- `todo-lists.csv`, `routine-log.csv`: the data files (root, user data); can also be edited by hand or in Excel.
- `test/todo_store_test.dart`, `test/routine_log_test.dart`: each test uses explicit file paths in its own temp dir (`TodoList.open(path:, logPath:)`). **Never change `Directory.current` in tests**: test files run concurrently in one process, and a cwd race once made tests overwrite the real root CSVs.
- `bin/git_bash_dart.dart`, `lib/git_bash_dart.dart`, `test/git_bash_dart_test.dart`: template "Hello world / calculate() == 42" code.
- `lib/example.dart`: standalone practice functions, not imported anywhere.

## Notes

- The Write/Edit tools turn a `\uFEFF` escape into a literal invisible BOM character in the source. In Dart code use `utf8Bom` (`String.fromCharCode(0xFEFF)`) instead; in tests the escape was written via a script.

- User-facing strings and comments are in Korean; keep new UI text plain and friendly (the target is everyday users, not developers). Entry points set `stdout.encoding = utf8`, and `main.dart` reads input with `encoding: utf8` so Korean renders correctly in Windows terminals — preserve this when touching I/O.
- When testing the API from Git Bash on Windows, Korean in `curl -d '...'` arguments is not sent as UTF-8 (the server answers "요청 형식이 올바르지 않습니다."); send the body from a UTF-8 file with `--data-binary @file`, or use Python `urllib`.
