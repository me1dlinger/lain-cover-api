# lain-cover-api 接口文档

以「艺术家 + 专辑」为键保存专辑封面，生成缩略图，并返回带内容哈希的稳定 URL。

- 服务端默认端口 `8387`，下文以 `http://localhost:8387` 为例。
- 控制台页面 `/`、`/manage`、`/logs`、`/docs` 由服务端校验登录 Cookie；未登录时直接返回登录页。
- `/health` 与 `/covers/*` 公开，其余 `/api/*` 需要 API 密钥。

---

## 目录

1. [通用约定](#1-通用约定)
2. [鉴权](#2-鉴权)
3. [键归一化](#3-键归一化)
4. [接口清单](#4-接口清单)
5. [GET /api/v1/health — 运行状态](#5-get-apiv1health--运行状态)
6. [GET /api/v1/covers/lookup — 查找封面](#6-get-apiv1coverslookup--查找封面)
7. [POST /api/v1/covers — 上传封面](#7-post-apiv1covers--上传封面)
8. [GET /covers/&lt;hash&gt; — 读取图片](#8-get-covershash--读取图片)
9. [DELETE /api/v1/covers/&lt;hash&gt; — 删除封面](#9-delete-apiv1covershash--删除封面)
10. [GET /api/v1/stats — 累计统计](#10-get-apiv1stats--累计统计)
11. [控制台接口](#11-控制台接口)
12. [错误码](#12-错误码)
13. [客户端接入要点](#13-客户端接入要点)

---

## 1. 通用约定

### 响应信封

`/api/v1/*` 的成功响应是 `{ "ok": true, ... }` 平铺对象，例如：

```json
{ "ok": true, "hit": true, "hash": "0f1e2d…", "url": "http://localhost:8387/covers/0f1e2d….jpg?size=512" }
```

失败响应同时携带 `error` 对象与兼容字段：

```json
{
  "ok": false,
  "error": { "code": "not_found", "message": "cover not found" },
  "code": 404,
  "msg": "cover not found",
  "body": null
}
```

`/api/covers`、`/api/manage/stats`、`/api/logs`、`/api/auth/*` 使用另一种信封：

```json
{ "code": 200, "msg": "ok", "body": { } }
```

### 时间与哈希

- 时间戳是 UTC 的 ISO 8601 字符串，例如 `2026-01-01T00:00:00.000Z`。
- `hash` 是小写 64 位十六进制 SHA-256，指向不可变内容；同一份图片始终得到同一个 `hash`。

---

## 2. 鉴权

`/api/v1/*` 与控制台接口接受以下任一凭据：

| 方式 | 示例 |
| --- | --- |
| 请求头 | `X-API-Key: admin@cover` |
| Bearer | `Authorization: Bearer admin@cover` |
| 查询参数 | `?api_key=admin@cover` |
| 登录 Cookie | 先调用 `/api/auth/login`，由浏览器自动携带 |

密钥来自 `API_KEY` 环境变量，其次 `config.conf` 的 `[api] api_key`，默认 `admin@cover`。缺失或错误返回 403 `unauthorized`。

查询参数方式会把密钥写进 URL，只建议在无法设置请求头的场景使用；服务端日志会剥掉 `api_key`、`apikey`、`token`、`key`。

---

## 3. 键归一化

查找与上传都基于归一化后的 `artist|album`。客户端若要在本地缓存键，需要复现同样的规则：

1. Unicode NFC 归一化；
2. 删除零宽字符（U+200B、U+200C、U+200D、U+FEFF）；
3. 连续空白压成一个空格并去掉首尾空白；
4. 转小写（不做 locale 特殊处理）。

`artist` 与 `album` 都为空的请求返回 400 `invalid_key`；任一非空即可。

---

## 4. 接口清单

| 方法 | 路径 | 鉴权 | 说明 |
| --- | --- | --- | --- |
| GET | `/api/v1/health` | 公开 | 运行状态与库存统计 |
| GET | `/api/v1/covers/lookup` | 需要 | 按 `artist`、`album` 查找封面 |
| POST | `/api/v1/covers` | 需要 | 上传封面 |
| GET | `/covers/<hash>.jpg` | 公开 | 读取缩略图 |
| GET | `/covers/<hash>.<ext>` | 公开 | 读取原图 |
| DELETE | `/api/v1/covers/<hash>` | 需要 | 删除封面 |
| GET | `/api/v1/stats` | 需要 | 累计统计 |
| GET | `/api/covers` | 需要 | 控制台封面列表 |
| GET | `/api/manage/stats` | 需要 | 控制台统计 |
| GET | `/api/logs` | 需要 | 请求日志 |
| POST | `/api/auth/login` | 公开 | 换取登录 Cookie |
| POST | `/api/auth/logout` | 公开 | 清除登录 Cookie |
| GET | `/api/auth/session` | 公开 | 当前会话状态 |

---

## 5. GET /api/v1/health — 运行状态

无需鉴权。

```json
GET /api/v1/health

{
  "ok": true,
  "version": "1.0.4",
  "covers": 128,
  "bytes": 48123456
}
```

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| `version` | string | 当前版本号 |
| `covers` | int | 已存图片数 |
| `bytes` | int | 原图与缩略图合计占用 |

---

## 6. GET /api/v1/covers/lookup — 查找封面

| 参数 | 必填 | 说明 |
| --- | --- | --- |
| `artist` | 二选一 | 艺术家，按第 3 节归一化 |
| `album` | 二选一 | 专辑，按第 3 节归一化 |
| `size` | 否 | `200`、`512` 或 `original`，默认 `512` |

```sh
curl -H "X-API-Key: admin@cover" \
  "http://localhost:8387/api/v1/covers/lookup?artist=坂本龍一&album=async&size=512"
```

命中返回 200：

```json
{
  "ok": true,
  "hit": true,
  "hash": "0f1e2d…",
  "url": "http://localhost:8387/covers/0f1e2d….jpg?size=512",
  "size": 512,
  "width": 1200,
  "height": 800,
  "updatedAt": "2026-01-01T00:00:00.000Z"
}
```

未命中返回 404：

```json
{ "ok": true, "hit": false }
```

`url` 直接指向对应版本：`size=200|512` 给缩略图，`size=original` 给原图（扩展名为原图格式）。`width`、`height` 是原图像素尺寸。

---

## 7. POST /api/v1/covers — 上传封面

| 参数 | 必填 | 说明 |
| --- | --- | --- |
| `artist` | 二选一 | 艺术家 |
| `album` | 二选一 | 专辑 |
| `force` | 否 | `1` 或 `true` 时替换该键已有的封面 |
| `size` | 否 | 响应里 `url` 指向的版本：`200`、`512` 或 `original`，默认 `512` |

请求体是原始图片字节（不是 multipart），`Content-Type` 必须是 `image/jpeg`、`image/png` 或 `image/webp`。

```sh
curl -X POST "http://localhost:8387/api/v1/covers?artist=坂本龍一&album=async" \
  -H "X-API-Key: admin@cover" \
  -H "Content-Type: image/jpeg" \
  --data-binary @cover.jpg
```

首次写入返回 201：

```json
{
  "ok": true,
  "hit": false,
  "hash": "0f1e2d…",
  "url": "http://localhost:8387/covers/0f1e2d….jpg?size=512",
  "width": 1200,
  "height": 800
}
```

该键已有封面且未带 `force` 时返回 200，`hit` 为 `true`，响应体只含 `hash` 与 `url`，已有的封面不被覆盖。

存储规则：

- 原图按上传尺寸保存，不裁剪、不重新编码，只移除元数据段（JPEG 的 EXIF/XMP/ICC/IPTC/注释，PNG 的文本/时间/EXIF/ICC 块，WebP 的 EXIF/XMP/ICC 块）；非默认方向的 EXIF Orientation 会单独保留，避免原图方向丢失。
- 另生成 200 与 512 两档等比 JPEG 缩略图：按最长边缩放，不裁剪、不放大。
- 单次上传上限由 `MAX_UPLOAD_BYTES` 控制，默认 5 MiB。

---

## 8. GET /covers/&lt;hash&gt; — 读取图片

| 路径 | 返回 |
| --- | --- |
| `/covers/<hash>.jpg` | 默认缩略图（512 档），`image/jpeg` |
| `/covers/<hash>.jpg?size=200` | 200 档缩略图 |
| `/covers/<hash>.jpg?size=512` | 512 档缩略图 |
| `/covers/<hash>.<原图扩展名>` | 原图，推荐用法 |
| `/covers/<hash>.jpg?size=original` | 原图，扩展名与格式不符时客户端容易误判，仅作兼容 |

原图本身的格式决定 `Content-Type`：`image/jpeg`、`image/png` 或 `image/webp`。

响应头：

```text
ETag: "<hash>-512"
Cache-Control: public, max-age=31536000, immutable
Access-Control-Allow-Origin: *
```

`If-None-Match` 与 `ETag` 一致时返回 304，可用于移动端与 CDN 缓存校验。路径只接受小写 64 位十六进制哈希，其他值一律 404。

---

## 9. DELETE /api/v1/covers/&lt;hash&gt; — 删除封面

删除该图片及所有引用它的键。

```json
{ "ok": true }
```

不存在的哈希返回 404 `not_found`。

---

## 10. GET /api/v1/stats — 累计统计

```json
{
  "ok": true,
  "covers": 128,
  "bytes": 48123456,
  "lookup": 920,
  "hit": 812,
  "upload": 133
}
```

| 字段 | 说明 |
| --- | --- |
| `lookup` | 查找次数 |
| `hit` | 命中的查找次数 |
| `upload` | 写入次数（含被拒绝的重复上传） |

---

## 11. 控制台接口

这三个接口服务于内置控制台，返回 `{ code, msg, body }` 信封，同样使用第 2 节的凭据。

### GET /api/covers

按图片（内容哈希）分页返回，一张图片只出现一次，即使它被多个「艺术家 + 专辑」键引用。

| 参数 | 说明 |
| --- | --- |
| `hash` | 哈希前缀 |
| `artist` | 艺术家原文，服务端归一化后精确匹配 |
| `album` | 专辑原文，服务端归一化后精确匹配 |
| `artistTag` | 艺术家标签（64 位十六进制），用于页面上的标签筛选 |
| `albumTag` | 专辑标签（64 位十六进制） |
| `limit` | 每页条数，1–200，默认 60 |
| `offset` | 偏移量，默认 0 |

`artist`/`album` 命中任意一个键时，整张图片连同它的其它标签一起返回；`total` 是去重后的图片数。

```json
{
  "code": 200,
  "msg": "ok",
  "body": {
    "items": [
      {
        "hash": "0f1e2d…",
        "width": 1200,
        "height": 800,
        "bytes": 402113,
        "hits": 12,
        "keys": 2,
        "artists": [
          { "name": "Ayato", "tag": "9c1f…" },
          { "name": "Ayato feat. Miku", "tag": "2fe4…" }
        ],
        "albums": [{ "name": "Lullaby", "tag": "51ab…" }],
        "createdAt": "2026-01-01T00:00:00.000Z",
        "updatedAt": "2026-01-02T00:00:00.000Z",
        "usedAt": "2026-01-03T00:00:00.000Z",
        "urls": {
          "original": "http://localhost:8387/covers/0f1e2d….jpg",
          "200": "http://localhost:8387/covers/0f1e2d….jpg?size=200",
          "512": "http://localhost:8387/covers/0f1e2d….jpg?size=512"
        }
      }
    ],
    "total": 128,
    "limit": 60,
    "offset": 0
  }
}
```

`keys` 是引用这张图片的键数，`artists`/`albums` 是该图片上的全部标签：`name` 为上传时填写的原文，`tag` 为归一化后的 SHA-256。上传时不带原文的历史记录，`name` 为空，控制台显示标签前缀；服务启动时会尝试用请求日志里保留的上传请求把名字补回来。索引因此保存了艺术家与专辑的显示名（公开接口仍然只用哈希）。

### GET /api/manage/stats
### GET /api/manage/stats

返回控制台统计：`covers`、`keys`、`bytes`、`lookup`、`hit`、`upload`、`hitRate`、`daily`（近 14 天每日上传数）、`maxBytes`、`maxUploadBytes`、`thumbSizes`。

### GET /api/logs

| 参数 | 说明 |
| --- | --- |
| `q` | 路径、IP、UA 模糊匹配 |
| `status` | `2xx`、`3xx`、`4xx`、`5xx` |
| `method` | `GET`、`POST` 等 |
| `ok` | `true` / `false` |
| `since` | ISO 8601 时间下界 |
| `limit` / `offset` | 分页，默认 50 条 |

`body.items[]` 每项含 `createdAt`、`method`、`path`、`status`、`ok`、`durationMs`、`ip`、`userAgent`；`body.summary` 含 `total`、`success`、`failed`、`successRate`、`avgDurationMs`、`maxDurationMs`。

### POST /api/auth/login、POST /api/auth/logout、GET /api/auth/session

```json
POST /api/auth/login
{ "key": "admin@cover", "remember": true }
```

成功返回 200 并下发 `lain_cover_session`（12 小时）与可选的 `lain_cover_remember`（30 天）Cookie；密钥错误返回 401。`/api/auth/session` 在未登录时返回 401，可用于前端判断登录状态。

---

## 12. 错误码

| HTTP | `error.code` | 触发条件 |
| --- | --- | --- |
| 400 | `invalid_key` | `artist` 与 `album` 同时为空 |
| 400 | `invalid_size` | `size` 不是 `200`、`512` 或 `original` |
| 403 | `unauthorized` | 缺少或错误的 API 密钥 |
| 404 | `not_found` | 键未命中、哈希不存在、路径不合法 |
| 413 | `too_large` | 请求体超过 `MAX_UPLOAD_BYTES` |
| 415 | `invalid_image` | `Content-Type` 不受支持 |
| 422 | `decode_failed` | 图片无法解码，或与声明的类型不符 |
| 429 | `rate_limited` | 请求过密，响应带 `Retry-After` |

---

## 13. 客户端接入要点

- 写入后把响应里的 `url` 存下来即可，URL 内容寻址且一年不可变；换封面只会产生新 `hash`，旧 URL 不会被复用。
- 缩略图按最长边缩放，客户端布局应按返回的 `width`/`height` 比例预留空间，不要假定正方形。
- 移动端优先取 `size=200`，列表页 512，详情页原图。
- 跨域场景下 `/covers/*` 已带 `Access-Control-Allow-Origin: *`；`/api/*` 的预检请求返回 `Access-Control-Allow-Headers: *`。
