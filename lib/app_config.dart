import 'dart:io';

import 'shared/service_info.dart';

/// Runtime configuration for the cover service.
///
/// Precedence, highest first: environment variable, `config.conf` entry,
/// built-in default. The config file is read from `CONFIG_FILE` when set and
/// from `./config.conf` otherwise; a missing file is not an error.
class AppConfig {
  const AppConfig({
    this.port = defaultPort,
    this.dataDir = './data',
    this.apiKey = defaultApiKey,
    this.publicBaseUrl = '',
    this.rateLimit = 600,
    this.logRetentionDays = 30,
    this.maxBytes = 2 * 1024 * 1024 * 1024,
    this.maxUploadBytes = 5 * 1024 * 1024,
    this.thumbSizes = const [200, 512],
    this.configPath,
  });

  final int port;
  final String dataDir;

  /// Shared secret used by the API and the console. Empty disables auth.
  final String apiKey;

  /// Absolute base URL written into cover URLs. Empty means "derive it from
  /// `X-Forwarded-Proto` / `Host` on every request".
  final String publicBaseUrl;

  final int rateLimit;
  final int logRetentionDays;
  final int maxBytes;
  final int maxUploadBytes;

  /// Thumbnail edge lengths generated at ingest, in ascending order.
  final List<int> thumbSizes;

  /// Config file that was read, if any. For the startup banner.
  final String? configPath;

  bool get authEnabled => apiKey.isNotEmpty;
  bool get usingDefaultKey => apiKey == defaultApiKey;

  /// Default rendered size, delegated to the largest generated thumbnail.
  int get defaultThumbSize => thumbSizes.isEmpty ? 512 : thumbSizes.last;

  static Future<AppConfig> load({
    Map<String, String>? environment,
    String? configPath,
  }) async {
    final env = environment ?? Platform.environment;
    final explicitPath = configPath ?? _env(env, 'CONFIG_FILE');
    final file = File(
      explicitPath == null || explicitPath.isEmpty ? 'config.conf' : explicitPath,
    );
    final sections = <String, Map<String, String>>{};
    if (await file.exists()) {
      sections.addAll(_readIni(await file.readAsString()));
    } else if (explicitPath != null && explicitPath.isNotEmpty) {
      stderr.writeln('[lain-cover-api] config file not found: $explicitPath');
    }

    String stringValue(
      String envKey,
      String section,
      String iniKey,
      String fallback,
    ) {
      final fromEnv = _env(env, envKey);
      if (fromEnv != null) {
        return fromEnv;
      }
      final fromFile = _ini(sections, section, iniKey);
      return fromFile ?? fallback;
    }

    int intValue(
      String envKey,
      String section,
      String iniKey,
      int fallback, {
      required int min,
      required int max,
    }) {
      final raw = stringValue(envKey, section, iniKey, '');
      final parsed = int.tryParse(raw);
      if (parsed == null) {
        return fallback;
      }
      return parsed < min ? min : (parsed > max ? max : parsed);
    }

    final thumbRaw = stringValue(
      'THUMB_SIZES',
      'storage',
      'thumb_sizes',
      '200,512',
    );
    final thumbSizes = thumbRaw
        .split(RegExp(r'[,\s]+'))
        .map(int.tryParse)
        .whereType<int>()
        .where((size) => size >= 32 && size <= 2048)
        .toSet()
        .toList()
      ..sort();

    return AppConfig(
      port: intValue('PORT', 'server', 'port', defaultPort, min: 1, max: 65535),
      dataDir: stringValue('DATA_DIR', 'server', 'data_dir', './data'),
      apiKey: stringValue('API_KEY', 'api', 'api_key', defaultApiKey),
      publicBaseUrl: stringValue(
        'BASE_URL',
        'upstream',
        'base_url',
        '',
      ).replaceAll(RegExp(r'/+$'), ''),
      rateLimit: intValue(
        'RATE_LIMIT_PER_MINUTE',
        'api',
        'rate_limit',
        600,
        min: 1,
        max: 1000000,
      ),
      logRetentionDays: intValue(
        'LOG_RETENTION_DAYS',
        'log',
        'retention_days',
        30,
        min: 1,
        max: 3650,
      ),
      maxBytes: intValue(
        'MAX_BYTES',
        'storage',
        'max_bytes',
        2 * 1024 * 1024 * 1024,
        min: 1024 * 1024,
        max: 1 << 50,
      ),
      maxUploadBytes: intValue(
        'MAX_UPLOAD_BYTES',
        'storage',
        'max_upload_bytes',
        5 * 1024 * 1024,
        min: 1024,
        max: 1 << 30,
      ),
      thumbSizes: thumbSizes.isEmpty ? const [200, 512] : thumbSizes,
      configPath: sections.isEmpty ? null : file.path,
    );
  }

  static String? _env(Map<String, String> environment, String key) {
    final value = environment[key]?.trim();
    return value == null || value.isEmpty ? null : value;
  }

  static String? _ini(
    Map<String, Map<String, String>> sections,
    String section,
    String key,
  ) {
    final value = sections[section]?[key]?.trim();
    return value == null || value.isEmpty ? null : value;
  }

  /// Minimal INI reader: `[section]`, `key = value`, `;`/`#` comments. Unknown
  /// sections are kept but never read; nothing here executes or expands.
  static Map<String, Map<String, String>> _readIni(String source) {
    final result = <String, Map<String, String>>{};
    var section = '';
    for (final rawLine in source.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith(';') || line.startsWith('#')) {
        continue;
      }
      if (line.startsWith('[') && line.endsWith(']')) {
        section = line.substring(1, line.length - 1).trim().toLowerCase();
        result.putIfAbsent(section, () => <String, String>{});
        continue;
      }
      final equals = line.indexOf('=');
      if (equals <= 0) {
        continue;
      }
      final key = line.substring(0, equals).trim().toLowerCase();
      var value = line.substring(equals + 1).trim();
      if (value.length >= 2 &&
          ((value.startsWith('"') && value.endsWith('"')) ||
              (value.startsWith("'") && value.endsWith("'")))) {
        value = value.substring(1, value.length - 1);
      }
      result.putIfAbsent(section, () => <String, String>{})[key] = value;
    }
    return result;
  }
}
