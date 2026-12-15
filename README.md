# lain-cover-api

[![Docker Hub](https://img.shields.io/docker/v/meidlinger1024/lain-cover-api?logo=docker&label=docker%20hub&color=2496ED)](https://hub.docker.com/repository/docker/meidlinger1024/lain-cover-api/general)
[![License](https://img.shields.io/badge/license-GPL--3.0-green)](LICENSE)

[English](README.en.md)

以「艺术家 + 专辑」为键保存专辑封面，生成缩略图，并返回带内容哈希的稳定 URL。

## 功能

- 按艺术家与专辑查询封面；未命中时可直接上传。
- 首次写入生效，`force=1` 替换；同一键只保留一份。
- 原图按上传尺寸保存，只剥离 EXIF/GPS/ICC 等元数据；另生成 200 与 512 两档等比 JPEG 缩略图。
- 内容寻址：缩略图走 `/covers/<sha256>.jpg?size=200|512`，原图走 `/covers/<sha256>.<ext>`，一年不可变缓存。
- 封面库达到容量上限后按最久未使用淘汰。
- 控制台：按哈希去重的封面列表，显示专辑名与可点击的艺术家标签，支持上传与删除、容量与每日上传统计、请求日志、接口文档。
- 页面由服务端校验登录 Cookie，未登录时直接返回登录页。

## 快速开始

### Docker

```sh
docker run -d --name lain-cover-api \
  -p 8387:8387 \
  -e API_KEY=change-me \
  -v "$PWD/lain-cover-data:/app/data" \
  --restart unless-stopped \
  meidlinger1024/lain-cover-api:latest
```

打开 <http://localhost:8387>，用 `API_KEY` 登录。

### Docker Compose

```yaml
services:
  lain-cover-api:
    image: meidlinger1024/lain-cover-api:latest
    container_name: lain-cover-api
    ports:
      - "8387:8387"
    environment:
      PORT: 8387
      API_KEY: change-me
      DATA_DIR: /app/data
      RATE_LIMIT_PER_MINUTE: 600
    volumes:
      - ./lain-cover-data:/app/data
    restart: unless-stopped
```

```sh
docker compose up -d
```

### 源码

```sh
dart pub get
dart run bin/lain_cover_api.dart
```

## 页面

| 路径 | 内容 |
| --- | --- |
| `/` | 封面检索与地址复制 |
| `/manage` | 上传、删除、容量与每日上传统计 |
| `/logs` | 请求日志 |
| `/docs` | 接口文档 |
| `/health` | 运行状态 |

除 `/health` 与静态资源外，所有页面都校验登录 Cookie，未登录时返回登录页。

## API

完整字段与示例见 [docs/API.md](docs/API.md)。

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| GET | `/api/v1/health` | 运行状态与库存统计 |
| GET | `/api/v1/covers/lookup` | 按 `artist`、`album` 查询，可选 `size=200|512|original` |
| POST | `/api/v1/covers` | 上传封面，可选 `artist`、`album`、`force=1`、`size` |
| GET | `/covers/<hash>.jpg` | 读取缩略图，公开 |
| GET | `/covers/<hash>.<ext>` | 读取原图，公开 |
| DELETE | `/api/v1/covers/<hash>` | 删除封面 |
| GET | `/api/v1/stats` | 累计统计 |
| GET | `/api/covers` | 控制台封面列表 |
| GET | `/api/manage/stats` | 控制台统计 |
| GET | `/api/logs` | 请求日志 |
| POST | `/api/auth/login` | 登录 |
| POST | `/api/auth/logout` | 退出 |
| GET | `/api/auth/session` | 会话状态 |

上传接口的请求体是原始图片字节，`Content-Type` 必须是 `image/jpeg`、`image/png` 或 `image/webp`，单次上限由 `MAX_UPLOAD_BYTES` 控制，默认 5 MiB。

`/api/v1/*` 成功响应为 `{ "ok": true, ... }`。错误同时带 `error` 对象与兼容字段：

```json
{
  "ok": false,
  "error": { "code": "unauthorized", "message": "missing api key" },
  "code": 403,
  "msg": "missing api key",
  "body": null
}
```

控制台接口 `/api/covers`、`/api/manage/stats`、`/api/logs` 使用 `{ "code": 200, "msg": "ok", "body": { ... } }` 信封。

## 鉴权

密钥读取顺序：环境变量 `API_KEY` > `config.conf` 的 `[api] api_key` > 默认值 `admin@cover`。

- API 调用：`X-API-Key`、`Authorization: Bearer` 或查询参数 `?api_key=`。
- 页面登录：`POST /api/auth/login`，JSON 为 `{"key":"...","remember":true}`，成功后写入 `lain_cover_session`，有效期 12 小时。
- 勾选保持登录时另写 `lain_cover_remember`，有效期 30 天；会话过期后由该 Cookie 自动续期。
- 退出登录：`POST /api/auth/logout`，清除两个 Cookie。
- 会话状态：`GET /api/auth/session`。

登录后页面脚本只依赖会话 Cookie，不再携带 API 密钥。

## 配置

环境变量优先于 `config.conf`，配置文件优先于内置默认值。配置文件默认读取 `./config.conf`，可用 `CONFIG_FILE` 指定，示例见 [config.conf.example](config.conf.example)。

| 环境变量 | 默认值 | 说明 |
| --- | --- | --- |
| `PORT` | `8387` | 监听端口 |
| `DATA_DIR` | `./data` | 索引、封面与请求日志目录 |
| `API_KEY` | `admin@cover` | 接口与页面共用的密钥 |
| `BASE_URL` | 空 | 写入封面 URL 的公开地址，空时按请求头推导 |
| `RATE_LIMIT_PER_MINUTE` | `600` | 每 IP 每分钟请求上限 |
| `LOG_RETENTION_DAYS` | `30` | 请求日志保留天数 |
| `MAX_BYTES` | `2147483648` | 封面库总容量，单位字节 |
| `MAX_UPLOAD_BYTES` | `5242880` | 单次上传上限，单位字节 |
| `THUMB_SIZES` | `200,512` | 缩略图边长，逗号分隔 |
| `CONFIG_FILE` | `./config.conf` | INI 配置文件路径 |

## 构建与发布

```sh
dart pub get
dart compile exe bin/lain_cover_api.dart -o build/lain_cover_api-amd64
docker build --platform linux/amd64 -t lain-cover-api .
```

推送 `v*` 标签后，工作流构建并推送 `meidlinger1024/lain-cover-api` 的 `linux/amd64` 与 `linux/arm64` 镜像，标签为版本号与 `latest`。

## 开发

```sh
dart pub get
dart analyze --fatal-infos
dart test
```

## 许可

本项目使用 GPL-3.0，见 [LICENSE](LICENSE)。
