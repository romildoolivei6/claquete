import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'ai/downloader.dart';
import 'ai/models.dart';
import 'app.dart';
import 'data/database.dart';
import 'data/state.dart';
import 'services/log.dart';
import 'services/native.dart';
import 'ui/start.dart';

Future<Boot> boot() async {
  MediaKit.ensureInitialized();
  // CLAQUETE_DADOS permite guardar tudo em outra pasta, como em um disco externo.
  final root = Platform.environment['CLAQUETE_DADOS'] ?? '${Platform.environment['LOCALAPPDATA']}\\Claquete', paths = Paths('$root\\dados', '$root\\temp');
  sqfliteFfiInit();
  Log.open(paths.docs);
  AppDatabase.backUp('${paths.docs}\\claquete.db');
  final db = await AppDatabase.open('${paths.docs}\\claquete.db', factory: databaseFactoryFfi);
  await db.cleanUp();
  paths.sweep(await db.folders());
  final settings = await db.settings();
  var models = Directory(settings['models_dir'] ?? '$root\\modelos'), away = '';
  try {
    models.createSync(recursive: true);
  } on FileSystemException {
    // Disco externo desligado: o aplicativo abre do mesmo jeito, e os vídeos continuam lá.
    away = models.path;
    models = Directory('$root\\modelos')..createSync(recursive: true);
  }
  return Boot(db: db, paths: paths, settings: settings, modelsAway: away, downloader: Downloader(models), version: (await PackageInfo.fromPlatform()).version, device: Device.fromWindows(await Native.device(path: models.path), '${File(Platform.resolvedExecutable).parent.path}\\motores'));
}

Widget claquete(Boot b) => ProviderScope(retry: (_, _) => null, overrides: [bootProvider.overrideWithValue(b)], child: const ClaqueteApp());

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final show = FlutterError.onError;
  FlutterError.onError = (d) {
    Log.error('Tela', d.exceptionAsString(), d.stack);
    show?.call(d);
  };
  PlatformDispatcher.instance.onError = (e, s) {
    Log.error('Geral', e, s);
    return true;
  };
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(['Fontes Barlow e Barlow Condensed'], await rootBundle.loadString('assets/fonts/OFL-Barlow.txt'));
    yield LicenseEntryWithLineBreaks(['FFmpeg', 'libmpv'], '${await rootBundle.loadString('assets/licencas/LGPL-3.txt')}\n\n${await rootBundle.loadString('assets/licencas/GPL-3.txt')}');
    yield LicenseEntryWithLineBreaks(['stable-diffusion.cpp', 'llama.cpp', 'ggml', 'FFmpeg', 'Wan 2.2', 'FastWan'], await rootBundle.loadString('assets/licencas/motores.txt'));
  });
  // A janela aparece já: se algo impedir a abertura, a pessoa vê o motivo em vez de nada.
  runApp(Start(boot: boot, app: claquete));
}
