# lain-cover-api

[![Docker Image](https://img.shields.io/badge/docker-meidlinger1024%2Flain--cover--api-blue)](https://hub.docker.com/r/meidlinger1024/lain-cover-api)
[![License](https://img.shields.io/badge/license-GPL--3.0-green)](LICENSE)

专辑封面缓存服务：客户端按「艺术家 + 专辑」查询，服务端归一化键、去重、
生成缩略图，并返回一个带内容哈希的稳定 URL。同一张封面只存一份，换图时 URL 随之改变，
缓存永远不会取到旧图。

协议与验收细则见 **[docs/lain-cover-api.md](docs/lain-cover-api.md)**。

## 功能

- 查询、上传、删除封面；首次写入生效，`force=1` 才替换。
- 服务端归一化：Unicode NFC、空白折叠、大小写折叠、去零宽字符；索引只存键哈希。
- 上传即处理：剥离 EXIF/GPS、按中心裁成正方形、生成 200/512 两档 JPEG 缩略图。
- 内容寻址存储：`/covers/<sha256>.jpg?size=200|512|original`，一年不可变缓存。
- 容量上限按最久未使用（LRU）淘汰，SQLite WAL 索引，临时文件 + 原子改名保证一致。
- 控制台：封面检索、上传与删除、容量与每日上传统计、请求日志、接口文档。
- 整页鉴权：未登录的页面由服务端直接渲染登录页，API 与页面共用一把密钥。

## 快速开始

### Docker

```sh
docker run -d --name lain-cover-api \
  -p 8848:8848 \
  -e API_KEY='换成你的密钥' \
  -v "$PWD/lain-cover-data:/app/data" \
  --restart unless-stopped \
  meidlinger1024/lain-cover-api:latest
```

镜像内已包含 `libsqlite3-0`，索引、封面与请求日志都写在 `/app/data`。

### Docker Compose

```sh
API_KEY='换成你的密钥' docker compose up -d
```

`docker-compose.yml` 挂载 `./lain-cover-data:/app/data`，容器重启后数据保留。

### 从源码运行

```sh
dart pub get
dart run bin/lain_cover_api.dart
```

## 配置

环境变量优先于 `config.conf`，配置文件优先于内置默认值。配置文件默认读取
`./config.conf`，可用 `CONFIG_FILE` 指定；示例见
[config.conf.example](config.conf.example)。

| 环境变量 | 配置项 | 默认值 | 说明 |
|---|---|---|---|
| `PORT` | `[server] port` | `8848` | 监听端口 |
| `DATA_DIR` | `[server] data_dir` | `./data` | 索引、封面与日志目录 |
| `API_KEY` | `[api] api_key` | `admin@cover` | API 与控制台共用的唯一密钥 |
| `RATE_LIMIT_PER_MINUTE` | `[api] rate_limit` | `600` | 每 IP 每分钟请求上限 |
| `LOG_RETENTION_DAYS` | `[log] retention_days` | `30` | 请求日志保留天数 |
| `MAX_BYTES` | `[storage] max_bytes` | `2147483648` | 封面库总容量（字节，默认 2 GiB） |
| `MAX_UPLOAD_BYTES` | `[storage] max_upload_bytes` | `5242880` | 单次上传上限（字节，默认 5 MiB） |
| `THUMB_SIZES` | `[storage] thumb_sizes` | `200,512` | 缩略图边长，逗号分隔，升序 |
| `BASE_URL` | `[upstream] base_url` | 空 | 写入 URL 的公开地址；空则按 `X-Forwarded-Proto`/`Host` 推导 |
| `CONFIG_FILE` | — | `./config.conf` | 配置文件路径 |

`API_KEY` 不会写入日志、页面或启动输出。默认值 `admin@cover` 仅用于本地试用，
公网部署必须替换。

## 鉴权

API 与控制台共用一把密钥。三种请求头方式任选其一：

```sh
curl -H 'X-API-Key: admin@cover' 'http://127.0.0.1:8848/api/v1/covers/lookup?artist=Daft%20Punk&album=Discovery'
curl -H 'Authorization: Bearer admin@cover' 'http://127.0.0.1:8848/api/v1/stats'
curl 'http://127.0.0.1:8848/api/v1/stats?api_key=admin@cover'
```

浏览器通过 `POST /api/auth/login` 用密钥换取签名 Cookie，之后页面与页面脚本都不再携带密钥。
Cookie 分为 12 小时的会话 Cookie 和可选的 30 天记住 Cookie；密钥轮换会让全部会话立即失效。

所有 `/api/v1/*` 与 `/api/covers`、`/api/manage/stats`、`/api/logs` 在缺失或密钥错误时返回 `403`：

```json
{
  "ok": false,
  "error": { "code": "unauthorized", "message": "missing api key" },
  "code": 403,
  "msg": "missing api key",
  "body": null
}
```

`GET /`、`/manage`、`/logs`、`/docs` 未登录时由服务端直接返回登录页；
`GET /health`、`/api/v1/health`、`/assets/*`、`/favicon.svg` 公开。

## 接口

| 方法 | 路径 | 说明 |
|---|---|---|
| GET | `/api/v1/health` | 存活与容量：`{ok, version, covers, bytes}` |
| GET | `/api/v1/covers/lookup` | 按 `artist` + `album` 查询，可选 `size=200|512|original` |
| POST | `/api/v1/covers` | 上传封面，body 为 JPEG/PNG/WebP，可选 `artist`、`album`、`force=1` |
| GET | `/covers/<hash>.jpg` | 取图，`size=200|512|original`，支持 `ETag`/`If-None-Match` |
| DELETE | `/api/v1/covers/<hash>` | 删除索引与文件 |
| GET | `/api/v1/stats` | `{ok, covers, bytes, lookup, hit, upload}` |
| GET | `/api/covers` | 控制台列表：`hash`、`artist`、`album`、`limit`、`offset` |
| GET | `/api/manage/stats` | 控制台统计：容量、命中率、14 天上传量 |
| GET | `/api/logs` | 请求日志：`limit`、`offset`、`q`、`status`、`method`、`ok`、`since` |
| POST | `/api/auth/login` | JSON `{ "key": "...", "remember": true }` |
| POST | `/api/auth/logout` | 退出，清除 Cookie |
| GET | `/api/auth/session` | 当前会话状态，有效时顺带续期 |

### 示例

```sh
# 首次上传：201
curl -X POST \
  -H 'X-API-Key: admin@cover' \
  -H 'Content-Type: image/jpeg' \
  --data-binary @cover.jpg \
  'http://127.0.0.1:8848/api/v1/covers?artist=Daft%20Punk&album=Discovery'

# 再传同一键、不同图：200 + 第一次的 hash
# 强制替换：POST '...&force=1'，新 URL 生效，旧 URL 立即 404

curl -H 'X-API-Key: admin@cover' \
  'http://127.0.0.1:8848/api/v1/covers/lookup?artist=Daft%20Punk&album=Discovery&size=512'
```

错误码：`invalid_key` 400、`invalid_size` 400、`too_large` 413、`invalid_image` 415、
`decode_failed` 422、`not_found` 404、`unauthorized` 403、`rate_limited` 429（带 `Retry-After`）、
`internal` 500。

## 存储与限制

- 归一化后的键串为 `"<artist>|<album>"`，服务端只存 `sha256(键串)`；两者都为空返回 400。
- 文件位于 `DATA_DIR/covers/<hash 前两位>/<hash>.jpg`、`<hash>_200.jpg`、`<hash>_512.jpg`
  与 `<hash>_orig.<ext>`；先写临时文件再改名，启动时丢弃指向缺失文件的行。
- 单次上传默认 5 MiB；整个封面库默认 2 GiB，超出按 `used_at` 最久未用淘汰。
- JPEG 原图重编码为 JPEG，PNG/WebP 原图存为 PNG；EXIF/GPS/ICC 不保留。
- 拒绝目录浏览和任意路径，图片只能按 64 位小写哈希访问。

## 控制台

| 页面 | 内容 |
|---|---|
| `/` | 按哈希、艺术家、专辑检索；封面网格、分辨率、体积、使用次数、复制地址 |
| `/manage` | 上传（进度、替换选项）、删除（二次确认）、容量/命中率/每日上传统计 |
| `/logs` | 请求日志：按路径、IP、状态、方法、时间筛选 |
| `/docs` | 接口速查、错误码与限制 |

统计只来自 SQLite 中的真实计数，不做估算。

## 构建与发布

镜像只包含编译好的二进制，编译在 CI 的对应架构 runner 上完成：

```sh
dart pub get
dart compile exe bin/lain_cover_api.dart -o build/lain_cover_api-amd64
docker build --platform linux/amd64 -t lain-cover-api .
```

推送 `v1.0.0` 标签后，[docker-publish.yml](.github/workflows/docker-publish.yml) 会构建
`linux/amd64` 与 `linux/arm64` 的同一镜像，标签为 `1.0.0` 与 `latest`。

## 测试

```sh
dart analyze --fatal-infos
dart test
```

测试覆盖鉴权矩阵、登录页鉴权、上传→查询→取图→删除全链路、大小/类型限制、
键归一化与哈希、日志查询与密钥脱敏，全部使用临时目录，不依赖网络。
