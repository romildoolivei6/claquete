import 'dart:io';

import 'package:flutter/services.dart';

/// Funções do Windows, em windows/runner/native_channel.cpp.
class Native {
  static const _ch = MethodChannel('claquete/native');

  /// Processador, memória, disco e placas de vídeo deste computador.
  static Future<Map<String, dynamic>> device({String path = ''}) async => (await _ch.invokeMapMethod<String, dynamic>('device', {'path': path}))!;
  static Future<String> downloads() async => await _ch.invokeMethod<String>('downloads') ?? '';
  static Future<String?> pickFolder(String title) async => _filled(await _ch.invokeMethod<String>('pickFolder', {'title': title}));
  static Future<String?> pickSave(String name) async => _filled(await _ch.invokeMethod<String>('pickSave', {'name': name}));
  static Future<String?> pickImage() async => _filled(await _ch.invokeMethod<String>('pickOpen', {'title': 'Foto que abre o vídeo', 'label': 'Imagens', 'pattern': '*.jpg;*.jpeg;*.png;*.webp;*.bmp'}));
  static Future<String?> pickMusic() async => _filled(await _ch.invokeMethod<String>('pickOpen', {'title': 'Trilha sonora', 'label': 'Músicas', 'pattern': '*.mp3;*.wav;*.m4a;*.aac;*.ogg;*.opus;*.flac'}));
  static Future<String?> pickVoice() async => _filled(await _ch.invokeMethod<String>('pickOpen', {'title': 'Gravação de voz', 'label': 'Gravações', 'pattern': '*.wav;*.mp3;*.m4a;*.aac;*.ogg;*.opus;*.flac'}));
  static Future<void> reveal(String path) => _ch.invokeMethod('reveal', {'path': path});
  static Future<void> openFolder(String path) => _ch.invokeMethod('openFolder', {'path': path});
  static Future<void> openUrl(String url) => _ch.invokeMethod('openUrl', {'url': url});

  /// O motor com este número de processo termina junto com o aplicativo.
  static Future<void> guard(int pid) => _ch.invokeMethod('guard', {'pid': pid});
  static String? _filled(String? s) => s == null || s.isEmpty ? null : s;

  /// Abrir junto com o Windows. Sem [on], só consulta.
  static Future<bool> startup([bool? on]) async => await _ch.invokeMethod<bool>('startup', {'on': on == null ? -1 : on ? 1 : 0}) ?? false;

  /// Próximo vídeo do calendário. Com [keep], fechar a janela deixa o aplicativo ao lado do relógio.
  static Future<void> schedule(DateTime? at, {required bool keep}) => _ch.invokeMethod('schedule', {'at': at?.millisecondsSinceEpoch ?? 0, 'keep': keep ? 1 : 0});

  /// Copia para [folder] sem sobrescrever nada. Devolve o caminho final.
  static Future<String> copyTo(String path, String folder, String name) async {
    final dot = name.lastIndexOf('.'), base = name.substring(0, dot), ext = name.substring(dot);
    var to = File('$folder${Platform.pathSeparator}$name');
    for (var n = 2; to.existsSync(); n++) {
      to = File('$folder${Platform.pathSeparator}$base ($n)$ext');
    }
    await to.parent.create(recursive: true);
    await File(path).copy(to.path);
    return to.path;
  }

  static Future<void> copyOver(String path, String to) => File(path).copy(to);

  /// Impede que o computador durma e mostra o andamento na barra de tarefas. [percent] nulo: sem andamento conhecido.
  static Future<void> working(int? percent) => _ch.invokeMethod('working', {'percent': percent ?? -1});
  static Future<void> idle() => _ch.invokeMethod('idle');

  /// Aviso de que terminou. Só aparece se o aplicativo não estiver na frente.
  static Future<void> finished(String title, String text) => _ch.invokeMethod('finished', {'title': title, 'text': text});
}
