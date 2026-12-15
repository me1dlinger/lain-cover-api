import 'dart:async';
import 'dart:io';

import 'package:lain_cover_api/app.dart';
import 'package:lain_cover_api/app_config.dart';

Future<void> main(List<String> arguments) async {
  final config = await AppConfig.load();
  final api = await startCoverApi(config: config);
  stdout.writeln(
    '[lain-cover-api] listening on http://0.0.0.0:${config.port}',
  );
  stdout.writeln('[lain-cover-api] data dir: ${config.dataDir}');
  stdout.writeln(
    '[lain-cover-api] api key: ${config.usingDefaultKey ? 'default (change API_KEY)' : 'configured'}',
  );

  var closing = false;
  Future<void> shutdown(ProcessSignal signal) async {
    if (closing) {
      return;
    }
    closing = true;
    stdout.writeln('[lain-cover-api] ${signal.name}: shutting down');
    await api.dispose();
    exit(0);
  }

  ProcessSignal.sigint.watch().listen(shutdown);
  if (!Platform.isWindows) {
    ProcessSignal.sigterm.watch().listen(shutdown);
  }
  await Completer<void>().future;
}
