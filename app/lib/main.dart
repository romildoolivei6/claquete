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
import 'services/native.dart';

Future<Boot> boot() async {
  MediaKit.ensureInitialized();
  // CLAQUETE_DADOS permite guardar tudo em outra pasta, como em um disco externo.
  final root = Platform.environment['CLAQUETE_DADOS'] ?? '${Platform.environment['LOCALAPPDATA']}\\Claquete', paths = Paths('$root\\dados', '$root\\temp');
  sqfliteFfiInit();
  final db = await AppDatabase.open('${paths.docs}\\claquete.db', factory: databaseFactoryFfi);
  await db.cleanUp();
  final settings = await db.settings(), models = Directory(settings['models_dir'] ?? '$root\\modelos')..createSync(recursive: true);
  return Boot(db: db, paths: paths, settings: settings, downloader: Downloader(models), version: (await PackageInfo.fromPlatform()).version, device: Device.fromWindows(await Native.device(path: models.path), '${File(Platform.resolvedExecutable).parent.path}\\motores'));
}

Widget claquete(Boot b) => ProviderScope(retry: (_, _) => null, overrides: [bootProvider.overrideWithValue(b)], child: const ClaqueteApp());

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(['Fontes Barlow e Barlow Condensed'], await rootBundle.loadString('assets/fonts/OFL-Barlow.txt'));
    yield LicenseEntryWithLineBreaks(['stable-diffusion.cpp', 'llama.cpp', 'ggml', 'FFmpeg', 'Wan 2.2', 'FastWan'], await rootBundle.loadString('assets/licencas/motores.txt'));
  });
  runApp(claquete(await boot()));
}
