# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project overview

A small Dart (SDK `^3.14.1`) practice/debugging project, used alongside VS Code, Sourcetree and Git Bash. The real application is a Korean-language QA test-case manager with two front ends — a terminal menu (`main.dart`) and a local web UI (`server.dart` + `web/index.html`) — sharing `lib/qa_store.dart`. The rest is the `dart create` console template.

## Commands

```bash
dart pub get                      # install dependencies (csv, path; dev: lints, test)
dart run main.dart                # terminal QA manager
dart run server.dart              # web UI at http://localhost:8080 (opens browser); args: [port] [--no-open]
dart run                          # run the template entrypoint bin/git_bash_dart.dart
dart analyze                      # lint (package:lints/recommended.yaml)
dart format .                     # format
dart test                         # run all tests
dart test test/qa_store_test.dart --name 통계   # run a single test by name substring
```

Both `main.dart` and `server.dart` resolve `qa_tests/` (and `server.dart` also `web/index.html`) relative to the current working directory, so run them from the repo root. `.vscode/launch.json` has a config for each.

## Structure

- `lib/qa_store.dart`: all data logic. Each test file is a separate CSV in `qa_tests/` (created if missing) with header `ID,테스트 항목,결과`. The CSV is the source of truth: loaded fresh on each open/request, and every add/edit immediately rewrites the whole file, prefixed with a UTF-8 BOM so Excel opens the Korean text correctly (note: Dart's `readAsString` strips the BOM on read). Rows with a bad ID, empty title or unknown status are skipped on load (reported via `onSkip`) and are lost on the next save. New IDs are max existing ID + 1. Status values are restricted to `PASS`/`FAIL`/`BLOCKED`; `QaStats.passRate` excludes `BLOCKED` from the denominator. File names are validated by `normalizeFileName` (adds `.csv`, rejects Windows-invalid chars/path separators/leading dot) — this is also what prevents path traversal in the server. User-facing errors are thrown as `QaException` with Korean messages.
- `main.dart` (repo root, **not** in `bin/`): two-level terminal menu — top level opens/creates test files, sub-menu views/adds/edits/shows stats.
- `server.dart` (repo root): `dart:io` `HttpServer` bound to loopback only. Serves `web/index.html` at `/` and a JSON API: `GET/POST /api/files`, `GET /api/files/<name>`, `POST /api/files/<name>/cases`, `PUT /api/files/<name>/cases/<id>`. `QaException` → 400 with `{"error": message}`.
- `web/index.html`: single self-contained page (inline CSS/JS, no build step, light/dark via `prefers-color-scheme`). Sidebar file list + create; stats cards, add form, status filter chips, search, table with inline edit (double-click or 수정; Enter saves, Esc cancels). Renders user text via DOM/`textContent`, never `innerHTML`. Selected file is kept in the URL hash.
- `qa_tests/*.csv`: the data files; can also be edited by hand or in Excel.
- `test/qa_store_test.dart`: tests for `qa_store.dart`; each test `chdir`s into a temp dir so real `qa_tests/` is untouched.
- `bin/git_bash_dart.dart`, `lib/git_bash_dart.dart`, `test/git_bash_dart_test.dart`: template "Hello world / calculate() == 42" code.
- `lib/example.dart`: standalone practice functions, not imported anywhere.

## Notes

- User-facing strings and comments are in Korean; keep new UI text consistent with that. Entry points set `stdout.encoding = utf8`, and `main.dart` reads input with `encoding: utf8` so Korean renders correctly in Windows terminals — preserve this when touching I/O.
- When testing the API from Git Bash on Windows, Korean in `curl -d '...'` arguments is not sent as UTF-8 (the server answers "요청 형식이 올바르지 않습니다."); write the JSON body to a UTF-8 file and use `--data-binary @file`.
