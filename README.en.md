# lain-cover-api

[![Docker Hub](https://img.shields.io/docker/v/meidlinger1024/lain-cover-api?logo=docker&label=docker%20hub&color=2496ED)](https://hub.docker.com/repository/docker/meidlinger1024/lain-cover-api/general)
[![License](https://img.shields.io/badge/license-GPL--3.0-green)](LICENSE)

[中文](README.md)

A cover cache service that stores album art keyed by artist and album, generates thumbnails, and returns a stable content-hashed URL.

## Features

- Look up covers by artist and album, and upload one when a lookup misses.
- The first write wins; `force=1` replaces it. One cover per key.
- Stores the pixel-identical original at its upload size (only EXIF/GPS/ICC metadata is removed) and generates aspect-preserving 200 and 512 pixel JPEG thumbnails.
- Content addressing: `/covers/<sha256>.jpg?size=200|512|original`, cached as immutable for one year.
- Evicts the least recently used covers when the library reaches its size limit.
- Console: a list deduplicated by hash that shows the album name and clickable artist tags, plus upload, delete, size and daily upload statistics, the request log and the API manual.
- Every page is checked on the server against the login cookie and returns the login page otherwise.

## Quick start

### Docker

```sh
docker run -d --name lain-cover-api \
  -p 8387:8387 \
  -e API_KEY=change-me \
  -v "$PWD/lain-cover-data:/app/data" \
  --restart unless-stopped \
  meidlinger1024/lain-cover-api:latest
```

Open <http://localhost:8387> and log in with `API_KEY`.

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

### From source

```sh
dart pub get
dart run bin/lain_cover_api.dart
```

## Pages

| Path | Contents |
| --- | --- |
| `/` | Cover search and URL copy |
| `/manage` | Upload, delete, size and daily upload statistics |
| `/logs` | Request log |
| `/docs` | API documentation |
| `/health` | Service status |

Every page except `/health` and static assets checks the login cookie and returns the login page otherwise.

## API

The full reference lives in [docs/API.md](docs/API.md).

| Method | Path | Description |
| --- | --- | --- |
| GET | `/api/v1/health` | Service status and library counters |
| GET | `/api/v1/covers/lookup` | Look up by `artist` and `album`, optional `size=200|512|original` |
| POST | `/api/v1/covers` | Upload a cover, optional `artist`, `album`, `force=1`, `size` |
| GET | `/covers/<hash>.jpg` | Read a thumbnail, public |
| GET | `/covers/<hash>.<ext>` | Read the original, public |
| DELETE | `/api/v1/covers/<hash>` | Delete a cover |
| GET | `/api/v1/stats` | Cumulative statistics |
| GET | `/api/covers` | Console cover list |
| GET | `/api/manage/stats` | Console statistics |
| GET | `/api/logs` | Request log |
| POST | `/api/auth/login` | Sign in |
| POST | `/api/auth/logout` | Sign out |
| GET | `/api/auth/session` | Session status |

The upload endpoint expects the raw image bytes as the request body. `Content-Type` must be `image/jpeg`, `image/png`, or `image/webp`. The per-upload limit is set by `MAX_UPLOAD_BYTES` and defaults to 5 MiB.

Successful `/api/v1/*` responses use `{ "ok": true, ... }`. Errors carry both an `error` object and the compatibility fields:

```json
{
  "ok": false,
  "error": { "code": "unauthorized", "message": "missing api key" },
  "code": 403,
  "msg": "missing api key",
  "body": null
}
```

The console endpoints `/api/covers`, `/api/manage/stats`, and `/api/logs` use the `{ "code": 200, "msg": "ok", "body": { ... } }` envelope.

## Authentication

Key precedence: environment variable `API_KEY` > `[api] api_key` in `config.conf` > the default `admin@cover`.

- API requests: `X-API-Key`, `Authorization: Bearer`, or the `?api_key=` query parameter.
- Browser login: `POST /api/auth/login` with JSON `{"key":"...","remember":true}`, which sets `lain_cover_session` for 12 hours.
- With remember enabled it also sets `lain_cover_remember` for 30 days and renews the session after it expires.
- Sign out: `POST /api/auth/logout`, which clears both cookies.
- Session status: `GET /api/auth/session`.

After sign-in, page scripts rely on the session cookie only and never send the API key.

## Configuration

Environment variables override `config.conf`, which overrides the built-in defaults. The config file is read from `./config.conf` by default and can be changed with `CONFIG_FILE`; see [config.conf.example](config.conf.example).

| Environment variable | Default | Description |
| --- | --- | --- |
| `PORT` | `8387` | Listen port |
| `DATA_DIR` | `./data` | Index, cover, and request log directory |
| `API_KEY` | `admin@cover` | Key shared by the API and the pages |
| `BASE_URL` | empty | Public base URL written into cover URLs; derived from request headers when empty |
| `RATE_LIMIT_PER_MINUTE` | `600` | Requests per IP per minute |
| `LOG_RETENTION_DAYS` | `30` | Request log retention in days |
| `MAX_BYTES` | `2147483648` | Cover library capacity in bytes |
| `MAX_UPLOAD_BYTES` | `5242880` | Per-upload limit in bytes |
| `THUMB_SIZES` | `200,512` | Thumbnail edge lengths, comma-separated |
| `CONFIG_FILE` | `./config.conf` | INI config file path |

## Build and release

```sh
dart pub get
dart compile exe bin/lain_cover_api.dart -o build/lain_cover_api-amd64
docker build --platform linux/amd64 -t lain-cover-api .
```

Pushing a `v*` tag builds and pushes `linux/amd64` and `linux/arm64` images of `meidlinger1024/lain-cover-api`, tagged with the version and `latest`.

## Development

```sh
dart pub get
dart analyze --fatal-infos
dart test
```

## License

This project is licensed under GPL-3.0; see [LICENSE](LICENSE).
