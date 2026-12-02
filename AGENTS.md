# Repository Guidelines

## Project Structure & Module Organization

This repository implements a CSV-backed todo and routine tracker with three interfaces:

- `main.dart`: interactive terminal application.
- `server.dart` and `web/`: local HTTP API and HTML/CSS/JavaScript interface.
- `flutter_app/`: Flutter Windows application, with UI code in `lib/` and native runner resources in `windows/`.

Shared persistence, validation, recurrence, and history logic lives in root `lib/todo_store.dart` and `lib/routine_log.dart`. The Flutter package imports this root package through a path dependency. Root `test/` contains storage and routine tests; `flutter_app/test/` contains widget and data-location tests. Keep shared behavior in root `lib/` instead of duplicating it across interfaces.

## Build, Test, and Development Commands

Use a Dart SDK satisfying `^3.14.0` and a compatible Flutter SDK.

Run from the repository root:

- `dart pub get`: install Dart dependencies.
- `dart run main.dart`: launch the CLI.
- `dart run server.dart 8080 --no-open`: serve the web interface at `http://localhost:8080` without opening a browser.
- `dart analyze`: check root Dart code; Flutter is explicitly excluded.
- `dart test`: run shared logic tests.
- `dart format main.dart server.dart lib test`: format root Dart sources.

From `flutter_app/`, run `flutter pub get`, `flutter analyze`, and `flutter test` for setup and verification. Use `flutter run -d windows` for development, `flutter build windows` for a desktop build, and `dart format lib test` for formatting.

## Coding Style & Naming Conventions

Use two-space indentation and `dart format`. Follow `package:lints/recommended.yaml` in the root and `package:flutter_lints/flutter.yaml` in Flutter. Use `snake_case.dart` filenames, `UpperCamelCase` types, and `lowerCamelCase` members. Preserve Korean user-facing text and UTF-8 CSV compatibility.

## Testing Guidelines

Use `package:test` for shared logic and `flutter_test` for Flutter. Name files `*_test.dart` and describe expected behavior in test names. Add regression coverage for persistence, validation, recurrence, or UI changes. No numeric coverage threshold is configured. Create temporary directories, pass explicit data paths, and clean up afterward; avoid changing `Directory.current` in concurrent tests.

## Commit & Pull Request Guidelines

History uses short English and Korean descriptions without a consistent prefix convention. Write concise, action-oriented commit subjects. PRs should explain the change, link relevant issues, list verification commands and results, and include screenshots for visible UI changes.

## Local Data & Configuration

Never commit personal `todo-lists.csv` or `routine-log.csv` files; both are ignored. Flutter supports `TODO_DATA_DIR` to override its data directory. Keep the HTTP server bound to loopback for local use.
