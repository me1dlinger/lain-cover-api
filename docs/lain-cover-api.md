# lain-cover-api 协议文档

封面缓存服务：以「艺术家 + 专辑」为键保存封面，返回可直接给车机/播放器使用的稳定 URL。
本文件只定义协议，不包含实现；APP 侧暂不接入（等服务的可用实现出来后再对接并测试）。

- 协议版本：`v1`
- 传输：HTTP/1.1，JSON（UTF-8），封面二进制按 `Content-Type: image/*`
- 默认端口：`8848`（可配置）
- 数据目录：`data/`（索引 + 封面文件），见第 7 节
- 鉴权：默认关闭（局域网使用）；开启时所有 `/api/v1/*` 与 `/covers/*` 需要请求头 `Authorization: Bearer <token>`

---

## 1. 设计目标与非目标

### 目标

1. 给同一张专辑的封面一个**稳定、可缓存、可长期复用**的 URL：`/covers/<sha256>.jpg`
2. APP 只要给出 `artist` + `album`，服务端负责「有就返回、没有就收下」。
3. 多台设备/多次安装共享同一份封面：同一专辑只保存一份，命中时零上传。
4. 手机端不必每次自己缩放、压缩、编码封面；服务端在入库时一次性生成 `200px` 与 `512px` 两种规格。
5. 服务不可达时不阻塞播放：APP 侧失败即回退本地位图。

### 非目标

- 不做音乐库扫描、不做元数据补全、不做歌词。
- 不保证封面「正确」：键相同即视为同一张专辑，服务端不判断艺术性。
- 不替代服务器（navidrome/emby）自带的封面接口；它只解决**本地文件**没有稳定 URL 的问题，并可作为在线源封面的可选代理。

---

## 2. 为什么需要它（背景与前提校正）

车机（经典蓝牙 AVRCP）读封面的真实链路是：手机侧的 AVRCP target 从媒体会话元数据里取**位图**，重编码成约 200×200 的 JPEG，通过 BIP/OBEX 推给车机；车机不会去抓任意 URL。因此：

- 「在线源稳定是因为传了服务器封面 URL」这个结论**不准确**。在线源稳定的实际原因是：切歌后第一帧会话项里**已经带有位图**（APP 预先准备好 512px/150KiB 小图），URL 只是同时附带的 `DISPLAY_ICON_URI`/`ALBUM_ART_URI` extras。
- 对本服务而言，URL 的价值在另一条链路上：
  1. 少部分车机/投屏协议（Android Auto、部分 smart-link 机型）确实会自行拉取 URI；
  2. APP 可以把服务端 URL 当作**位图的来源**（服务端已预缩放、已去重），避免每台手机重复解析大图；
  3. 本地文件封面缺失时，可跨设备共享一份（先上传过的设备服务其他设备）。

因此 APP 侧接入时的推荐形态与在线源完全一致：**位图 + URL 同时发布**，而不是只发 URL。

---

## 3. 键的规则

### 3.1 归一化

客户端与服务端都必须按同一规则归一化后再比较：

1. Unicode NFC；
2. 去掉首尾空白，内部连续空白折叠为单个空格；
3. 大小写折叠（`toLowerCase`，不做 locale 特化）；
4. 去掉零宽字符（U+200B/U+200C/U+200D/U+FEFF）；
5. `album` 为空且 `artist` 非空时，键退化为 `artist|`（单曲/无专辑场景）；
6. 两者都为空 → 直接返回 `400 invalid_key`。

键串：`"<artist>|<album>"`，服务端对键串做 SHA-256，索引里存哈希，不存原文（避免路径/编码问题）。

### 3.2 已知局限（有意接受）

- 同名不同版（Deluxe/Remaster）会共用一张封面；不做版本区分。
- 合辑里的不同艺术家会各存一份；如要合并，客户端可在 `artist` 传空串退化为 `|album`。
- 同一专辑不同封面（换图）默认**先入为主**；需要替换时用 `force=1`（见 5.3）。

---

## 4. 接口一览

| 方法 | 路径 | 用途 |
| --- | --- | --- |
| GET | `/api/v1/health` | 存活与容量 |
| GET | `/api/v1/covers/lookup` | 按键查询，命中返回 URL |
| POST | `/api/v1/covers` | 上传封面（幂等） |
| GET | `/covers/{hash}.jpg` | 取封面，不可变缓存 |
| GET | `/api/v1/stats` | 命中率等统计（可选） |
| DELETE | `/api/v1/covers/{hash}` | 管理用删除（可选，需 token） |

### 4.1 GET /api/v1/health

```json
{ "ok": true, "version": "1.0.0", "covers": 1284, "bytes": 419430400 }
```

### 4.2 GET /api/v1/covers/lookup

查询参数：

| 参数 | 必填 | 说明 |
| --- | --- | --- |
| `artist` | 是（可为空串） | 艺术家 |
| `album` | 是（可为空串） | 专辑 |
| `size` | 否 | 期望规格：`200` / `512` / `original`，默认 `512` |

命中（HTTP 200）：

```json
{
  "ok": true,
  "hit": true,
  "hash": "9f2c…",
  "url": "http://192.168.1.10:8848/covers/9f2c….jpg?size=512",
  "size": 512,
  "width": 512,
  "height": 512,
  "updatedAt": "2026-12-15T01:20:00Z"
}
```

未命中（HTTP 404）：

```json
{ "ok": true, "hit": false }
```

说明：

- `url` 必须能被**手机**访问到（服务部署在局域网时填局域网地址；公网部署时填公网地址）。服务端按请求的 `Host` 生成绝对 URL 还是由配置写死，见 8.1。
- `url` 带 `?size=`，客户端不要自行拼接或改写路径。

### 4.3 POST /api/v1/covers

上传封面（`Content-Type: image/jpeg`、`image/png`、`image/webp`；请求体即图片字节）。

查询参数：

| 参数 | 必填 | 说明 |
| --- | --- | --- |
| `artist` | 是 | 同 4.2 |
| `album` | 是 | 同 4.2 |
| `force` | 否 | `1` 时用本次上传替换该键已有的封面 |

响应：

| 状态 | 含义 | 响应体 |
| --- | --- | --- |
| 201 | 新入库 | `{"ok":true,"hit":false,"hash":"…","url":"…","width":…,"height":…}` |
| 200 | 已存在同键同图（幂等）或该键已有封面且未 force | `{"ok":true,"hit":true,"hash":"…","url":"…"}` |
| 400 | 参数/图片不合法 | 错误体 |
| 413 | 超过大小限制 | 错误体 |
| 415 | 不支持的图片类型 | 错误体 |
| 422 | 能识别类型但解码失败 | 错误体 |

幂等规则：

- 同一键重复上传**同一张图**（内容 sha256 相同）→ 200，不再写盘。
- 同一键上传**不同图**且没有 `force=1` → 200 + 已有封面 URL（先入为主），客户端收到 200 即视为完成。
- `force=1` 且不同图 → 201 + 新 URL（新 hash，URL 因此天然不可变）。

### 4.4 GET /covers/{hash}.jpg

- 路径只接受 64 位小写十六进制 hash，其余一律 404（避免路径穿越）。
- `size` 参数：`200` / `512` / `original`，缺省 `512`。
- 响应头：`Content-Type: image/jpeg`（`original` 保留原格式）、`Cache-Control: public, max-age=31536000, immutable`、`ETag: "<hash>-<size>"`。
- `If-None-Match` 命中返回 304。
- 文件不存在返回 404（JSON 错误体亦可，缓存层按 404 处理）。

### 4.5 GET /api/v1/stats（可选）

```json
{ "ok": true, "covers": 1284, "bytes": 419430400, "lookup": 9021, "hit": 7788, "upload": 1284 }
```

### 4.6 DELETE /api/v1/covers/{hash}（可选）

需要 token。删除索引项与文件，返回 `{"ok":true}`。

---

## 5. 客户端调用流程（APP 侧将来接入）

```
播放本地歌曲 S：
  artist, album = normalize(S.artist), normalize(S.album)

  1) GET /covers/lookup?artist=..&album=..&size=512
     - 200 hit  → url = resp.url；把 (key → url) 写进本地小缓存（带 TTL 7 天）
     - 404      → 进入 2)
     - 超时/网络错误 → 跳过本曲的服务，继续用本地位图（绝不阻塞播放）

  2) 需要上传时（APP 有可用封面字节，且该键未在「已知上传失败」集合里）：
     POST /covers?artist=..&album=..
     Body: 原始封面（APP 不预缩放，服务端处理）
     - 201/200 → url = resp.url，写本地 (key → url)
     - 413/415/422 → 记「该图不可用」，本曲不再重试
     - 其他 5xx → 记失败，指数退避（30s/2m/10m），本次播放不阻塞

  3) 媒体会话项同时发布：
     artCacheFile   = 本地 512px/150KiB 位图（手机通知栏与经典蓝牙车机都靠它）
     fetchableArtUri = url（给会抓 URI 的车机/投屏）
```

要点：

- 服务只是**增强**，不是依赖。任何失败都不影响本地播放、通知栏与在线源。
- 不并发上传同一键：单飞（in-flight set），避免重复 POST。
- 上传成功后可把 `url` 持久化到本地库（例如按 `artist|album` 哈希落一个 json），下次启动直接命中，连 lookup 都省掉。

---

## 6. 错误格式与状态码约定

所有错误：

```json
{ "ok": false, "error": { "code": "invalid_key", "message": "artist and album are both empty" } }
```

| code | HTTP | 含义 |
| --- | --- | --- |
| `invalid_key` | 400 | artist/album 都为空 |
| `invalid_size` | 400 | size 不是 200/512/original |
| `invalid_image` | 415 | Content-Type 不支持 |
| `too_large` | 413 | 超过 5 MiB |
| `decode_failed` | 422 | 图片无法解码 |
| `not_found` | 404 | hash/键不存在 |
| `unauthorized` | 401 | 需要 token 或 token 错误 |
| `rate_limited` | 429 | 触发限流（响应头 `Retry-After`） |
| `internal` | 500 | 服务端错误 |

---

## 7. 服务端存储与并发

### 7.1 布局

```
data/
  index.sqlite          # key_hash TEXT PRIMARY KEY, hash, width, height, updated_at
  covers/<h[0:2]>/<h>.jpg
  covers/<h[0:2]>/<h>_200.jpg
  covers/<h[0:2]>/<h>_512.jpg
  covers/<h[0:2]>/<h>_orig.<ext>
```

- 写文件：先写 `*.tmp` 再 `rename`（原子替换）。
- 同一 hash 的多种规格在入库时一次生成；`original` 保留上传原图。
- 索引与文件必须一致：写文件成功后才提交索引；启动时对账（索引缺失则忽略文件，索引存在但文件缺失则摘除索引项）。

### 7.2 并发与竞争

- 同一键并发上传：按键加锁（进程内 mutex；多进程部署用 SQLite 事务 + `INSERT OR IGNORE`）。
- 结果确定性：先入者胜，后到者读已有值返回 200。
- `force=1` 是唯一覆盖路径；覆盖后旧的 hash 文件可立即删除（URL 不可变，旧 URL 自然 404）。

### 7.3 容量

- 单张上限 5 MiB；入库后 200/512 规格通常各 20–80 KiB。
- 可选 `maxBytes`（默认 2 GiB）：超限时按 `updated_at` LRU 删除，保留最近使用。
- 命中统计用于判断是否有必要做预取，不做自动抓取。

---

## 8. 部署与配置

### 8.1 配置项（建议）

```json
{
  "port": 8848,
  "dataDir": "./data",
  "publicBaseUrl": "http://192.168.1.10:8848",
  "token": "",
  "maxBytes": 2147483648,
  "maxUploadBytes": 5242880,
  "thumbSizes": [200, 512]
}
```

- `publicBaseUrl` 为空时按请求头 `X-Forwarded-Proto`/`Host` 构造；局域网部署建议写死，避免 Android 端解析到错误地址。
- `token` 为空表示不鉴权（仅建议在可信局域网）；公网暴露必须设置。

### 8.2 与 APP 的连通性

- APP 端只需要一个 base URL（放进现有服务器列表或新增「封面服务」条目）。
- URL 必须是 http(s)，且手机能访问；车机本身**不需要**能访问它（车机拿不到 URL 的场景由位图覆盖）。

---

## 9. 安全注意

- 不接受任意路径/文件名，只接受 hash。
- 上传限大小、限类型，解码在隔离的工作线程（避免恶意图片撑爆内存）。
- 去掉 EXIF（含 GPS）、ICC 可丢弃。
- 公网部署加 token 与限流；不要暴露目录列表。
- 索引存哈希，不存原始 artist/album 明文（减少信息泄露面）。

---

## 10. 版本与兼容

- 路径带 `/api/v1`；新增字段允许，删除/改义必须 `/api/v2`。
- 客户端应忽略未知 JSON 字段。
- 服务端在 `/api/v1/health` 返回 `version`；客户端可据此显示「服务版本过低」。

---

## 11. 验收清单（服务实现出来后的联调）

1. `GET /health` 200 且 `covers`/`bytes` 合理。
2. 同一 `artist|album` 第二次 lookup 命中，`url` 不变。
3. 两台设备分别上传同一专辑的不同图：第二台收到 200 + 第一台 URL，存储只增一份。
4. `force=1` 上传后 URL 变化，旧 URL 404。
5. 上传 6 MiB 图片 → 413；上传文本 → 415。
6. 断网时 APP 播放本地歌曲不受影响；通知栏封面仍在。
7. 手机与车机连接后，媒体会话项同时含位图与 `fetchableArtUri`（用 `adb shell dumpsys media_session` 检查 extras）。
