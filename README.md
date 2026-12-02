### git-bash-dart
GIT Dart Test
<p>Used Tools Visual Studio Code, Sourcetree, Git Bash</p>
<p>Used Languages Dart</p>
<p>Used Cli ChatGPT Codex</p>
<br />
<strong>Debugging Practice</strong>

### 여러 화면에서 사용하기

CLI, 웹, Flutter는 저장 전 파일 변경 여부를 확인합니다. 다른 화면에서
변경했거나 저장 중이면 저장을 중단하므로, 최신 목록을 불러온 뒤 다시 시도하세요.
CLI는 메뉴 선택 시, Flutter는 충돌 시 목록을 다시 읽습니다. 웹 편집 중 충돌하면
입력 내용을 확인한 뒤 페이지를 새로고침하세요.

`todo-lists.csv.lock`과 `routine-log.csv.lock`은 앱 사이의 저장 잠금 파일입니다.
실행 중 삭제하지 마세요.
엑셀 등 외부 프로그램은 이 잠금을 사용하지 않으므로 앱과 동시에 저장하지 마세요.

API의 `PUT /api/todos/<id>`와 `DELETE /api/todos/<id>` 요청에는
`GET /api/todos`에서 받은 해당 항목의 `revision`을 `expectedRevision`으로
전달해야 합니다. 오래된 요청은 HTTP 409로 거부됩니다.

### 저장 실패와 복구

CSV는 같은 폴더의 `.pending` 임시 파일에 기록·flush한 뒤 교체합니다.
반복 완료 시 할일과 완료 기록은 하나의 저장 작업으로 처리합니다.
할일 파일은 교체하고, 완료 기록은 새 행만 파일 끝에 추가합니다.
`routine-log.csv.txn`에는 할일 파일의 복구 정보와 완료 기록의 원본 길이·검증값·추가분을 기록합니다.
모든 쓰기가 끝나면 이 복구 기록을 삭제하여 저장을 확정합니다.

저장 실패 시 파일과 메모리를 이전 상태로 되돌립니다. 저장 도중 앱이 종료되어
복구 기록이 남으면 다음 목록 또는 기록 접근 시 미완료 저장을 되돌립니다.
확정 전에 종료된 완료 처리는 다시 시도해야 합니다.

복구 오류가 표시되면 CSV를 사용하는 다른 프로그램을 닫고 다시 불러오세요.
`.txn` 파일은 원본 데이터를 포함하므로 삭제하거나 Git에 커밋하지 마세요.
복구 기록 손상이나 외부 편집을 감지하면 자동 덮어쓰기를 중단합니다.
장치 고장·정전 시 파일시스템의 기록 보장까지 대신하지 않으므로 별도 백업은 필요합니다.
