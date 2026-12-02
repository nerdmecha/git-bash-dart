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

`todo-lists.csv.lock`은 앱 사이의 저장 잠금 파일입니다. 실행 중 삭제하지 마세요.
엑셀 등 외부 프로그램은 이 잠금을 사용하지 않으므로 앱과 동시에 저장하지 마세요.
저장 중 장애 복구 및 두 CSV 파일의 일괄 저장은 별도 개선 대상입니다.

API의 `PUT /api/todos/<id>`와 `DELETE /api/todos/<id>` 요청에는
`GET /api/todos`에서 받은 해당 항목의 `revision`을 `expectedRevision`으로
전달해야 합니다. 오래된 요청은 HTTP 409로 거부됩니다.
