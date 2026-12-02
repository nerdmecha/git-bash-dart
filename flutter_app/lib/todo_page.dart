// 할일 목록 화면 (MVP: 보기, 추가, 완료 체크)
// 데이터 처리는 저장소 루트의 lib/todo_store.dart (TodoList) 를 그대로 쓴다.
import 'dart:io';

import 'package:git_bash_dart/todo_store.dart';
import 'package:material_ui/material_ui.dart';

import 'data_location.dart';

// ---------- 마감일 문구 (웹 버전 describeDue 와 같은 말투) ----------

enum DueKind { normal, today, overdue }

class DueText {
  final String text;
  final DueKind kind;
  const DueText(this.text, this.kind);
}

const _weekdayNames = ['월', '화', '수', '목', '금', '토', '일'];

DueText? describeDue(TodoItem item, String today) {
  final dueString = item.due;
  if (dueString == null) return null;
  final due = parseDate(dueString);
  final now = parseDate(today);
  final weekday = _weekdayNames[due.weekday - 1];
  final year = due.year == now.year ? '' : '${due.year}년 ';
  final label = '$year${due.month}월 ${due.day}일 ($weekday)';
  if (item.done) return DueText(label, DueKind.normal);

  final days = DateTime.utc(
    due.year,
    due.month,
    due.day,
  ).difference(DateTime.utc(now.year, now.month, now.day)).inDays;
  if (days < 0) return DueText('${-days}일 지남 · $label', DueKind.overdue);
  if (days == 0) return const DueText('오늘까지', DueKind.today);
  if (days == 1) return const DueText('내일까지', DueKind.normal);
  return DueText('$label · $days일 남음', DueKind.normal);
}

// 강조 색 (밝은/어두운 테마)
class _Palette {
  final Color danger;
  final Color warn;
  final Color accent;
  final Color muted;

  _Palette(ThemeData theme)
    : danger = theme.brightness == Brightness.dark
          ? const Color(0xFFFF8FAB)
          : const Color(0xFFD6336C),
      warn = theme.brightness == Brightness.dark
          ? const Color(0xFFFFB35C)
          : const Color(0xFFB35C00),
      accent = theme.colorScheme.primary,
      muted = theme.colorScheme.onSurfaceVariant;
}

// ---------- 화면 ----------

class TodoPage extends StatefulWidget {
  const TodoPage({super.key, required this.location});

  final DataLocation location;

  @override
  State<TodoPage> createState() => _TodoPageState();
}

class _TodoPageState extends State<TodoPage> {
  List<TodoItem> _items = const [];
  TodoStats? _stats;
  List<String> _warnings = const [];
  String _today = todayString();
  String? _loadError;

  final _input = TextEditingController();
  final _inputFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
    _input.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  TodoList _open([List<String>? warnings]) => TodoList.open(
    path: widget.location.todoPath,
    logPath: widget.location.logPath,
    onWarning: warnings?.add,
  );

  // 파일을 다시 읽어 화면을 갱신한다. 웹 버전이나 엑셀에서 바꾼 내용도 반영된다.
  bool _reload() {
    try {
      final warnings = <String>[];
      final list = _open(warnings);
      setState(() {
        _items = [...list.items]..sort(compareForDisplay);
        _stats = list.stats;
        _warnings = warnings;
        _today = todayString();
        _loadError = null;
      });
      return true;
    } on TodoException catch (e) {
      setState(() => _loadError = e.message);
      return false;
    } on FileSystemException catch (e) {
      setState(() => _loadError = _fileErrorMessage(e));
      return false;
    }
  }

  String _fileErrorMessage(FileSystemException e) =>
      '할일 파일을 읽거나 저장할 수 없습니다. '
      '엑셀 같은 다른 프로그램에서 열려 있다면 닫고 다시 시도해 주세요.\n'
      '(${e.path ?? widget.location.todoPath})';

  // 파일을 바꾸는 작업. 실패하면 안내만 하고, 성공하면 파일을 다시 읽는다.
  T? _change<T>(T Function(TodoList list) action) {
    try {
      final result = action(_open());
      _reload();
      return result;
    } on TodoException catch (e) {
      _showMessage(e.message, error: true);
      if (e is TodoConflictException) _reload();
    } on FileSystemException catch (e) {
      _showMessage(_fileErrorMessage(e), error: true);
    }
    return null;
  }

  void _add() {
    final title = _input.text;
    if (title.trim().isEmpty) {
      _showMessage('할일 내용을 입력하세요.', error: true);
      _inputFocus.requestFocus();
      return;
    }
    final item = _change((list) => list.add(title));
    if (item != null) {
      _input.clear();
      _showMessage("'${item.title}' 을(를) 추가했습니다.");
    }
    _inputFocus.requestFocus();
  }

  void _toggle(TodoItem item, bool done) {
    final updated = _change(
      (list) =>
          list.update(item.id, done: done, expectedRevision: item.revision),
    );
    if (updated == null) return;
    if (updated.repeat != null && done) {
      // 반복 할일은 완료 대신 다음 반복 날짜로 넘어간다 (루틴 기록에도 남음)
      final next = describeDue(updated, _today)?.text ?? updated.due;
      _showMessage("'${item.title}' 완료! 다음: $next");
    } else {
      _showMessage(
        done ? "'${item.title}' 완료!" : "'${item.title}' 완료를 취소했습니다.",
      );
    }
  }

  void _refresh() {
    if (_reload()) _showMessage('파일을 다시 읽었습니다.');
  }

  void _showMessage(String text, {bool error = false}) {
    final scheme = Theme.of(context).colorScheme;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        backgroundColor: error ? scheme.error : null,
        content: Text(
          text,
          style: error ? TextStyle(color: scheme.onError) : null,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('할일 목록'),
        actions: [
          IconButton(
            onPressed: _refresh,
            icon: const Icon(Icons.refresh),
            tooltip: '새로고침 (파일 다시 읽기)',
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
              child: _loadError != null
                  ? _ErrorBox(message: _loadError!, onRetry: _refresh)
                  : _buildContent(context),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildContent(BuildContext context) {
    final remaining = _items.where((item) => !item.done).toList();
    final done = _items.where((item) => item.done).toList();
    final muted = _Palette(Theme.of(context)).muted;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_stats != null) _Summary(stats: _stats!),
        if (_warnings.isNotEmpty) _WarningBox(warnings: _warnings),
        const SizedBox(height: 12),
        _AddBar(controller: _input, focusNode: _inputFocus, onAdd: _add),
        const SizedBox(height: 12),
        Expanded(
          child: _items.isEmpty
              ? Center(
                  child: Text(
                    '할일이 없습니다. 위에 입력해서 추가하세요.',
                    style: TextStyle(color: muted),
                  ),
                )
              : ListView(
                  children: [
                    for (final item in remaining)
                      _TodoTile(
                        key: ValueKey('todo-${item.id}'),
                        item: item,
                        today: _today,
                        onChanged: (value) => _toggle(item, value),
                      ),
                    if (remaining.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 24),
                        child: Text(
                          '남은 일이 없습니다. 모두 끝냈어요!',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: muted),
                        ),
                      ),
                    if (done.isNotEmpty) ...[
                      _SectionHeader(text: '완료한 일 ${done.length}개'),
                      for (final item in done)
                        _TodoTile(
                          key: ValueKey('todo-${item.id}'),
                          item: item,
                          today: _today,
                          onChanged: (value) => _toggle(item, value),
                        ),
                    ],
                    const SizedBox(height: 16),
                  ],
                ),
        ),
        _FileFooter(path: widget.location.todoPath),
      ],
    );
  }
}

// ---------- 화면 조각 ----------

class _Summary extends StatelessWidget {
  const _Summary({required this.stats});

  final TodoStats stats;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = _Palette(theme);
    final s = stats;

    final InlineSpan text;
    if (s.total == 0) {
      text = const TextSpan(text: '아직 할일이 없습니다. 아래에서 추가해 보세요.');
    } else if (s.remaining == 0) {
      text = TextSpan(text: '할일 ${s.total}개를 모두 끝냈습니다!');
    } else {
      text = TextSpan(
        children: [
          TextSpan(text: '${s.total}개 중 ${s.done}개 완료 · 남은 일 ${s.remaining}개'),
          if (s.overdue > 0)
            TextSpan(
              text: ' · 기한 지남 ${s.overdue}개',
              style: TextStyle(
                color: palette.danger,
                fontWeight: FontWeight.bold,
              ),
            ),
        ],
      );
    }

    final rate = s.completionRate.round();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text.rich(
          text,
          style: theme.textTheme.bodyLarge?.copyWith(color: palette.muted),
        ),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: s.completionRate / 100,
            minHeight: 8,
            // 진행 막대의 접근성 값은 숫자여야 한다 (읽을 때 "완료율 퍼센트 25")
            semanticsLabel: '완료율 퍼센트',
            semanticsValue: '$rate',
          ),
        ),
      ],
    );
  }
}

class _AddBar extends StatelessWidget {
  const _AddBar({
    required this.controller,
    required this.focusNode,
    required this.onAdd,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: TextField(
            controller: controller,
            focusNode: focusNode,
            autofocus: true,
            maxLength: 300,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => onAdd(),
            decoration: const InputDecoration(
              labelText: '새 할일',
              hintText: '할일을 입력하고 Enter',
              border: OutlineInputBorder(),
              counterText: '',
            ),
          ),
        ),
        const SizedBox(width: 10),
        FilledButton.icon(
          onPressed: onAdd,
          icon: const Icon(Icons.add),
          label: const Text('추가'),
          style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
        ),
      ],
    );
  }
}

class _TodoTile extends StatelessWidget {
  const _TodoTile({
    super.key,
    required this.item,
    required this.today,
    required this.onChanged,
  });

  final TodoItem item;
  final String today;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = _Palette(theme);
    final due = describeDue(item, today);
    final repeat = item.repeat;

    final tags = <Widget>[
      if (item.priority == '높음' && !item.done)
        _Tag(text: '중요', color: palette.danger),
      if (item.priority == '낮음') _Tag(text: '낮음', color: palette.muted),
      if (due != null)
        _Tag(
          text: due.text,
          color: switch (due.kind) {
            DueKind.overdue => palette.danger,
            DueKind.today => palette.warn,
            DueKind.normal => palette.muted,
          },
        ),
      if (repeat != null)
        _Tag(
          text: '↻ ${repeat.label}',
          semanticsLabel: '반복 ${repeat.label}',
          color: palette.accent,
        ),
    ];

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: CheckboxListTile(
        value: item.done,
        onChanged: (value) => onChanged(value ?? false),
        controlAffinity: ListTileControlAffinity.leading,
        title: Text(
          item.title,
          style: item.done
              ? TextStyle(
                  decoration: TextDecoration.lineThrough,
                  color: palette.muted,
                )
              : const TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: tags.isEmpty && item.memo.isEmpty
            ? null
            : Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (tags.isNotEmpty)
                      Wrap(spacing: 6, runSpacing: 4, children: tags),
                    if (item.memo.isNotEmpty)
                      Padding(
                        padding: EdgeInsets.only(top: tags.isEmpty ? 0 : 6),
                        child: Text(
                          item.memo,
                          style: TextStyle(color: palette.muted),
                        ),
                      ),
                  ],
                ),
              ),
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag({required this.text, required this.color, this.semanticsLabel});

  final String text;
  final Color color;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        text,
        semanticsLabel: semanticsLabel,
        style: TextStyle(
          fontSize: 12.5,
          color: color,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
      child: Semantics(
        header: true,
        child: Text(
          text,
          style: Theme.of(context).textTheme.titleSmall?.copyWith(
            color: _Palette(Theme.of(context)).muted,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
  }
}

class _WarningBox extends StatelessWidget {
  const _WarningBox({required this.warnings});

  final List<String> warnings;

  @override
  Widget build(BuildContext context) {
    final warn = _Palette(Theme.of(context)).warn;
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: warn.withValues(alpha: 0.1),
        border: Border.all(color: warn),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        '파일에 형식이 맞지 않는 부분이 있어 일부를 고쳐서 불러왔습니다. '
        '할일을 바꾸면 고친 내용으로 저장됩니다.\n'
        '${warnings.map((w) => '• $w').join('\n')}',
      ),
    );
  }
}

class _ErrorBox extends StatelessWidget {
  const _ErrorBox({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.error_outline,
            size: 40,
            color: Theme.of(context).colorScheme.error,
          ),
          const SizedBox(height: 12),
          Text(message, textAlign: TextAlign.center),
          const SizedBox(height: 16),
          FilledButton(onPressed: onRetry, child: const Text('다시 시도')),
        ],
      ),
    );
  }
}

class _FileFooter extends StatelessWidget {
  const _FileFooter({required this.path});

  final String path;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: SelectableText(
        '데이터 파일: $path',
        style: Theme.of(context).textTheme.bodySmall
            ?.copyWith(color: _Palette(Theme.of(context)).muted),
      ),
    );
  }
}
