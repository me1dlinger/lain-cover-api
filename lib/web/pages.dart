import 'dart:convert';

import '../shared/service_info.dart';
import 'controls.dart';
import 'theme.dart';

/// Server-rendered console pages.
///
/// Markup is produced on the server so the page never flashes an unauthenticated
/// shell; the small scripts below only fill in data from the JSON API.
String renderHomePage() => _shell(
  title: '检索',
  active: 'home',
  body: _homeBody(),
  scripts: const ['/assets/home.js'],
  config: const {'defaultSize': 512},
);

String renderManagePage({
  int maxUploadBytes = 5 * 1024 * 1024,
  Map<String, Object?>? stats,
}) => _shell(
  title: '管理',
  active: 'manage',
  body: _manageBody(maxUploadBytes, stats),
  scripts: const ['/assets/manage.js'],
  config: {'maxUploadBytes': maxUploadBytes},
);

String renderDocsPage({required String markdown}) => _shell(
  title: '接口文档',
  active: 'docs',
  body: _docsBody(markdown),
  scripts: const ['/assets/docs.js'],
  config: const {},
);

String _shell({
  required String title,
  required String active,
  required String body,
  required List<String> scripts,
  required Map<String, Object?> config,
}) =>
    '''
<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="color-scheme" content="light dark">
<meta name="theme-color" content="#f5f5f7">
<title>$title · $serviceTitle</title>
<link rel="icon" href="/favicon.svg" type="image/svg+xml">
<link rel="stylesheet" href="/assets/app.css">
</head>
<body>
${renderHeader(active: active, trailing: '<span class="status-pill">v$serviceVersion</span>')}
<main class="container container-wide page-pad" data-page="$active">
$body
</main>
${renderFooter()}
<div class="toast-stack" id="toast-stack"></div>
<script>window.LAIN_COVERS = ${jsonEncode(config)};</script>
<script src="/assets/app.js"></script>
${scripts.map((src) => '<script src="$src"></script>').join('\n')}
</body>
</html>
''';

String _homeBody() => '''
<section class="admin-hero">
  <div>
    <h1>封面检索</h1>
    <p>按艺人、专辑或哈希查找封面。命中的地址可以长期缓存，内容变化时会自动换新地址。</p>
  </div>
</section>
<section class="panel">
  <div class="panel-head">
    <h2>查找</h2>
    <div class="head-meta">
      <button class="filter-chip" type="button" id="result-filter" hidden></button>
      <span class="hint" id="result-count">—</span>
    </div>
  </div>
  <form class="search-form" id="search-form">
    <label class="field"><span class="field-label">艺人</span>
      <input class="input" name="artist" placeholder="例如 坂本龍一" autocomplete="off">
    </label>
    <label class="field"><span class="field-label">专辑</span>
      <input class="input" name="album" placeholder="专辑名称" autocomplete="off">
    </label>
    <label class="field"><span class="field-label">封面哈希</span>
      <input class="input" name="hash" placeholder="64 位十六进制" autocomplete="off" spellcheck="false">
    </label>
    <div class="cover-toolbar">
      <button class="btn btn-primary" type="submit">搜索</button>
      <button class="btn btn-quiet" type="button" id="reset">清空</button>
    </div>
  </form>
</section>
<section class="panel section-gap">
  <div class="panel-head"><h2>封面</h2><span class="hint">按更新时间排序</span></div>
  <div id="cover-results"></div>
  <div class="cover-toolbar section-gap">
    <span class="hint" id="cover-range"></span>
    <div>
      <button class="btn btn-sm" type="button" id="prev">上一页</button>
      <button class="btn btn-sm" type="button" id="next">下一页</button>
    </div>
  </div>
</section>
''';

String _manageBody(int maxUploadBytes, Map<String, Object?>? stats) {
  final covers = _statInt(stats?['covers']);
  final bytes = _statInt(stats?['bytes']);
  final hitRate = _statDouble(stats?['hitRate']);
  final uploads = _statInt(stats?['upload']);
  final maxBytes = _statInt(stats?['maxBytes']);
  final daily = stats?['daily'] is List ? stats!['daily']! as List : const <Object?>[];
  var peak = 1;
  var total = 0;
  for (final entry in daily) {
    final count = _statInt(entry is Map ? entry['uploads'] : null);
    if (count > peak) peak = count;
    total += count;
  }
  final bars = StringBuffer();
  for (final entry in daily) {
    final map = entry is Map ? entry : const <Object?, Object?>{};
    final count = _statInt(map['uploads']);
    final day = '${map['day'] ?? ''}';
    final height = count > 0
        ? (count / peak * 100).round().clamp(6, 100)
        : 2;
    bars.write(
      '<div class="daily-col" title="${_escapeText('$day · $count 次')}">'
      '<div class="daily-bar-wrap"><div class="daily-bar${count > 0 ? ' has-value' : ''}" style="height:$height%"></div></div>'
      '<div class="daily-count">$count</div>'
      '<div class="daily-label">${_escapeText(day.length > 5 ? day.substring(5) : day)}</div>'
      '</div>',
    );
  }
  return '''
<section class="admin-hero">
  <div>
    <h1>封面管理</h1>
    <p>上传、查看与删除本机索引中的封面。删除后对应的图片地址立即失效。</p>
  </div>
</section>
<section class="panel">
  <div class="panel-head"><h2>上传封面</h2><span class="hint">JPEG / PNG / WebP，最大 ${_mib(maxUploadBytes)}</span></div>
  <form class="form-grid" id="upload-form">
    <label class="field"><span class="field-label">艺人</span>
      <input class="input" name="artist" placeholder="可留空" autocomplete="off">
    </label>
    <label class="field"><span class="field-label">专辑</span>
      <input class="input" name="album" placeholder="艺人留空时必填" autocomplete="off">
    </label>
    <div class="field"><span class="field-label">封面文件</span>
      <label class="file-field">
        <input type="file" name="file" accept="image/jpeg,image/png,image/webp" required>
        <span class="file-name" id="file-name">未选择文件</span>
        <span class="file-action">选择</span>
      </label>
    </div>
    <div class="field"><span class="field-label">已有封面时</span>
      ${dropdown(id: 'upload-force', name: 'force', options: const {'': '保留原封面', '1': '替换为本次上传'}, ariaLabel: '已有封面时')}
    </div>
    <div class="field" style="grid-column:1/-1;display:flex;align-items:center;gap:12px">
      <button class="btn btn-primary" type="submit" id="upload-button">上传</button>
      <span class="hint" id="upload-status"></span>
    </div>
  </form>
  <div class="progress" id="upload-progress" hidden><span></span></div>
</section>
<section class="panel section-gap">
  <div class="panel-head"><h2>统计</h2><span class="hint" id="stats-limit">${maxBytes > 0 ? '存储上限 ${_formatBytes(maxBytes)}' : '—'}</span></div>
  <div class="stat-grid">
    <div class="stat-card"><div class="stat-label">封面数量</div><div class="stat-value" id="stat-covers">${stats == null ? '—' : _formatNumber(covers)}</div><div class="stat-sub">按哈希去重</div></div>
    <div class="stat-card"><div class="stat-label">占用空间</div><div class="stat-value" id="stat-bytes">${stats == null ? '—' : _formatBytes(bytes)}</div><div class="stat-sub">原图与缩略图合计</div></div>
    <div class="stat-card"><div class="stat-label">查找命中率</div><div class="stat-value" id="stat-hitrate">${stats == null ? '—' : '${(hitRate * 100).round()}%'}</div><div class="stat-sub">命中次数 / 查找次数</div></div>
    <div class="stat-card"><div class="stat-label">上传次数</div><div class="stat-value" id="stat-upload">${stats == null ? '—' : _formatNumber(uploads)}</div><div class="stat-sub">含未改写的重复上传</div></div>
  </div>
  <div class="panel-head section-gap"><h2>近 14 天上传</h2><span class="hint" id="daily-total">${stats == null ? '—' : '合计 ${_formatNumber(total)} 次'}</span></div>
  <div class="daily-chart" id="daily-chart">$bars</div>
</section>
<section class="panel section-gap">
  <div class="panel-head">
    <h2>已存封面</h2>
    <div class="head-meta">
      <button class="filter-chip" type="button" id="manage-filter" hidden></button>
      <span class="hint" id="manage-count">${stats == null ? '—' : '共 ${_formatNumber(covers)} 张'}</span>
    </div>
  </div>
  <div class="manage-list" id="manage-list"></div>
  <div class="cover-toolbar section-gap">
    <span class="hint" id="manage-range"></span>
    <div>
      <button class="btn btn-sm" type="button" id="manage-prev">上一页</button>
      <button class="btn btn-sm" type="button" id="manage-next">下一页</button>
    </div>
  </div>
</section>
  ''';
}

String _docsBody(String markdown) => '''
<div class="docs-hero">
  <h1>接口文档</h1>
  <p>封面检索、上传与分发接口。</p>
</div>
<div class="docs-toolbar">
  <div class="segmented" id="docs-mode" role="tablist" aria-label="文档视图">
    <button type="button" class="active" data-mode="render">${uiIcon('eye')}预览</button>
    <button type="button" data-mode="source">${uiIcon('code')}原文</button>
  </div>
  <div class="toolbar-right">
    <button class="btn btn-secondary btn-sm" type="button" id="copy-markdown">
      ${uiIcon('copy')}<span>复制原文</span>
    </button>
    <a class="btn btn-ghost btn-sm" href="/docs?raw=1" target="_blank" rel="noopener">
      ${uiIcon('external')}<span>原始文件</span>
    </a>
  </div>
</div>
<div class="docs-layout" id="docs-layout">
  <aside class="docs-toc" aria-label="目录">
    <p class="docs-toc-title">目录</p>
    <nav class="docs-toc-list" id="docs-toc"></nav>
  </aside>
  <div class="docs-content">
    <article class="markdown-body" id="docs-rendered"></article>
    <pre class="markdown-source" id="docs-source-view" hidden></pre>
  </div>
</div>
<script type="application/json" id="docs-source">${_jsonForScript(markdown)}</script>
''';

String _jsonForScript(Object? value) =>
    jsonEncode(value).replaceAll('<', r'\u003c').replaceAll('>', r'\u003e');


int _statInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse('${value ?? ''}') ?? 0;
}

double _statDouble(Object? value) {
  if (value is num) return value.toDouble();
  return double.tryParse('${value ?? ''}') ?? 0;
}

String _formatNumber(int value) {
  final digits = value.abs().toString();
  final buffer = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buffer.write(',');
    buffer.write(digits[i]);
  }
  return value < 0 ? '-${buffer.toString()}' : buffer.toString();
}

String _formatBytes(int value) {
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var size = value.toDouble();
  var unit = 0;
  while (size >= 1024 && unit < units.length - 1) {
    size /= 1024;
    unit += 1;
  }
  final text = unit == 0 ? size.toStringAsFixed(0) : size.toStringAsFixed(1);
  return '$text ${units[unit]}';
}

String _escapeText(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

String _mib(int bytes) {
  final mib = bytes / (1024 * 1024);
  final text = mib >= 10 || mib == mib.roundToDouble()
      ? mib.round().toString()
      : mib.toStringAsFixed(1);
  return '$text MiB';
}

/// Search page script. Data comes from `GET /api/covers`.
const String homeJs = r'''
(function () {
  var L = window.Lain;
  var grid = document.getElementById('cover-results');
  var countNode = document.getElementById('result-count');
  var rangeNode = document.getElementById('cover-range');
  var prev = document.getElementById('prev');
  var next = document.getElementById('next');
  var form = document.getElementById('search-form');
  var reset = document.getElementById('reset');
  var filter = document.getElementById('result-filter');
  var state = { artist: '', album: '', hash: '', artistTag: '', artistName: '', limit: 24, offset: 0, total: 0, loading: false };

  function esc(value) { return L.escapeHtml(String(value == null ? '' : value)); }
  function fact(label, value) { return '<div><dt>' + esc(label) + '</dt><dd>' + esc(value) + '</dd></div>'; }

  function params() {
    var out = { limit: state.limit, offset: state.offset };
    if (state.artist) out.artist = state.artist;
    if (state.album) out.album = state.album;
    if (state.hash) out.hash = state.hash;
    if (state.artistTag) out.artistTag = state.artistTag;
    return out;
  }

  function labelName(label) {
    return label && label.name ? label.name : '#' + String((label && label.tag) || '').slice(0, 8);
  }

  function albumLine(item) {
    var names = (item.albums || []).map(labelName);
    return names.length ? '<div class="cover-album">' + esc(names.join('、')) + '</div>' : '';
  }

  function tagList(item) {
    var chips = (item.artists || []).map(function (label) {
      var name = labelName(label);
      return '<button class="tag" type="button" data-artist-tag="' + esc(label.tag) + '"' +
        ' data-artist-name="' + esc(name) + '">' + esc(name) + '</button>';
    });
    return chips.length ? '<div class="tag-list">' + chips.join('') + '</div>' : '';
  }

  function card(item) {
    var sizes = item.urls || {};
    var full = sizes.original || sizes['512'] || sizes['200'] || '';
    var thumb = sizes['512'] || sizes['200'] || full;
    var copy = sizes['512'] || full;
    return '<article class="cover-card">' +
      '<a class="cover-thumb" href="' + esc(full) + '" target="_blank" rel="noopener" aria-label="查看原图">' +
        '<img src="' + esc(thumb) + '" alt="" loading="lazy">' +
      '</a>' +
      '<div class="cover-body">' +
        '<a class="cover-hash" href="' + esc(full) + '" target="_blank" rel="noopener">' +
          esc(item.hash) + '</a>' +
        albumLine(item) +
        tagList(item) +
        '<dl class="cover-facts">' +
          fact('分辨率', item.width + ' × ' + item.height) +
          fact('体积', L.formatBytes(item.bytes)) +
          fact('使用', L.formatNumber(item.hits) + ' 次') +
          fact('更新', L.relativeTime(item.updatedAt)) +
        '</dl>' +
        '<div class="cover-actions">' +
          '<a class="btn btn-sm" href="' + esc(full) + '" target="_blank" rel="noopener">查看</a>' +
          '<button class="btn btn-sm btn-quiet" type="button" data-copy="' + esc(copy) + '">复制地址</button>' +
        '</div>' +
      '</div>' +
    '</article>';
  }

  function syncFilter() {
    if (!filter) return;
    if (state.artistTag) {
      filter.hidden = false;
      filter.innerHTML = esc(state.artistName) + '<span aria-hidden="true">×</span>';
      filter.setAttribute('aria-label', '清除艺术家筛选');
    } else {
      filter.hidden = true;
      filter.textContent = '';
    }
  }

  function syncFilter() {
    if (!filter) return;
    if (state.artistTag) {
      filter.hidden = false;
      filter.innerHTML = esc(state.artistName) + '<span aria-hidden="true">×</span>';
      filter.setAttribute('aria-label', '清除艺术家筛选');
    } else {
      filter.hidden = true;
      filter.textContent = '';
    }
  }

  function render(payload) {
    var items = payload.items || [];
    state.total = payload.total || 0;
    countNode.textContent = '共 ' + L.formatNumber(state.total) + ' 张';
    syncFilter();
    syncFilter();
    if (!items.length) {
      grid.innerHTML = '<div class="empty-state"><h3>没有找到封面</h3><p>换一个艺人或专辑名称，或者先在管理页上传封面。</p></div>';
      rangeNode.textContent = '';
      prev.disabled = true;
      next.disabled = true;
      return;
    }
    grid.innerHTML = '<div class="cover-grid">' + items.map(card).join('') + '</div>';
    var from = state.offset + 1;
    var to = state.offset + items.length;
    rangeNode.textContent = '第 ' + L.formatNumber(from) + '–' + L.formatNumber(to) + ' 张';
    prev.disabled = state.offset <= 0;
    next.disabled = state.offset + items.length >= state.total;
  }

  function load() {
    if (state.loading) return;
    state.loading = true;
    L.requestJSON('/api/covers', null, params()).then(render).catch(function (error) {
      if (error && (error.status === 401 || error.status === 403)) { location.reload(); return; }
      grid.innerHTML = '<div class="empty-state"><h3>读取失败</h3><p>' + esc(error && error.message ? error.message : '请稍后重试。') + '</p></div>';
      L.toast('封面列表读取失败', 'error');
    }).then(function () { state.loading = false; });
  }

  form.addEventListener('submit', function (event) {
    event.preventDefault();
    var data = new FormData(form);
    state.artist = String(data.get('artist') || '').trim();
    state.album = String(data.get('album') || '').trim();
    state.hash = String(data.get('hash') || '').trim().toLowerCase();
    state.artistTag = '';
    state.artistName = '';
    state.offset = 0;
    load();
  });

  reset.addEventListener('click', function () {
    form.reset();
    state.artist = state.album = state.hash = '';
    state.artistTag = state.artistName = '';
    state.offset = 0;
    load();
  });

  prev.addEventListener('click', function () {
    state.offset = Math.max(0, state.offset - state.limit);
    load();
  });

  next.addEventListener('click', function () {
    state.offset += state.limit;
    load();
  });

  grid.addEventListener('click', function (event) {
    var chip = event.target.closest('[data-artist-tag]');
    if (chip) {
      state.artist = '';
      state.album = '';
      state.hash = '';
      if (form) form.reset();
      state.artistTag = chip.getAttribute('data-artist-tag') || '';
      state.artistName = chip.getAttribute('data-artist-name') || '';
      state.offset = 0;
      load();
      return;
    }
    var target = event.target.closest('[data-copy]');
    if (!target) return;
    L.copyText(target.getAttribute('data-copy')).then(function () {
      L.toast('地址已复制', 'success');
    }).catch(function () {
      L.toast('复制失败', 'error');
    });
  });

  if (filter) {
    filter.addEventListener('click', function () {
      state.artistTag = '';
      state.artistName = '';
      state.offset = 0;
      load();
    });
  }

  load();
})();
''';

/// Management page script. Upload, delete and statistics.
const String manageJs = r'''
(function () {
  var L = window.Lain;
  var list = document.getElementById('manage-list');
  var countNode = document.getElementById('manage-count');
  var rangeNode = document.getElementById('manage-range');
  var prev = document.getElementById('manage-prev');
  var next = document.getElementById('manage-next');
  var form = document.getElementById('upload-form');
  var button = document.getElementById('upload-button');
  var statusNode = document.getElementById('upload-status');
  var progress = document.getElementById('upload-progress');
  var bar = progress.querySelector('span');
  var fileInput = form.querySelector('input[type="file"]');
  var fileName = document.getElementById('file-name');
  var filter = document.getElementById('manage-filter');
  var state = { limit: 24, offset: 0, total: 0, loading: false, artistTag: '', artistName: '' };

  function esc(value) { return L.escapeHtml(String(value == null ? '' : value)); }

  function resetFileLabel() {
    if (!fileName) return;
    fileName.textContent = '未选择文件';
    fileName.classList.remove('has-file');
  }

  if (fileInput && fileName) {
    fileInput.addEventListener('change', function () {
      var file = fileInput.files && fileInput.files[0];
      fileName.textContent = file ? file.name : '未选择文件';
      fileName.classList.toggle('has-file', Boolean(file));
    });
  }

  function labelName(label) {
    return label && label.name ? label.name : '#' + String((label && label.tag) || '').slice(0, 8);
  }

  function row(item) {
    var sizes = item.urls || {};
    var thumb = sizes['200'] || sizes['512'] || sizes.original || '';
    var albums = (item.albums || []).map(labelName);
    var chips = (item.artists || []).map(function (label) {
      var name = labelName(label);
      return '<button class="tag" type="button" data-artist-tag="' + esc(label.tag) + '"' +
        ' data-artist-name="' + esc(name) + '">' + esc(name) + '</button>';
    });
    return '<div class="manage-row">' +
      '<img class="manage-thumb" src="' + esc(thumb) + '" alt="" loading="lazy">' +
      '<div class="manage-main"><div class="manage-hash">' + esc(item.hash) + '</div>' +
        (albums.length ? '<div class="manage-album">' + esc(albums.join('、')) + '</div>' : '') +
        (chips.length ? '<div class="tag-list manage-tags">' + chips.join('') + '</div>' : '') +
        '<div class="manage-meta">' + esc(item.width + ' × ' + item.height + ' · ' + L.formatBytes(item.bytes)) +
        (item.keys > 1 ? ' · ' + esc(item.keys) + ' 个索引' : '') + '</div></div>' +
      '<span class="manage-fact">使用 ' + esc(L.formatNumber(item.hits)) + '</span>' +
      '<span class="manage-fact">' + esc(L.relativeTime(item.updatedAt)) + '</span>' +
      '<a class="btn btn-sm btn-quiet" href="' + esc(sizes.original || thumb) + '" target="_blank" rel="noopener">查看</a>' +
      '<button class="btn btn-sm btn-danger" type="button" data-delete="' + esc(item.hash) + '">删除</button>' +
    '</div>';
  }

  function syncFilter() {
    if (!filter) return;
    if (state.artistTag) {
      filter.hidden = false;
      filter.innerHTML = esc(state.artistName) + '<span aria-hidden="true">×</span>';
      filter.setAttribute('aria-label', '清除艺术家筛选');
    } else {
      filter.hidden = true;
      filter.textContent = '';
    }
  }

  function render(payload) {
    var items = payload.items || [];
    state.total = payload.total || 0;
    countNode.textContent = '共 ' + L.formatNumber(state.total) + ' 张';
    syncFilter();
    syncFilter();
    if (!items.length) {
      list.innerHTML = '<div class="empty-state"><h3>还没有封面</h3><p>在上方选择一张图片上传，索引会立即出现在这里。</p></div>';
      rangeNode.textContent = '';
      prev.disabled = true;
      next.disabled = true;
      return;
    }
    list.innerHTML = items.map(row).join('');
    rangeNode.textContent = '第 ' + L.formatNumber(state.offset + 1) + '–' +
      L.formatNumber(state.offset + items.length) + ' 张';
    prev.disabled = state.offset <= 0;
    next.disabled = state.offset + items.length >= state.total;
  }

  function loadList() {
    if (state.loading) return Promise.resolve();
    state.loading = true;
    var params = { limit: state.limit, offset: state.offset };
    if (state.artistTag) params.artistTag = state.artistTag;
    return L.requestJSON('/api/covers', null, params)
      .then(render)
      .catch(function (error) {
        if (error && (error.status === 401 || error.status === 403)) { location.reload(); return; }
        list.innerHTML = '<div class="empty-state"><h3>读取失败</h3><p>' +
          esc(error && error.message ? error.message : '请稍后重试。') + '</p></div>';
      })
      .then(function () { state.loading = false; });
  }

  function loadStats() {
    return L.requestJSON('/api/manage/stats').then(function (stats) {
      document.getElementById('stat-covers').textContent = L.formatNumber(stats.covers || 0);
      document.getElementById('stat-bytes').textContent = L.formatBytes(stats.bytes || 0);
      var rate = Number(stats.hitRate || 0);
      document.getElementById('stat-hitrate').textContent = Math.round(rate * 100) + '%';
      document.getElementById('stat-upload').textContent = L.formatNumber(stats.upload || 0);
      document.getElementById('stats-limit').textContent = '存储上限 ' + L.formatBytes(stats.maxBytes || 0);
      var daily = stats.daily || [];
      var max = 1;
      var sum = 0;
      daily.forEach(function (day) { max = Math.max(max, day.uploads || 0); sum += day.uploads || 0; });
      document.getElementById('daily-total').textContent = '合计 ' + L.formatNumber(sum) + ' 次';
      var chart = document.getElementById('daily-chart');
      chart.innerHTML = daily.map(function (day) {
        var count = day.uploads || 0;
        var height = count > 0 ? Math.max(6, Math.round(count / max * 100)) : 2;
        return '<div class="daily-col" title="' + esc(day.day + ' · ' + count + ' 次') + '">' +
          '<div class="daily-bar-wrap"><div class="daily-bar' + (count > 0 ? ' has-value' : '') + '" style="height:' + height + '%"></div></div>' +
          '<div class="daily-count">' + count + '</div>' +
          '<div class="daily-label">' + esc(day.day.slice(5)) + '</div>' +
        '</div>';
      }).join('');
    }).catch(function (error) {
      if (error && (error.status === 401 || error.status === 403)) { location.reload(); }
    });
  }

  if (filter) {
    filter.addEventListener('click', function () {
      state.artistTag = '';
      state.artistName = '';
      state.offset = 0;
      loadList();
    });
  }

  prev.addEventListener('click', function () {
    state.offset = Math.max(0, state.offset - state.limit);
    loadList();
  });

  next.addEventListener('click', function () {
    state.offset += state.limit;
    loadList();
  });

  list.addEventListener('click', function (event) {
    var chip = event.target.closest('[data-artist-tag]');
    if (chip) {
      var tag = chip.getAttribute('data-artist-tag') || '';
      var name = chip.getAttribute('data-artist-name') || '';
      state.artistTag = state.artistTag === tag ? '' : tag;
      state.artistName = state.artistTag ? name : '';
      state.offset = 0;
      loadList();
      return;
    }
    var target = event.target.closest('[data-delete]');
    if (!target) return;
    var hash = target.getAttribute('data-delete');
    L.confirm({
      title: '删除封面',
      message: '哈希 ' + hash.slice(0, 12) + '…，删除后该图片地址立即返回 404。',
      confirmLabel: '删除'
    }).then(function (agreed) {
      if (!agreed) return;
      target.disabled = true;
      L.requestJSON('/api/v1/covers/' + hash, { method: 'DELETE' }).then(function () {
        L.toast('封面已删除', 'success');
        return Promise.all([loadList(), loadStats()]);
      }).catch(function (error) {
        if (error && (error.status === 401 || error.status === 403)) { location.reload(); return; }
        L.toast(error && error.message ? error.message : '删除失败', 'error');
        target.disabled = false;
      });
    });
  });

  form.addEventListener('submit', function (event) {
    event.preventDefault();
    var data = new FormData(form);
    var file = data.get('file');
    if (!file || !file.size) { L.toast('请选择图片文件', 'error'); return; }
    var artist = String(data.get('artist') || '').trim();
    var album = String(data.get('album') || '').trim();
    var force = String(data.get('force') || '') === '1';
    if (!artist && !album) { L.toast('艺人与专辑至少填写一项', 'error'); return; }
    button.disabled = true;
    statusNode.textContent = '上传中';
    progress.hidden = false;
    bar.style.width = '0%';

    var query = '?artist=' + encodeURIComponent(artist) + '&album=' + encodeURIComponent(album) + (force ? '&force=1' : '');
    var xhr = new XMLHttpRequest();
    xhr.open('POST', '/api/v1/covers' + query);
    xhr.setRequestHeader('Content-Type', file.type || 'application/octet-stream');
    xhr.upload.onprogress = function (progressEvent) {
      if (!progressEvent.lengthComputable) return;
      bar.style.width = Math.round(progressEvent.loaded / progressEvent.total * 100) + '%';
    };
    xhr.onload = function () {
      button.disabled = false;
      progress.hidden = true;
      var payload = null;
      try { payload = JSON.parse(xhr.responseText); } catch (_) { payload = null; }
      if (xhr.status === 401 || xhr.status === 403) { location.reload(); return; }
      if (xhr.status !== 200 && xhr.status !== 201) {
        var message = payload && payload.error && payload.error.message ? payload.error.message : '上传失败（HTTP ' + xhr.status + '）';
        statusNode.textContent = '';
        L.toast(message, 'error');
        return;
      }
      statusNode.textContent = '';
      L.toast(payload && payload.hit ? '已存在相同封面，未覆盖' : '封面已保存', 'success');
      form.reset();
      resetFileLabel();
      loadList();
      loadStats();
    };
    xhr.onerror = function () {
      button.disabled = false;
      progress.hidden = true;
      statusNode.textContent = '';
      L.toast('网络错误，上传未完成', 'error');
    };
    xhr.send(file);
  });

  loadList();
  loadStats();
})();
''';


/// Page script, served as `/assets/docs.js`.
///
/// A small Markdown renderer: headings, tables, fenced code, lists, quotes,
/// links and inline marks are all the API document needs, and it avoids a
/// runtime dependency on a Markdown library.
const String docsJs = r'''
(function () {
  'use strict';
  const L = window.Lain;
  const { $, $$, escapeHtml, toast, copyText } = L;
  const source = JSON.parse($('#docs-source').textContent || '""').replace(/\r\n?/g, '\n');
  const rendered = $('#docs-rendered');
  const rawView = $('#docs-source-view');
  const toc = $('#docs-toc');
  const layout = $('#docs-layout');
  let mode = 'render';

  function escapeAttr(value) {
    return escapeHtml(value).replace(/`/g, '&#96;');
  }

  // The manual escapes `<hash>` as `&lt;hash&gt;` so it survives GitHub's
  // renderer; decoding here keeps both the text and the heading anchors right.
  function decodeEntities(text) {
    return String(text).replace(/&(lt|gt|amp|quot|apos|nbsp);/g, (_, name) => ({
      lt: '<', gt: '>', amp: '&', quot: '"', apos: "'", nbsp: ' '
    })[name]);
  }

  function slugify(text) {
    return String(text)
      .toLowerCase()
      .replace(/[^\p{L}\p{N}\s-]/gu, '')
      .trim()
      .replace(/\s/g, '-');
  }

  function inline(text) {
    const codes = [];
    let value = String(text).replace(/`([^`]+)`/g, (_, code) => {
      codes.push(code);
      return '\u0000CODE' + (codes.length - 1) + '\u0000';
    });
    value = escapeHtml(decodeEntities(value));
    value = value.replace(/\[([^\]]+)\]\(([^)\s]+)\)/g, (match, label, url) => {
      const external = /^https?:\/\//i.test(url);
      return '<a href="' + escapeAttr(url) + '"' +
        (external ? ' target="_blank" rel="noopener"' : '') + '>' + label + '</a>';
    });
    value = value.replace(/\*\*([^*]+)\*\*/g, '<strong>$1</strong>');
    value = value.replace(/(^|[^*])\*([^*\n]+)\*(?!\*)/g, '$1<em>$2</em>');
    value = value.replace(/\u0000CODE(\d+)\u0000/g, (_, index) =>
      '<code>' + escapeHtml(codes[Number(index)]) + '</code>');
    return value;
  }

  function codeBlock(language, body) {
    const lang = language || 'text';
    return '<div class="code-block"><div class="code-head"><span class="code-lang">' +
      escapeHtml(lang) + '</span><button class="code-copy" type="button" data-code-copy>复制</button></div>' +
      '<pre><code>' + escapeHtml(body) + '</code></pre></div>';
  }

  function splitRow(line) {
    let value = line.trim();
    if (value.startsWith('|')) value = value.slice(1);
    if (value.endsWith('|')) value = value.slice(0, -1);
    return value.split('|').map((cell) => cell.trim());
  }

  function isTableSeparator(line) {
    return /^\s*\|?\s*:?-{3,}:?\s*(\|\s*:?-{3,}:?\s*)+\|?\s*$/.test(line);
  }

  function renderTable(lines, start) {
    const header = splitRow(lines[start]);
    const separator = splitRow(lines[start + 1]);
    const aligns = separator.map((cell) => {
      const left = cell.startsWith(':');
      const right = cell.endsWith(':');
      return left && right ? 'center' : right ? 'right' : left ? 'left' : '';
    });
    let index = start + 2;
    const rows = [];
    while (index < lines.length && lines[index].trim() && lines[index].includes('|')) {
      rows.push(splitRow(lines[index]));
      index++;
    }
    const cell = (tag, value, columnIndex) => {
      const align = aligns[columnIndex];
      return '<' + tag + (align ? ' style="text-align:' + align + '"' : '') + '>' + inline(value) + '</' + tag + '>';
    };
    let html = '<table><thead><tr>';
    header.forEach((value, columnIndex) => { html += cell('th', value, columnIndex); });
    html += '</tr></thead><tbody>';
    rows.forEach((row) => {
      html += '<tr>';
      header.forEach((_, columnIndex) => { html += cell('td', row[columnIndex] || '', columnIndex); });
      html += '</tr>';
    });
    html += '</tbody></table>';
    return { html, next: index };
  }

  function isBlockStart(lines, index) {
    const line = lines[index];
    if (!line.trim()) return true;
    if (/^\s*```/.test(line)) return true;
    if (/^\s{0,3}#{1,6}\s+/.test(line)) return true;
    if (/^\s{0,3}([-*_])(?:\s*\1){2,}\s*$/.test(line)) return true;
    if (/^\s*>/.test(line)) return true;
    if (/^\s*(?:[-*+]|\d+\.)\s+/.test(line)) return true;
    if (line.includes('|') && index + 1 < lines.length && isTableSeparator(lines[index + 1])) return true;
    return false;
  }

  function renderMarkdown(text) {
    const lines = text.split('\n');
    const headings = [];
    let html = '';
    let index = 0;
    while (index < lines.length) {
      const line = lines[index];
      if (!line.trim()) { index++; continue; }

      const fence = line.match(/^\s*```\s*([^\s`]*)\s*$/);
      if (fence) {
        const language = fence[1] || '';
        const body = [];
        index++;
        while (index < lines.length && !/^\s*```\s*$/.test(lines[index])) {
          body.push(lines[index]);
          index++;
        }
        index++;
        html += codeBlock(language, body.join('\n'));
        continue;
      }

      const heading = line.match(/^\s{0,3}(#{1,6})\s+(.*?)\s*#*\s*$/);
      if (heading) {
        const level = heading[1].length;
        const title = decodeEntities(heading[2].trim());
        const id = slugify(title);
        headings.push({ level, id, title });
        html += '<h' + level + ' id="' + escapeAttr(id) + '"><span class="heading-text">' + inline(title) +
          '</span><a class="heading-anchor" href="#' + escapeAttr(id) + '" aria-hidden="true">#</a></h' + level + '>';
        index++;
        continue;
      }

      if (/^\s{0,3}([-*_])(?:\s*\1){2,}\s*$/.test(line)) {
        html += '<hr>';
        index++;
        continue;
      }

      if (line.includes('|') && index + 1 < lines.length && isTableSeparator(lines[index + 1])) {
        const table = renderTable(lines, index);
        html += table.html;
        index = table.next;
        continue;
      }

      if (/^\s*>/.test(line)) {
        const quote = [];
        while (index < lines.length && /^\s*>/.test(lines[index])) {
          quote.push(lines[index].replace(/^\s*>\s?/, ''));
          index++;
        }
        html += '<blockquote><p>' + inline(quote.join(' ')) + '</p></blockquote>';
        continue;
      }

      if (/^\s*(?:[-*+]|\d+\.)\s+/.test(line)) {
        const ordered = /^\s*\d+\./.test(line);
        const items = [];
        while (index < lines.length) {
          const item = lines[index].match(/^\s*(?:[-*+]|\d+\.)\s+(.*)$/);
          if (!item) break;
          let body = item[1].trim();
          index++;
          while (index < lines.length && lines[index].trim() && !isBlockStart(lines, index)) {
            body += ' ' + lines[index].trim();
            index++;
          }
          items.push(body);
        }
        html += '<' + (ordered ? 'ol' : 'ul') + '>' +
          items.map((item) => '<li>' + inline(item) + '</li>').join('') +
          '</' + (ordered ? 'ol' : 'ul') + '>';
        continue;
      }

      const paragraph = [];
      while (index < lines.length && !isBlockStart(lines, index)) {
        paragraph.push(lines[index].trim());
        index++;
      }
      if (paragraph.length) {
        html += '<p>' + inline(paragraph.join(' ')) + '</p>';
      } else {
        index++;
      }
    }
    return { html, headings };
  }

  function buildToc(headings) {
    const useful = headings.filter((heading) => heading.level === 2 || heading.level === 3);
    toc.innerHTML = useful.map((heading) =>
      '<a class="depth-' + heading.level + '" href="#' + escapeAttr(heading.id) + '" data-target="' +
      escapeAttr(heading.id) + '">' + escapeHtml(heading.title) + '</a>').join('');
  }

  function applyMode(next) {
    mode = next;
    $$('#docs-mode button').forEach((button) => button.classList.toggle('active', button.dataset.mode === next));
    if (next === 'source') {
      rawView.textContent = source;
      rawView.hidden = false;
      rendered.hidden = true;
      layout.classList.add('source-mode');
      toc.parentElement.hidden = true;
    } else {
      rawView.hidden = true;
      rendered.hidden = false;
      layout.classList.remove('source-mode');
      toc.parentElement.hidden = false;
    }
  }

  try {
    const result = renderMarkdown(source);
    rendered.innerHTML = result.html;
    buildToc(result.headings);
  } catch (error) {
    rendered.innerHTML = '<p style="color:var(--danger)">Markdown 渲染失败：' + escapeHtml(error.message) + '</p>';
  }

  $('#docs-mode').addEventListener('click', (event) => {
    const button = event.target.closest('[data-mode]');
    if (button) applyMode(button.dataset.mode);
  });
  $('#copy-markdown').addEventListener('click', async () => {
    const ok = await copyText(source);
    toast(ok ? '已复制 Markdown 原文' : '复制失败', ok ? 'success' : 'error');
  });
  rendered.addEventListener('click', async (event) => {
    const button = event.target.closest('[data-code-copy]');
    if (!button) return;
    const code = button.closest('.code-block').querySelector('code');
    if (!code) return;
    const ok = await copyText(code.textContent);
    toast(ok ? '已复制代码' : '复制失败', ok ? 'success' : 'error');
  });

  // Keep the table of contents in sync with the article.
  const headingNodes = $$('#docs-rendered h2, #docs-rendered h3');
  const links = $$('#docs-toc a');
  function updateActiveToc() {
    if (mode !== 'render' || !headingNodes.length) return;
    let active = null;
    const threshold = 150;
    for (const heading of headingNodes) {
      if (heading.getBoundingClientRect().top <= threshold) active = heading.id;
      else break;
    }
    links.forEach((link) => link.classList.toggle('active', link.dataset.target === active));
  }
  let ticking = false;
  window.addEventListener('scroll', () => {
    if (ticking) return;
    ticking = true;
    requestAnimationFrame(() => { ticking = false; updateActiveToc(); });
  }, { passive: true });
  updateActiveToc();

  // Turn literal Markdown link targets into real smooth anchors.
  rendered.addEventListener('click', (event) => {
    const anchor = event.target.closest('a[href^="#"]');
    if (!anchor) return;
    const id = anchor.getAttribute('href').slice(1);
    const target = document.getElementById(id);
    if (!target) return;
    event.preventDefault();
    target.scrollIntoView({ behavior: 'smooth', block: 'start' });
    history.replaceState(null, '', '#' + id);
  });

  // Deep links open in the rendered view at the right heading.
  if (location.hash) {
    const target = document.getElementById(location.hash.slice(1));
    if (target) setTimeout(() => target.scrollIntoView({ block: 'start' }), 120);
  }
})();
''';
