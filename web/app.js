const API = '/api/todos';
const PRIORITIES = ['높음', '보통', '낮음'];
const PRIORITY_RANK = { 높음: 0, 보통: 1, 낮음: 2 };
const WEEKDAYS = ['월', '화', '수', '목', '금', '토', '일']; // 1(월) ~ 7(일)
const TABS = [
  { key: 'todo', label: '남은 일' },
  { key: 'done', label: '완료' },
  { key: 'all', label: '전체' },
];

const state = {
  items: [],
  stats: null,
  today: '',         // 서버 기준 오늘 (yyyy-MM-dd)
  tab: 'todo',
  query: '',
  editingId: null,
  flashId: null,
};

const $ = (id) => document.getElementById(id);

function el(tag, props = {}, ...children) {
  const node = document.createElement(tag);
  for (const [key, value] of Object.entries(props)) {
    if (value == null) continue;
    if (key === 'class') node.className = value;
    else if (key.startsWith('on')) node.addEventListener(key.slice(2), value);
    else if (key.includes('-')) node.setAttribute(key, value);
    else node[key] = value;
  }
  for (const child of children) {
    if (child != null && child !== false) node.append(child);
  }
  return node;
}

async function api(method, path, body) {
  let res;
  try {
    res = await fetch(path, {
      method,
      headers: body ? { 'Content-Type': 'application/json' } : {},
      body: body ? JSON.stringify(body) : undefined,
    });
  } catch {
    throw new Error('서버에 연결할 수 없습니다. server.dart 가 실행 중인지 확인하세요.');
  }
  const data = await res.json().catch(() => ({}));
  if (!res.ok) throw new Error(data.error || `요청 실패 (${res.status})`);
  return data;
}

let toastTimer;
function toast(message, isError = false) {
  const t = $('toast');
  t.textContent = message;
  t.classList.toggle('error', isError);
  t.classList.add('show');
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => t.classList.remove('show'), isError ? 4000 : 2200);
}

/* ---------- 날짜 ---------- */
function parseDate(s) {
  const [y, m, d] = s.split('-').map(Number);
  return new Date(y, m - 1, d);
}
function formatDate(date) {
  const pad = (n) => String(n).padStart(2, '0');
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}`;
}
function addDays(s, days) {
  const date = parseDate(s);
  date.setDate(date.getDate() + days);
  return formatDate(date);
}
const daysBetween = (from, to) => Math.round((parseDate(to) - parseDate(from)) / 86400000);

// 마감일을 읽기 쉬운 말로: { text, kind: 'overdue' | 'today' | '' }
function describeDue(item) {
  if (!item.due) return null;
  const date = parseDate(item.due);
  const weekday = '일월화수목금토'[date.getDay()];
  const sameYear = item.due.slice(0, 4) === state.today.slice(0, 4);
  const label = `${sameYear ? '' : date.getFullYear() + '년 '}${date.getMonth() + 1}월 ${date.getDate()}일 (${weekday})`;
  if (item.done) return { text: label, kind: '' };

  const days = daysBetween(state.today, item.due);
  if (days < 0) return { text: `${-days}일 지남 · ${label}`, kind: 'overdue' };
  if (days === 0) return { text: '오늘까지', kind: 'today' };
  if (days === 1) return { text: '내일까지', kind: '' };
  return { text: `${label} · ${days}일 남음`, kind: '' };
}

/* ---------- 반복 선택 ---------- */
// 반복 안 함 / 매일 / 평일 / 요일 선택. '요일 선택'이면 요일 버튼이 나타난다.
// value() 는 서버에 보낼 문자열('', '매일', '평일', '매주 월,수,금')을 돌려준다.
function repeatPicker(id, initialDays) {
  const isWeekdays = (d) => d.length === 5 && d.every((v, i) => v === i + 1);
  let days = new Set();
  let mode = '';
  if (initialDays) {
    if (initialDays.length === 7) mode = 'daily';
    else if (isWeekdays(initialDays)) mode = 'weekdays';
    else { mode = 'custom'; days = new Set(initialDays); }
  }

  const select = el('select', { id },
    el('option', { value: '', textContent: '반복 안 함' }),
    el('option', { value: 'daily', textContent: '매일' }),
    el('option', { value: 'weekdays', textContent: '평일 (월~금)' }),
    el('option', { value: 'custom', textContent: '요일 선택' }),
  );
  select.value = mode;

  const buttons = WEEKDAYS.map((name, i) => el('button', {
    type: 'button',
    class: 'day',
    textContent: name,
    'aria-label': `${name}요일`,
    'aria-pressed': String(days.has(i + 1)),
    onclick: (e) => {
      const day = i + 1;
      if (days.has(day)) days.delete(day); else days.add(day);
      e.currentTarget.setAttribute('aria-pressed', String(days.has(day)));
    },
  }));
  const dayGroup = el('span', { class: 'days', role: 'group', 'aria-label': '반복할 요일' }, ...buttons);
  dayGroup.hidden = mode !== 'custom';

  select.addEventListener('change', () => {
    mode = select.value;
    dayGroup.hidden = mode !== 'custom';
    if (mode === 'custom') buttons[0].focus();
  });

  return {
    select,
    dayGroup,
    value() {
      if (mode === 'daily') return '매일';
      if (mode === 'weekdays') return '평일';
      if (mode !== 'custom') return '';
      if (days.size === 0) throw new Error('반복할 요일을 하나 이상 고르세요.');
      return '매주 ' + [...days].sort().map((d) => WEEKDAYS[d - 1]).join(',');
    },
    reset() {
      mode = '';
      select.value = '';
      days.clear();
      buttons.forEach((b) => b.setAttribute('aria-pressed', 'false'));
      dayGroup.hidden = true;
    },
  };
}

const addRepeat = repeatPicker('addRepeatSelect', null);
$('addRepeat').append(
  el('label', { htmlFor: 'addRepeatSelect' }, '반복'),
  addRepeat.select,
  addRepeat.dayGroup,
);

/* ---------- 불러오기 ---------- */
async function refresh() {
  const data = await api('GET', API);
  state.items = data.items;
  state.stats = data.stats;
  state.today = data.today;

  const warn = $('warnings');
  warn.hidden = data.warnings.length === 0;
  warn.replaceChildren(
    '파일에 형식이 맞지 않는 부분이 있어 일부를 고쳐서 불러왔습니다. 할일을 수정하면 고친 내용으로 저장됩니다.',
    el('ul', {}, ...data.warnings.map((w) => el('li', { textContent: w }))),
  );

  render();
}

/* ---------- 표시 ---------- */
function render() {
  const s = state.stats;
  const summary = $('summary');
  summary.replaceChildren();
  if (s.total === 0) {
    summary.append('아직 할일이 없습니다. 아래에서 추가해 보세요.');
  } else if (s.remaining === 0) {
    summary.append(`할일 ${s.total}개를 모두 끝냈습니다!`);
  } else {
    summary.append(`${s.total}개 중 ${s.done}개 완료 · 남은 일 ${s.remaining}개`);
    if (s.overdue > 0) {
      summary.append(' · ', el('span', { class: 'overdue', textContent: `기한 지남 ${s.overdue}개` }));
    }
  }
  const rate = Math.round(s.completionRate);
  $('progressBar').style.width = `${s.completionRate}%`;
  $('progress').setAttribute('aria-valuenow', rate);
  $('progress').setAttribute('aria-valuetext', `${rate}% 완료`);

  renderTabs();
  renderItems();
}

function renderTabs() {
  const s = state.stats;
  const counts = { todo: s.remaining, done: s.done, all: s.total };
  $('tabs').replaceChildren(...TABS.map((tab) => el('button', {
    type: 'button',
    class: 'tab',
    'aria-pressed': String(state.tab === tab.key),
    onclick: () => { state.tab = tab.key; renderTabs(); renderItems(); },
  }, tab.label, el('span', { class: 'count', textContent: counts[tab.key] }))));
}

// 남은 일: 마감일 빠른 순(없으면 뒤) → 중요도 → 추가한 순. 완료한 일은 뒤로.
function compareItems(a, b) {
  if (a.done !== b.done) return a.done ? 1 : -1;
  if (!a.done) {
    if (a.due !== b.due) {
      if (!a.due) return 1;
      if (!b.due) return -1;
      return a.due < b.due ? -1 : 1;
    }
    const rank = PRIORITY_RANK[a.priority] - PRIORITY_RANK[b.priority];
    if (rank !== 0) return rank;
  }
  return a.id - b.id;
}

function visibleItems() {
  const q = state.query.trim().toLowerCase();
  return state.items
    .filter((item) =>
      (state.tab === 'all' || (state.tab === 'done') === item.done) &&
      (q === '' || item.title.toLowerCase().includes(q) || item.memo.toLowerCase().includes(q)))
    .sort(compareItems);
}

function renderItems() {
  const ul = $('items');
  ul.replaceChildren();
  const items = visibleItems();

  const empty = $('noItems');
  empty.hidden = items.length > 0;
  if (state.query.trim()) empty.textContent = '검색 결과가 없습니다.';
  else if (state.items.length === 0) empty.textContent = '할일이 없습니다. 위에 입력해서 추가하세요.';
  else if (state.tab === 'todo') empty.textContent = '남은 일이 없습니다. 모두 끝냈어요!';
  else if (state.tab === 'done') empty.textContent = '아직 완료한 일이 없습니다.';
  else empty.textContent = '할일이 없습니다.';

  for (const item of items) {
    ul.append(item.id === state.editingId ? editItem(item) : viewItem(item));
  }
  state.flashId = null;
}

function viewItem(item) {
  const due = describeDue(item);
  const classes = ['item'];
  if (item.done) classes.push('done');
  if (item.priority === '높음' && !item.done) classes.push('priority-high');
  if (item.id === state.flashId) classes.push('flash');

  return el('li', { class: classes.join(' ') },
    el('input', {
      type: 'checkbox',
      class: 'check',
      checked: item.done,
      'aria-label': `완료: ${item.title}`,
      onchange: (e) => toggleDone(item, e.target.checked),
    }),
    el('div', { class: 'item-body' },
      el('button', {
        class: 'item-title',
        type: 'button',
        textContent: item.title,
        title: '눌러서 수정',
        onclick: () => startEdit(item.id),
      }),
      (item.priority !== '보통' || due || item.repeat) && el('div', { class: 'meta' },
        item.priority === '높음' && el('span', { class: 'tag high', textContent: '중요' }),
        item.priority === '낮음' && el('span', { class: 'tag', textContent: '낮음' }),
        due && el('span', { class: `tag ${due.kind}`, textContent: due.text }),
        item.repeat && el('span', { class: 'tag repeat', title: `반복: ${item.repeat}` },
          el('span', { 'aria-hidden': 'true', textContent: '↻ ' }),
          el('span', { class: 'sr-only', textContent: '반복 ' }),
          item.repeat),
      ),
      item.memo && el('div', { class: 'memo', textContent: item.memo }),
    ),
    el('div', { class: 'item-actions' },
      el('button', { class: 'btn ghost small', type: 'button', textContent: '수정',
        'aria-label': `수정: ${item.title}`, onclick: () => startEdit(item.id) }),
      el('button', { class: 'btn ghost small danger', type: 'button', textContent: '삭제',
        'aria-label': `삭제: ${item.title}`, onclick: () => deleteItem(item) }),
    ),
  );
}

function editItem(item) {
  const uid = `edit-${item.id}`;
  const title = el('input', { type: 'text', id: `${uid}-title`, value: item.title, maxLength: 300 });
  const priority = el('select', { id: `${uid}-priority` },
    ...PRIORITIES.map((p) => el('option', { value: p, textContent: p, selected: p === item.priority })));
  const due = el('input', { type: 'date', id: `${uid}-due`, value: item.due || '' });
  const memo = el('textarea', { id: `${uid}-memo`, value: item.memo, rows: 3 });
  const repeat = repeatPicker(`${uid}-repeat`, item.repeatDays);

  const form = el('form', {
    onsubmit: (e) => {
      e.preventDefault();
      let repeatValue;
      try { repeatValue = repeat.value(); } catch (err) { toast(err.message, true); return; }
      saveEdit(item.id, {
        expectedRevision: item.revision,
        title: title.value, priority: priority.value, due: due.value, memo: memo.value, repeat: repeatValue,
      });
    },
    onkeydown: (e) => { if (e.key === 'Escape') { e.preventDefault(); cancelEdit(item.id); } },
  },
    el('div', { class: 'edit-grid' },
      el('label', { class: 'wide', htmlFor: title.id }, '할일', title),
      el('label', { htmlFor: priority.id }, '중요도', priority),
      el('label', { htmlFor: due.id }, '마감일', due),
      el('div', { class: 'wide repeat-edit' },
        el('label', { htmlFor: repeat.select.id }, '반복'),
        el('div', { class: 'repeat-row' }, repeat.select, repeat.dayGroup)),
      el('label', { class: 'wide', htmlFor: memo.id }, '메모', memo),
    ),
    el('div', { class: 'edit-buttons' },
      el('button', { class: 'btn ghost', type: 'button', textContent: '취소', onclick: () => cancelEdit(item.id) }),
      el('button', { class: 'btn primary', type: 'submit', textContent: '저장' }),
    ),
  );

  requestAnimationFrame(() => { title.focus(); title.select(); });
  return el('li', { class: 'item editing', 'aria-label': `수정 중: ${item.title}` }, form);
}

function startEdit(id) { state.editingId = id; renderItems(); }

function cancelEdit(id) {
  state.editingId = null;
  renderItems();
  focusItemTitle(id);
}

// 다시 그린 뒤에도 키보드 위치를 잃지 않도록 해당 할일로 초점을 돌려준다.
function focusItemTitle(id) {
  const index = visibleItems().findIndex((item) => item.id === id);
  const li = $('items').children[index];
  if (li) li.querySelector('.item-title, input')?.focus();
}

/* ---------- 변경 ---------- */
async function toggleDone(item, done) {
  try {
    const updated = await api('PUT', `${API}/${item.id}`, { done, expectedRevision: item.revision });
    // 반복 할일은 완료하면 다음 반복 날짜로 넘어간다 (목록에 그대로 남음).
    if (updated.repeat && done) state.flashId = item.id;
    await refresh();
    if (updated.repeat && done) {
      toast(`'${item.title}' 완료! 다음: ${describeDue(updated).text}`);
    } else {
      toast(done ? `'${item.title}' 완료!` : `'${item.title}' 완료를 취소했습니다.`);
    }
  } catch (err) {
    toast(err.message, true);
    await refresh().catch(() => {});
  }
}

async function saveEdit(id, changes) {
  if (changes.title.trim() === '') { toast('할일 내용을 입력하세요.', true); return; }
  try {
    await api('PUT', `${API}/${id}`, changes);
    state.editingId = null;
    state.flashId = id;
    await refresh();
    focusItemTitle(id);
    toast('수정했습니다.');
  } catch (err) {
    toast(err.message, true);
  }
}

async function deleteItem(item) {
  if (!confirm(`'${item.title}' 을(를) 삭제할까요?`)) return;
  try {
    await api('DELETE', `${API}/${item.id}`, { expectedRevision: item.revision });
    await refresh();
    toast('삭제했습니다.');
  } catch (err) {
    toast(err.message, true);
  }
}

$('addForm').addEventListener('submit', async (e) => {
  e.preventDefault();
  const title = $('addTitle');
  if (title.value.trim() === '') { toast('할일 내용을 입력하세요.', true); title.focus(); return; }
  try {
    const item = await api('POST', API, {
      title: title.value,
      priority: $('addPriority').value,
      due: $('addDue').value,
      repeat: addRepeat.value(),
    });
    title.value = '';
    $('addPriority').value = '보통';
    $('addDue').value = '';
    addRepeat.reset();
    // 방금 추가한 일이 보이도록 '완료' 탭이면 '남은 일'로 바꾼다.
    if (state.tab === 'done') state.tab = 'todo';
    state.flashId = item.id;
    await refresh();
    toast(`'${item.title}' 을(를) 추가했습니다.`);
    title.focus();
  } catch (err) {
    toast(err.message, true);
  }
});

document.querySelectorAll('.quick-dates button').forEach((button) => {
  button.addEventListener('click', () => {
    $('addDue').value = addDays(state.today, Number(button.dataset.days));
  });
});

$('search').addEventListener('input', (e) => { state.query = e.target.value; renderItems(); });

/* ---------- 루틴 기록 화면 ---------- */
const HISTORY_LIMIT = 200; // 한 번에 보여 줄 최대 기록 수
const history = { records: [], summary: [], filter: '' };

function dateLabel(s) {
  const date = parseDate(s);
  const weekday = '일월화수목금토'[date.getDay()];
  const sameYear = s.slice(0, 4) === state.today.slice(0, 4);
  const label = `${sameYear ? '' : date.getFullYear() + '년 '}${date.getMonth() + 1}월 ${date.getDate()}일 (${weekday})`;
  const diff = daysBetween(s, state.today);
  if (diff === 0) return `오늘 · ${label}`;
  if (diff === 1) return `어제 · ${label}`;
  return label;
}

async function loadHistory() {
  const data = await api('GET', '/api/history');
  history.records = data.records;
  history.summary = data.summary;
  state.today = data.today;
  if (history.filter && !history.summary.some((s) => String(s.id) === history.filter)) history.filter = '';

  const warn = $('historyWarnings');
  warn.hidden = data.warnings.length === 0;
  warn.replaceChildren(
    '파일에 읽을 수 없는 부분이 있어 건너뛰었습니다.',
    el('ul', {}, ...data.warnings.map((w) => el('li', { textContent: w }))),
  );
  renderHistory();
}

function renderHistory() {
  renderRoutineCards();
  renderHistoryFilter();
  renderHistoryList();
}

function renderRoutineCards() {
  const ul = $('routineCards');
  ul.replaceChildren();
  if (history.summary.length === 0) {
    ul.append(el('li', { class: 'empty-list', textContent: '반복 할일이 없습니다. 할일 화면에서 반복을 정해 보세요.' }));
    return;
  }
  for (const s of history.summary) {
    const selected = history.filter === String(s.id);
    const count = (label, n) => el('span', { class: 'count' }, el('b', { textContent: n }), label);
    ul.append(el('li', {},
      el('button', {
        type: 'button',
        class: 'routine-card' + (s.active ? '' : ' inactive'),
        'aria-pressed': String(selected),
        title: selected ? '눌러서 모든 루틴 보기' : '눌러서 이 루틴 기록만 보기',
        onclick: () => { history.filter = selected ? '' : String(s.id); renderHistory(); },
      },
        el('span', { class: 'name', textContent: s.title }),
        el('span', { class: 'meta' },
          el('span', { class: 'tag repeat' }, el('span', { 'aria-hidden': 'true', textContent: '↻ ' }), s.repeat || '반복'),
          !s.active && el('span', { class: 'tag', textContent: '지금은 반복 안 함' }),
        ),
        el('span', { class: 'counts' },
          count('이번 주', `${s.thisWeek}회`),
          count('이번 달', `${s.thisMonth}회`),
          count('전체', `${s.total}회`),
        ),
        el('span', { class: 'last', textContent: s.lastDate ? `마지막 완료: ${dateLabel(s.lastDate)}` : '아직 완료 기록이 없습니다.' }),
      ),
    ));
  }
}

function renderHistoryFilter() {
  const select = $('historyFilter');
  select.replaceChildren(
    el('option', { value: '', textContent: '모든 루틴' }),
    ...history.summary
      .filter((s) => s.total > 0)
      .map((s) => el('option', { value: String(s.id), textContent: s.title })),
  );
  select.value = history.filter;
}

function renderHistoryList() {
  const list = $('historyList');
  list.replaceChildren();
  const records = history.records.filter((r) => history.filter === '' || String(r.id) === history.filter);
  const shown = records.slice(0, HISTORY_LIMIT);

  const empty = $('noHistory');
  empty.hidden = records.length > 0;
  empty.textContent = history.records.length === 0
    ? '아직 완료한 루틴이 없습니다. 반복 할일을 체크하면 여기에 쌓입니다.'
    : '이 루틴의 완료 기록이 없습니다.';

  // 날짜별로 묶어서 보여 준다 (최근 날짜부터)
  const byDate = new Map();
  for (const r of shown) {
    if (!byDate.has(r.date)) byDate.set(r.date, []);
    byDate.get(r.date).push(r);
  }
  for (const [date, rows] of byDate) {
    list.append(el('section', { class: 'history-day' },
      el('h3', { textContent: `${dateLabel(date)} · ${rows.length}개` }),
      el('ul', {}, ...rows.map((r) => {
        let timing = null;
        if (r.daysLate > 0) timing = el('span', { class: 'tag overdue', textContent: `${r.daysLate}일 늦게`, title: `예정일 ${r.due}` });
        else if (r.daysLate < 0) timing = el('span', { class: 'tag', textContent: `${-r.daysLate}일 일찍`, title: `예정일 ${r.due}` });
        return el('li', {},
          el('span', { class: 'done-mark', 'aria-hidden': 'true', textContent: '✓' }),
          el('span', { class: 'time', textContent: r.time || '-' }),
          el('span', { class: 'title', textContent: r.title }),
          timing,
          r.repeat && el('span', { class: 'tag repeat', textContent: r.repeat }),
        );
      })),
    ));
  }
  if (records.length > shown.length) {
    list.append(el('p', {
      class: 'history-more',
      textContent: `최근 ${shown.length}개만 보여 줍니다. 전체 ${records.length}개 기록은 routine-log.csv 에 있습니다.`,
    }));
  }
}

$('historyFilter').addEventListener('change', (e) => { history.filter = e.target.value; renderHistory(); });

/* ---------- 화면 전환 (#history 면 루틴 기록) ---------- */
function showView() {
  const isHistory = location.hash === '#history';
  $('todoView').hidden = isHistory;
  $('historyView').hidden = !isHistory;
  for (const [link, active] of [[$('todoLink'), !isHistory], [$('historyLink'), isHistory]]) {
    if (active) link.setAttribute('aria-current', 'page');
    else link.removeAttribute('aria-current');
  }
  document.title = isHistory ? '루틴 기록 - 할일 목록' : '할일 목록';
  if (isHistory) {
    loadHistory().catch((err) => toast(err.message, true));
  } else {
    refresh().catch((err) => toast(err.message, true));
  }
}
window.addEventListener('hashchange', showView);

/* ---------- 시작 ---------- */
showView();
