import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../services/native.dart';
import 'models.dart';

class AiError implements Exception {
  const AiError(this.message);
  final String message;
  @override
  String toString() => message;
}

class Cancelled implements Exception {
  const Cancelled();
}

/// Andamento real, lido do que o motor informa.
class Progress {
  const Progress(this.fraction, this.label);
  final double fraction;
  final String label;
}

/// Últimas linhas do motor quando algo deu errado, para o diagnóstico.
String lastLog = '';

/// Em testes com Vulkan por software, as matrizes cooperativas calcularam errado. Ficam desligadas até o teste da placa
/// provar, comparando com o processador, que elas funcionam na placa da pessoa.
const safeGpu = {'GGML_VK_DISABLE_COOPMAT': '1', 'GGML_VK_DISABLE_COOPMAT2': '1'};

String _exe(Device d, String folder, String name) => [d.libDir, folder, Platform.isWindows ? '$name.exe' : name].join(Platform.pathSeparator);

/// Abre um motor e garante que ele termine junto com o aplicativo.
Future<Process> _open(String exe, List<String> args, Directory work, Map<String, String> env) async {
  final p = await Process.start(exe, args, workingDirectory: work.path, environment: {'TMPDIR': work.path, ...env});
  unawaited(Native.guard(p.pid).catchError((Object _) {}));
  return p;
}

/// Um processo de trabalho que pode ser interrompido.
class Runner {
  Process? _p;
  var _cancelled = false;

  void reset() => _cancelled = false;
  void cancel() {
    _cancelled = true;
    _p?.kill(ProcessSignal.sigkill);
  }

  void check() {
    if (_cancelled) throw const Cancelled();
  }

  Future<List<String>> run(String exe, List<String> args, Directory work, {Map<String, String> env = const {}, bool gpu = false, void Function(String line)? onLine}) async {
    check();
    final tail = <String>[], p = _p = await _open(exe, args, work, env);
    void keep(String l) {
      if (l.trim().isEmpty) return;
      onLine?.call(l);
      tail.add(l.length > 400 ? l.substring(0, 400) : l);
      if (tail.length > 60) tail.removeAt(0);
    }

    try {
      // O andamento vem com retorno de carro, que também conta como fim de linha.
      await Future.wait([for (final s in [p.stdout, p.stderr]) s.transform(const Utf8Decoder(allowMalformed: true)).transform(const LineSplitter()).forEach(keep)]);
      final code = await p.exitCode;
      check();
      if (code != 0) {
        final e = explainExit(code, tail, gpu: gpu);
        lastLog = '$e\n\n${tail.join('\n')}';
        throw AiError(e);
      }
      return tail;
    } finally {
      _p = null;
    }
  }
}

String explainExit(int code, List<String> tail, {bool gpu = false}) {
  final text = tail.join('\n');
  if (gpu && RegExp('ErrorDeviceLost|device lost', caseSensitive: false).hasMatch(text)) return 'A placa de vídeo parou de responder. Atualize o driver dela ou escolha o processador em Configurações.';
  if (gpu && RegExp('OutOfDeviceMemory|out of memory|failed to allocate|ErrorOutOf|alloc.*fail', caseSensitive: false).hasMatch(text)) return 'Faltou memória na placa de vídeo. Escolha uma qualidade menor ou um modelo mais leve.';
  if (code == -9 || code == 137 || code == -1073741801 || RegExp('bad_alloc|failed to alloc|out of memory', caseSensitive: false).hasMatch(text)) return 'Faltou memória no computador. Feche outros programas ou escolha uma qualidade menor.';
  if (RegExp('load .*(fail|error)|failed to load|invalid .*file|unable to open', caseSensitive: false).hasMatch(text)) return 'Um arquivo do modelo está com problema. Apague o modelo e baixe de novo em Modelos de IA.';
  if (code == -4 || code == -1073741795) return 'O processador deste computador não é compatível com o motor.';
  return 'O motor parou antes de terminar (código $code). Tente de novo.';
}

/// Lê o andamento de uma cena: entender o texto, criar em etapas e montar os quadros.
class SceneReader {
  SceneReader(this.steps, {this.decodeShare = 0.25});
  final int steps;

  /// Parte do tempo que fica para montar os quadros.
  final double decodeShare;
  var _step = 0;
  var _decoding = false;

  /// Segundos da última etapa, informados pelo motor.
  double? pace;

  Progress? read(String line) {
    final m = RegExp(r'\b(\d+)/(\d+) - ([\d.]+)\s*(s/it|it/s)').firstMatch(line), top = 1 - decodeShare;
    if (m != null) {
      final a = int.parse(m.group(1)!), b = int.parse(m.group(2)!);
      if (!_decoding && b == steps && a >= _step) {
        _step = a;
        final t = double.tryParse(m.group(3)!) ?? 0;
        if (t > 0) pace = m.group(4) == 's/it' ? t : 1 / t;
        return Progress(0.08 + (top - 0.08) * a / b, a < b ? 'Criando as imagens, etapa ${a + 1} de $b' : 'Montando os quadros');
      }
      if (_decoding && b > 0) return Progress(top + (0.99 - top) * a / b, 'Montando os quadros');
      return null;
    }
    if (RegExp('sampl(e|ing) completed').hasMatch(line)) {
      _decoding = true;
      return Progress(top, 'Montando os quadros');
    }
    if (_step == 0 && !_decoding && line.contains('encode_prompt completed')) return Progress(0.08, 'Criando as imagens, etapa 1 de $steps');
    return null;
  }
}

/// stable-diffusion.cpp, executado como processo separado. Um travamento dele não derruba o aplicativo.
class VideoEngine {
  final runner = Runner();

  /// Segundos por etapa na última cena criada.
  double? pace;

  /// Cria os quadros de uma cena em [out], numerados, e devolve a lista em ordem.
  /// [quick]: decodificador pequeno. [probe]: uma etapa só, para comparar a placa com o processador sem que as diferenças cresçam.
  Future<List<File>> frames({required Device device, required Directory models, required Directory work, required Directory out, required AiModel model, required String prompt, required int width, required int height, required int count, required int seed,
      bool quick = false, bool fast = false, bool probe = false, File? first, File? preview, required void Function(Progress) onProgress}) async {
    String m(ModelFile f) => '${models.path}${Platform.pathSeparator}${f.name}';
    final text = File('${work.path}${Platform.pathSeparator}cena.txt')..writeAsStringSync(prompt), gpu = device.gpu, steps = probe ? 1 : model.steps;
    final args = ['-M', 'vid_gen', '--diffusion-model', m(model.main), '--t5xxl', m(textReader), if (quick) ...['--taesd', m(quickDecoder)] else ...['--vae', m(fineDecoder), '--vae-tiling', '--vae-tile-size', '256x256'],
      '--prompt-file', text.path, '-W', '$width', '-H', '$height', '--video-frames', '$count', '--fps', '$fps', '-s', '$seed', '--rng', 'cpu', '-t', '${device.threads}', '--backend', gpu?.id ?? 'cpu', '--max-ram', (device.ramMb / 1024 * 0.55).toStringAsFixed(1), '-v',
      '--steps', '$steps',
      if (model.studio) ...['--sampling-method', 'euler', '--cfg-scale', '5', '--flow-shift', '5', '-n', 'static image, blurry, low quality, watermark, subtitles, text, deformed hands, extra limbs, distorted face']
      else ...['--sampling-method', 'lcm', '--cfg-scale', '1', '--sigmas', probe ? '1,0' : '1,0.757,0.522,0'],
      if (first != null) ...['-i', first.path], if (preview != null) ...['--preview', 'proj', '--preview-path', preview.path],
      '-o', '${out.path}${Platform.pathSeparator}q_%04d.png'];
    out.createSync(recursive: true);
    final reader = SceneReader(steps, decodeShare: quick ? 0.12 : 0.35);
    onProgress(const Progress(0.01, 'Lendo a descrição'));
    await runner.run(_exe(device, 'video', 'sd-cli'), args, work, env: gpu != null && !fast ? safeGpu : const {}, gpu: gpu != null, onLine: (l) {
      final now = reader.read(l);
      if (now != null) onProgress(now);
    });
    pace = reader.pace;
    final list = out.listSync().whereType<File>().where((f) => f.path.endsWith('.png')).toList()..sort((a, b) => a.path.compareTo(b.path));
    if (list.length < 2) throw const AiError('O motor terminou sem criar as imagens. Tente de novo.');
    return list;
  }
}

/// Monta o vídeo com o FFmpeg: quadros viram cenas, e as cenas viram o arquivo final com a trilha.
class Montage {
  Montage(this.runner);
  final Runner runner;
  String? _codec;

  static const _h264 = {
    'libopenh264': ['-c:v', 'libopenh264', '-b:v', '14M', '-maxrate', '20M', '-profile:v', 'high'],
    'h264_mf': ['-c:v', 'h264_mf', '-rate_control', 'quality', '-quality', '88'],
    'mpeg4': ['-c:v', 'mpeg4', '-q:v', '2'],
  };

  Future<List<String>> _ff(Device d, List<String> args, Directory work) => runner.run(_exe(d, 'video', 'ffmpeg'), ['-hide_banner', '-nostdin', '-y', ...args], work);

  /// Junta os quadros em uma cena sem som. [skipFirst]: o primeiro quadro repete o fim da cena anterior.
  Future<void> scene(Device d, Directory frames, File to, Directory work, {bool skipFirst = false}) async {
    for (final c in _codec != null ? [_codec!] : _h264.keys) {
      try {
        await _ff(d, ['-framerate', '$fps', '-start_number', skipFirst ? '1' : '0', '-i', '${frames.path}${Platform.pathSeparator}q_%04d.png', ..._h264[c]!, '-pix_fmt', 'yuv420p', '-colorspace', 'bt709', '-color_primaries', 'bt709', '-color_trc', 'bt709',
            '-vf', 'scale=out_color_matrix=bt709:out_range=tv', '-g', '24', '-bf', '0', '-video_track_timescale', '12288', to.path], work);
        _codec = c;
        return;
      } on AiError {
        if (_codec != null || c == _h264.keys.last) throw const AiError('Não consegui montar o vídeo. Verifique o espaço livre no disco.');
      }
    }
  }

  /// Junta as cenas e põe a trilha: ela repete se for curta e some aos poucos no fim.
  Future<void> join(Device d, List<File> scenes, File to, Directory work, {required double seconds, String music = ''}) async {
    final list = File('${work.path}${Platform.pathSeparator}cenas.txt')..writeAsStringSync([for (final s in scenes) "file '${s.path.replaceAll(r'\', '/').replaceAll("'", r"'\''")}'"].join('\n'));
    final fade = (seconds * 0.2).clamp(0.3, 2.0);
    await _ff(d, ['-f', 'concat', '-safe', '0', '-i', list.path, if (music.isNotEmpty) ...['-stream_loop', '-1', '-i', music, '-map', '0:v', '-map', '1:a', '-c:a', 'aac', '-b:a', '192k', '-ar', '48000', '-ac', '2', '-af', 'afade=t=out:st=${(seconds - fade).toStringAsFixed(2)}:d=${fade.toStringAsFixed(2)}', '-t', seconds.toStringAsFixed(3)],
        '-c:v', 'copy', '-movflags', '+faststart', to.path], work);
  }

  /// Uma imagem do vídeo, para a capa.
  Future<void> still(Device d, File video, File to, Directory work, {double at = 0.5}) => _ff(d, ['-ss', at.toStringAsFixed(2), '-i', video.path, '-frames:v', '1', '-vf', "scale='min(960,iw)':-2", '-q:v', '3', to.path], work);

  /// Recorta a foto para o tamanho do vídeo, sem deformar.
  Future<void> fitImage(Device d, String from, File to, int w, int h, Directory work) => _ff(d, ['-i', from, '-frames:v', '1', '-vf', 'scale=$w:$h:force_original_aspect_ratio=increase,crop=$w:$h', to.path], work);

  /// Quadro pequeno em tons de cinza, para comparar a placa com o processador.
  Future<List<int>> gray(Device d, File image, Directory work) async {
    final out = File('${work.path}${Platform.pathSeparator}cinza.raw');
    await _ff(d, ['-i', image.path, '-vf', 'scale=64:64', '-f', 'rawvideo', '-pix_fmt', 'gray', out.path], work);
    return out.readAsBytesSync();
  }
}

/// Quanto duas imagens são parecidas: 1 é idêntica, perto de 0 não tem relação.
double similarity(List<int> x, List<int> y) {
  final n = min(x.length, y.length);
  if (n < 100) return 0;
  double mean(List<int> v) => v.take(n).fold(0, (a, b) => a + b) / n;
  final mx = mean(x), my = mean(y);
  var xy = 0.0, xx = 0.0, yy = 0.0;
  for (var i = 0; i < n; i++) {
    final a = x[i] - mx, b = y[i] - my;
    xy += a * b;
    xx += a * a;
    yy += b * b;
  }
  return xx == 0 || yy == 0 ? 0 : xy / sqrt(xx * yy);
}

/// Pergunta ao motor quais placas de vídeo ele consegue usar. Nulo se ele não respondeu.
Future<List<Gpu>?> findGpus(Device d) async {
  try {
    final r = await Process.run(_exe(d, 'texto', 'llama-server'), ['--list-devices'], stdoutEncoding: const Utf8Codec(allowMalformed: true), stderrEncoding: const Utf8Codec(allowMalformed: true)).timeout(const Duration(seconds: 30));
    if (r.exitCode != 0) return null;
    return Gpu.parse('${r.stdout}\n${r.stderr}').where((g) => !g.software).toList();
  } catch (_) {
    return null;
  }
}

/// Roteirista: llama.cpp escutando só dentro do computador, com senha nova a cada abertura.
class TextEngine {
  Process? _p;
  String? _model;
  late int _port;
  late String _key;
  Timer? _rest;
  HttpClientRequest? _request;
  var _cancelled = false;

  Future<void> _start(Device d, File model, Directory work) async {
    final id = '${model.path}|${d.gpu?.id}|${d.threads}';
    if (_p != null && _model == id) return;
    await stop();
    final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    _port = probe.port;
    await probe.close();
    final r = Random.secure();
    _key = List.generate(24, (_) => r.nextInt(36).toRadixString(36)).join();
    final tail = <String>[];
    final p = _p = await _open(_exe(d, 'texto', 'llama-server'), ['-m', model.path, '-t', '${d.threads}', '-c', '8192', '-np', '1', '-b', '512', '--host', '127.0.0.1', '--port', '$_port', '--reasoning-budget', '0', '--no-webui',
      '--device', d.gpu?.id ?? 'none'], work, {'LLAMA_API_KEY': _key, 'LLAMA_CACHE': work.path, ...safeGpu});
    _model = id;
    int? exit;
    p.exitCode.then((c) {
      exit = c;
      if (identical(_p, p)) _p = null;
    });
    void keep(String l) {
      tail.add(l);
      if (tail.length > 40) tail.removeAt(0);
    }

    for (final s in [p.stdout, p.stderr]) {
      s.transform(const Utf8Decoder(allowMalformed: true)).transform(const LineSplitter()).listen(keep, onError: (_) {});
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 2);
    try {
      final end = DateTime.now().add(const Duration(minutes: 3));
      while (exit == null && !_cancelled) {
        try {
          final res = await (await client.getUrl(Uri.parse('http://127.0.0.1:$_port/health'))).close();
          await res.drain<void>();
          if (res.statusCode == 200) return;
        } on IOException {/* ainda carregando */}
        if (DateTime.now().isAfter(end)) break;
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    } finally {
      client.close(force: true);
    }
    final code = exit ?? -9;
    await stop();
    if (_cancelled) throw const Cancelled();
    lastLog = tail.join('\n');
    throw AiError(explainExit(code, tail, gpu: d.gpu != null));
  }

  Future<String> write({required Device device, required File model, required Directory work, required List<Map<String, String>> messages, void Function(String)? onText, int maxTokens = 2600, double temperature = 0.8}) async {
    _cancelled = false;
    _rest?.cancel();
    await _start(device, model, work);
    final client = HttpClient(), out = StringBuffer();
    try {
      final q = _request = await client.postUrl(Uri.parse('http://127.0.0.1:$_port/v1/chat/completions'));
      q.headers
        ..contentType = ContentType.json
        ..set('Authorization', 'Bearer $_key');
      q.write(jsonEncode({'messages': messages, 'stream': true, 'max_tokens': maxTokens, 'temperature': temperature, 'top_p': 0.95, 'repeat_penalty': 1.05, 'chat_template_kwargs': {'enable_thinking': false}}));
      final res = await q.close();
      if (res.statusCode != 200) throw const AiError('O roteirista não respondeu. Tente de novo.');
      await for (final line in res.transform(const Utf8Decoder(allowMalformed: true)).transform(const LineSplitter())) {
        if (!line.startsWith('data: ') || line == 'data: [DONE]') continue;
        final choices = (jsonDecode(line.substring(6)) as Map)['choices'] as List?;
        final piece = choices == null || choices.isEmpty ? null : ((choices.first as Map)['delta'] as Map?)?['content'];
        if (piece is String) {
          out.write(piece);
          onText?.call(out.toString());
        }
      }
      return out.toString();
    } on IOException {
      if (_cancelled) throw const Cancelled();
      throw const AiError('O roteirista parou. Se acontecer de novo, feche outros aplicativos ou escolha um modelo mais leve.');
    } finally {
      _request = null;
      client.close(force: true);
      // Libera a memória se a conversa parar.
      _rest = Timer(const Duration(minutes: 3), stop);
    }
  }

  void cancel() {
    _cancelled = true;
    _request?.abort();
    stop();
  }

  Future<void> stop() async {
    _rest?.cancel();
    final p = _p;
    _p = null;
    _model = null;
    if (p == null) return;
    p.kill(ProcessSignal.sigkill);
    await p.exitCode;
  }
}
