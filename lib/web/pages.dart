import 'dart:convert';

import '../shared/service_info.dart';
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

String renderManagePage({int maxUploadBytes = 5 * 1024 * 1024}) => _shell(
  title: '管理',
  active: 'manage',
  body: _manageBody(maxUploadBytes),
  scripts: const ['/assets/manage.js'],
  config: {'maxUploadBytes': maxUploadBytes},
);

String renderDocsPage() => _shell(
  title: '接口文档',
  active: 'docs',
  body: _docsBody(),
  scripts: const [],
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
  <div class="panel-head"><h2>查找</h2><span class="hint" id="result-count">—</span></div>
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

String _manageBody(int maxUploadBytes) => '''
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
      <label class="select-wrap">
        <select class="field-select" name="force">
          <option value="">保留原封面</option>
          <option value="1">替换为本次上传</option>
        </select>
        ${uiIcon('chevron')}
      </label>
    </div>
    <div class="field" style="grid-column:1/-1;display:flex;align-items:center;gap:12px">
      <button class="btn btn-primary" type="submit" id="upload-button">上传</button>
      <span class="hint" id="upload-status"></span>
    </div>
  </form>
  <div class="progress" id="upload-progress" hidden><span></span></div>
</section>
<section class="panel section-gap">
  <div class="panel-head"><h2>统计</h2><span class="hint" id="stats-limit">—</span></div>
  <div class="stat-grid">
    <div class="stat-card"><div class="stat-label">封面数量</div><div class="stat-value" id="stat-covers">—</div><div class="stat-sub">按哈希去重</div></div>
    <div class="stat-card"><div class="stat-label">占用空间</div><div class="stat-value" id="stat-bytes">—</div><div class="stat-sub">原图与缩略图合计</div></div>
    <div class="stat-card"><div class="stat-label">查找命中率</div><div class="stat-value" id="stat-hitrate">—</div><div class="stat-sub">命中次数 / 查找次数</div></div>
    <div class="stat-card"><div class="stat-label">上传次数</div><div class="stat-value" id="stat-upload">—</div><div class="stat-sub">含未改写的重复上传</div></div>
  </div>
  <div class="panel-head section-gap"><h2>近 14 天上传</h2><span class="hint" id="daily-total">—</span></div>
  <div class="daily-chart" id="daily-chart"></div>
</section>
<section class="panel section-gap">
  <div class="panel-head"><h2>已存封面</h2><span class="hint" id="manage-count">—</span></div>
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

String _docsBody() => '''
<div class="docs-hero">
  <h1>接口文档</h1>
  <p>封面检索、上传与分发接口。响应为 UTF-8 JSON；图片接口直接返回图片字节。</p>
  <p class="hint">默认端口 8387 · 接口版本 v1 · 服务版本 v$serviceVersion</p>
</div>
<div class="markdown-body">
<h2>认证</h2>
<p><code>/health</code>、<code>/covers/*</code>、<code>/favicon.svg</code> 与静态资源无需认证。其余 <code>/api/*</code> 需要 API 密钥，支持以下任一方式：</p>
<ul>
  <li><code>X-API-Key: &lt;key&gt;</code></li>
  <li><code>Authorization: Bearer &lt;key&gt;</code></li>
  <li>查询参数 <code>?api_key=&lt;key&gt;</code></li>
  <li>控制台登录后的会话 Cookie</li>
</ul>
<pre><code>curl -H "X-API-Key: admin@cover" http://localhost:8387/api/v1/stats</code></pre>
<p>密钥缺失或错误返回 HTTP 403；登录接口错误返回 HTTP 401。控制台页面在未登录时返回登录页。</p>

<h2>接口一览</h2>
<table>
  <thead><tr><th>方法</th><th>路径</th><th>说明</th></tr></thead>
  <tbody>
    <tr><td>GET</td><td><code>/api/v1/health</code></td><td>运行状态与库存统计</td></tr>
    <tr><td>GET</td><td><code>/api/v1/covers/lookup</code></td><td>按艺人、专辑查找封面</td></tr>
    <tr><td>POST</td><td><code>/api/v1/covers</code></td><td>上传封面</td></tr>
    <tr><td>GET</td><td><code>/covers/&lt;hash&gt;.jpg</code></td><td>读取缩略图</td></tr>
    <tr><td>GET</td><td><code>/covers/&lt;hash&gt;.&lt;ext&gt;</code></td><td>读取原图</td></tr>
    <tr><td>DELETE</td><td><code>/api/v1/covers/&lt;hash&gt;</code></td><td>删除封面</td></tr>
    <tr><td>GET</td><td><code>/api/v1/stats</code></td><td>累计统计</td></tr>
    <tr><td>GET</td><td><code>/api/logs</code></td><td>请求日志</td></tr>
  </tbody>
</table>

<h2>健康检查</h2>
<p>字段示例，数值随库存变化：</p>
<pre><code>GET /api/v1/health

{
  "ok": true,
  "version": "$serviceVersion",
  "covers": 0,
  "bytes": 0
}</code></pre>

<h2>查找封面</h2>
<pre><code>GET /api/v1/covers/lookup?artist=坂本龍一&amp;album=async&amp;size=512</code></pre>
<p><code>size</code> 可取 <code>200</code>、<code>512</code> 或 <code>original</code>，默认 <code>512</code>。命中返回 200：</p>
<pre><code>{
  "ok": true,
  "hit": true,
  "hash": "0f1e2d…",
  "url": "http://localhost:8387/covers/0f1e2d….jpg?size=512",
  "size": 512,
  "width": 1200,
  "height": 1200,
  "updatedAt": "2026-01-01T00:00:00.000Z"
}</code></pre>
<p>未命中返回 404：</p>
<pre><code>{"ok": true, "hit": false}</code></pre>

<h2>上传封面</h2>
<pre><code>curl -X POST "http://localhost:8387/api/v1/covers?artist=坂本龍一&amp;album=async" \\
  -H "X-API-Key: admin@cover" \\
  -H "Content-Type: image/jpeg" \\
  --data-binary @cover.jpg</code></pre>
<p>首次写入返回 201，同一键已有封面时返回 200 且不覆盖；<code>force=1</code> 时替换。<code>size</code> 决定响应 <code>url</code> 指向的版本，默认 512。原图按上传尺寸保存，只剥离 EXIF/GPS/ICC 等元数据；另生成 200 与 512 两档等比缩略图。</p>
<pre><code>{
  "ok": true,
  "hit": false,
  "hash": "0f1e2d…",
  "url": "http://localhost:8387/covers/0f1e2d….jpg?size=512",
  "width": 1200,
  "height": 1200
}</code></pre>

<h2>读取图片</h2>
<pre><code>GET /covers/0f1e2d….jpg?size=200
GET /covers/0f1e2d….jpg?size=512
GET /covers/0f1e2d….png</code></pre>
<p>缩略图走 <code>.jpg</code>，原图使用上传时的扩展名（<code>.jpg</code>、<code>.png</code>、<code>.webp</code>）。响应带 <code>ETag</code> 与 <code>Cache-Control: public, max-age=31536000, immutable</code>；<code>If-None-Match</code> 匹配时返回 304。路径只接受小写 64 位十六进制哈希，其他路径一律 404。</p>

<h2>删除封面</h2>
<pre><code>curl -X DELETE "http://localhost:8387/api/v1/covers/0f1e2d…" \\
  -H "X-API-Key: admin@cover"

{"ok": true}</code></pre>

<h2>统计</h2>
<pre><code>GET /api/v1/stats

{
  "ok": true,
  "covers": 0,
  "bytes": 0,
  "lookup": 0,
  "hit": 0,
  "upload": 0
}</code></pre>
<p><code>lookup</code> 与 <code>hit</code> 按查找请求累计；<code>upload</code> 按上传请求累计。</p>

<h2>错误</h2>
<p>错误响应同时包含文档约定的 <code>error</code> 对象与兼容字段：</p>
<pre><code>{
  "ok": false,
  "error": {"code": "invalid_image", "message": "unsupported image type"},
  "code": 415,
  "msg": "unsupported image type",
  "body": null
}</code></pre>
<table>
  <thead><tr><th>错误码</th><th>HTTP</th><th>场景</th></tr></thead>
  <tbody>
    <tr><td><code>invalid_key</code></td><td>400</td><td>艺人与专辑同时为空</td></tr>
    <tr><td><code>invalid_size</code></td><td>400</td><td>不支持的尺寸</td></tr>
    <tr><td><code>invalid_image</code></td><td>415</td><td>格式不是 JPEG / PNG / WebP</td></tr>
    <tr><td><code>too_large</code></td><td>413</td><td>超过单张上传上限</td></tr>
    <tr><td><code>decode_failed</code></td><td>422</td><td>图片无法解码或尺寸过小</td></tr>
    <tr><td><code>not_found</code></td><td>404</td><td>封面不存在</td></tr>
    <tr><td><code>unauthorized</code></td><td>403</td><td>密钥缺失或错误</td></tr>
    <tr><td><code>rate_limited</code></td><td>429</td><td>请求过于频繁，响应带 Retry-After</td></tr>
    <tr><td><code>internal</code></td><td>500</td><td>服务内部错误</td></tr>
  </tbody>
</table>

<h2>限制</h2>
<ul>
  <li>单张上传最大 5 MiB；库容量默认 2 GiB，超出后优先淘汰最久未使用的封面。</li>
  <li>接受 JPEG、PNG、WebP；WebP 原图会以 PNG 保存。</li>
  <li>元数据（EXIF、GPS、ICC）在服务端重新编码时丢弃。</li>
  <li>索引只保存密钥与封面的哈希，不保存艺人或专辑原文。</li>
</ul>
</div>
''';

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
  var grid = document.getElementById('cover-results');
  var countNode = document.getElementById('result-count');
  var rangeNode = document.getElementById('cover-range');
  var prev = document.getElementById('prev');
  var next = document.getElementById('next');
  var form = document.getElementById('search-form');
  var reset = document.getElementById('reset');
  var state = { artist: '', album: '', hash: '', limit: 24, offset: 0, total: 0, loading: false };

  function esc(value) { return L.escapeHtml(String(value == null ? '' : value)); }
  function fact(label, value) { return '<div><dt>' + esc(label) + '</dt><dd>' + esc(value) + '</dd></div>'; }

  function params() {
    var out = { limit: state.limit, offset: state.offset };
    if (state.artist) out.artist = state.artist;
    if (state.album) out.album = state.album;
    if (state.hash) out.hash = state.hash;
    return out;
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
        '<a class="cover-hash" href="' + esc(full) + '" target="_blank" rel="noopener" title="' + esc(item.hash) + '">' +
          esc(item.hash.slice(0, 16)) + '…</a>' +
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

  function render(payload) {
    var items = payload.items || [];
    state.total = payload.total || 0;
    countNode.textContent = '共 ' + L.formatNumber(state.total) + ' 张';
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
    state.offset = 0;
    load();
  });

  reset.addEventListener('click', function () {
    form.reset();
    state.artist = state.album = state.hash = '';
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
    var target = event.target.closest('[data-copy]');
    if (!target) return;
    L.copyText(target.getAttribute('data-copy')).then(function () {
      L.toast('地址已复制', 'success');
    }).catch(function () {
      L.toast('复制失败', 'error');
    });
  });

  load();
})();
''';

/// Management page script. Upload, delete and statistics.
const String manageJs = r'''
(function () {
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
  var state = { limit: 24, offset: 0, total: 0, loading: false };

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

  function row(item) {
    var sizes = item.urls || {};
    var thumb = sizes['200'] || sizes['512'] || sizes.original || '';
    return '<div class="manage-row">' +
      '<img class="manage-thumb" src="' + esc(thumb) + '" alt="" loading="lazy">' +
      '<div class="manage-main"><div class="manage-hash">' + esc(item.hash) + '</div>' +
        '<div class="manage-meta">' + esc(item.width + ' × ' + item.height + ' · ' + L.formatBytes(item.bytes)) + '</div></div>' +
      '<span class="manage-fact">使用 ' + esc(L.formatNumber(item.hits)) + '</span>' +
      '<span class="manage-fact">' + esc(L.relativeTime(item.updatedAt)) + '</span>' +
      '<a class="btn btn-sm btn-quiet" href="' + esc(sizes.original || thumb) + '" target="_blank" rel="noopener">查看</a>' +
      '<button class="btn btn-sm btn-danger" type="button" data-delete="' + esc(item.hash) + '">删除</button>' +
    '</div>';
  }

  function render(payload) {
    var items = payload.items || [];
    state.total = payload.total || 0;
    countNode.textContent = '共 ' + L.formatNumber(state.total) + ' 张';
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
    return L.requestJSON('/api/covers', null, { limit: state.limit, offset: state.offset })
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

  prev.addEventListener('click', function () {
    state.offset = Math.max(0, state.offset - state.limit);
    loadList();
  });

  next.addEventListener('click', function () {
    state.offset += state.limit;
    loadList();
  });

  list.addEventListener('click', function (event) {
    var target = event.target.closest('[data-delete]');
    if (!target) return;
    var hash = target.getAttribute('data-delete');
    if (!confirm('删除封面 ' + hash.slice(0, 12) + '…？删除后该图片地址立即返回 404。')) return;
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
