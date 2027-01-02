import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../services/log.dart';
import '../services/native.dart';
import 'models.dart';
import 'sound.dart';

/// [kind]: memory, lost ou stuck quando o problema foi a placa de vídeo, para tentar outro caminho.
class AiError implements Exception {
  const AiError(this.message, {this.kind = ''});
  final String message, kind;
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
Future<Process> _openEngine(String exe, List<String> args, Directory work, Map<String, String> env) async {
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

  Future<List<String>> run(String exe, List<String> args, Directory work, {Map<String, String> env = const {}, bool gpu = false, Duration? silence, void Function(String line)? onLine}) async {
    check();
    final tail = <String>[], p = _p = await _openEngine(exe, args, work, env);
    // Um motor travado fica mudo: passado o prazo, é encerrado em vez de prender o aplicativo a noite toda.
    var stuck = false;
    Timer? watch;
    void alive() {
      if (silence == null) return;
      watch?.cancel();
      watch = Timer(silence, () {
        stuck = true;
        p.kill(ProcessSignal.sigkill);
      });
    }

    alive();
    void keep(String l) {
      alive();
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
      if (stuck) {
        Log.add('O motor ficou ${silence!.inMinutes} min sem responder e foi encerrado.');
        throw AiError(gpu ? 'A placa de vídeo parou de responder. Atualize o driver dela ou escolha o processador em Configurações.' : 'O motor parou de responder. Tente de novo.', kind: 'stuck');
      }
      if (code != 0) {
        final e = explainExit(code, tail, gpu: gpu), text = tail.join('\n');
        lastLog = '$e\n\n${Log.engineLines(tail)}';
        Log.add('${exe.split(Platform.pathSeparator).last}, código $code: $lastLog');
        throw AiError(e, kind: !gpu ? '' : RegExp('device ?lost', caseSensitive: false).hasMatch(text) ? 'lost' : e.contains('memória') ? 'memory' : '');
      }
      return tail;
    } finally {
      watch?.cancel();
      _p = null;
    }
  }
}

String explainExit(int code, List<String> tail, {bool gpu = false}) {
  final text = tail.join('\n');
  if (gpu && RegExp('ErrorDeviceLost|device lost', caseSensitive: false).hasMatch(text)) return 'A placa de vídeo parou de responder. Atualize o driver dela ou escolha o processador em Configurações.';
  if (gpu && RegExp('OutOfDeviceMemory|out of memory|failed to allocate|ErrorOutOf|alloc.*fail', caseSensitive: false).hasMatch(text)) return 'Faltou memória na placa de vídeo. Feche jogos e outros programas que usam a placa e continue: as cenas prontas ficam guardadas.';
  if (code == -9 || code == 137 || code == -1073741801 || RegExp('bad_alloc|failed to alloc|out of memory', caseSensitive: false).hasMatch(text)) return 'Faltou memória no computador. Feche outros programas e continue: as cenas prontas ficam guardadas.';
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
      bool quick = false, bool fast = false, bool probe = false, bool light = false, Duration silence = const Duration(minutes: 20), File? first, File? preview, required void Function(Progress) onProgress}) async {
    String m(ModelFile f) => '${models.path}${Platform.pathSeparator}${f.name}';
    final text = File('${work.path}${Platform.pathSeparator}cena.txt')..writeAsStringSync(prompt), gpu = device.gpu, steps = probe ? 1 : model.steps;
    final args = ['-M', 'vid_gen', '--diffusion-model', m(model.main), '--t5xxl', m(textReader), if (quick) ...['--taesd', m(quickDecoder)] else ...['--vae', m(fineDecoder), '--vae-tiling', '--vae-tile-size', '256x256'],
      '--prompt-file', text.path, '-W', '$width', '-H', '$height', '--video-frames', '$count', '--fps', '$fps', '-s', '$seed', '--rng', 'cpu', '-t', '${device.threads}', ..._place(device, light), '-v',
      '--steps', '$steps',
      if (model.studio) ...['--sampling-method', 'euler', '--cfg-scale', '5', '--flow-shift', '5', '-n', 'static image, blurry, low quality, watermark, subtitles, text, deformed hands, extra limbs, distorted face']
      else ...['--sampling-method', 'lcm', '--cfg-scale', '1', '--sigmas', probe ? '1,0' : '1,0.757,0.522,0'],
      if (first != null) ...['-i', first.path], if (preview != null) ...['--preview', 'proj', '--preview-path', preview.path],
      '-o', '${out.path}${Platform.pathSeparator}q_%04d.png'];
    out.createSync(recursive: true);
    final reader = SceneReader(steps, decodeShare: quick ? 0.12 : 0.35);
    onProgress(const Progress(0.01, 'Lendo a descrição'));
    await runner.run(_exe(device, 'video', 'sd-cli'), args, work, env: gpu != null && !fast ? safeGpu : const {}, gpu: gpu != null, silence: gpu == null ? const Duration(hours: 3) : silence, onLine: (l) {
      final now = reader.read(l);
      if (now != null) onProgress(now);
    });
    pace = reader.pace;
    final list = out.listSync().whereType<File>().where((f) => f.path.endsWith('.png')).toList()..sort((a, b) => a.path.compareTo(b.path));
    if (list.length < 2) throw const AiError('O motor terminou sem criar as imagens. Tente de novo.');
    return list;
  }
}

/// Lê o andamento de uma imagem parada.
class StillReader extends SceneReader {
  StillReader(super.steps, this.label) : super(decodeShare: 0.2);
  final String label;
  @override
  Progress? read(String line) {
    final p = super.read(line);
    return p == null ? null : Progress(p.fraction, label);
  }
}

extension StudioImages on VideoEngine {
  /// Uma imagem parada: retrato ou primeiro quadro de um plano. [refs]: imagens de quem aparece, na ordem citada no pedido.
  Future<void> still({required Device device, required Directory models, required Directory work, required AiModel model, required File to, required String prompt, required int width, required int height, required int seed, List<File> refs = const [], bool light = false, required String label, required void Function(Progress) onProgress}) async {
    String m(ModelFile f) => '${models.path}${Platform.pathSeparator}${f.name}';
    final text = File('${work.path}${Platform.pathSeparator}imagem.txt')..writeAsStringSync(prompt), made = File('${work.path}${Platform.pathSeparator}imagem.png'), gpu = device.gpu;
    if (made.existsSync()) made.deleteSync();
    final reader = StillReader(model.steps, label);
    await runner.run(_exe(device, 'video', 'sd-cli'), ['--diffusion-model', m(model.files[0]), '--vae', m(model.files[1]), '--llm', m(model.files[2]), '--vae-tiling', '--prompt-file', text.path, '-W', '$width', '-H', '$height', '-s', '$seed', '--rng', 'cpu', '-t', '${device.threads}',
      '--steps', '${model.steps}', '--cfg-scale', '1', '--sampling-method', 'euler', ..._place(device, light), '-v', for (final r in refs) ...['-r', r.path], '-o', made.path], work, env: gpu == null ? const {} : safeGpu, gpu: gpu != null, silence: gpu == null ? const Duration(hours: 2) : const Duration(minutes: 20), onLine: (l) {
      final now = reader.read(l);
      if (now != null) onProgress(now);
    });
    if (!made.existsSync() || made.lengthSync() < 1000) throw const AiError('O motor terminou sem criar a imagem. Tente de novo.');
    await made.copy('${to.path}.parcial');
    await File('${to.path}.parcial').rename(to.path);
  }

  /// Imagem e som juntos, com o MiniMax H3. Devolve um arquivo com as duas coisas.
  Future<File> joint({required Device device, required Directory models, required Directory work, required AiModel model, required String prompt, required int width, required int height, required int count, required int seed, List<File> pictures = const [], List<File> voices = const [], bool light = false, File? preview, required void Function(Progress) onProgress}) async {
    String m(ModelFile f) => '${models.path}${Platform.pathSeparator}${f.name}';
    final text = File('${work.path}${Platform.pathSeparator}plano.txt')..writeAsStringSync(prompt), made = File('${work.path}${Platform.pathSeparator}plano.avi'), gpu = device.gpu;
    if (made.existsSync()) made.deleteSync();
    final reader = SceneReader(model.steps, decodeShare: 0.25);
    onProgress(const Progress(0.01, 'Lendo a descrição'));
    await runner.run(_exe(device, 'video', 'sd-cli'), ['-M', 'vid_gen', '--diffusion-model', m(model.files[0]), '--llm', m(model.files[1]), '--vae', m(model.files[2]), '--audio-vae', m(model.files[3]), '--vae-tiling', '--temporal-tiling',
      '--prompt-file', text.path, '-W', '$width', '-H', '$height', '--video-frames', '$count', '--fps', '$fps', '-s', '$seed', '--rng', 'cpu', '-t', '${device.threads}', '--cfg-scale', '1', '--sampling-method', 'euler', '--sigmas', 'hyperflow-h3-flash-${model.steps}', ..._place(device, light), '-v',
      for (final p in pictures) ...['-r', p.path], for (final v in voices) ...['--ref-audio', v.path], if (preview != null) ...['--preview', 'proj', '--preview-path', preview.path], '-o', made.path], work, env: gpu == null ? const {} : safeGpu, gpu: gpu != null, silence: gpu == null ? const Duration(hours: 12) : const Duration(minutes: 60), onLine: (l) {
      final now = reader.read(l);
      if (now != null) onProgress(now);
    });
    pace = reader.pace;
    if (!made.existsSync() || made.lengthSync() < 10000) throw const AiError('O motor terminou sem criar o plano. Tente de novo.');
    return made;
  }
}

/// Onde calcular e quanta memória usar. O que não cabe na placa fica na memória do computador, e o que não cabe nela é relido do disco: demora mais, com o mesmo resultado.
/// [light]: depois de faltar memória, usa bem menos.
List<String> _place(Device d, bool light) => ['--backend', d.gpu?.id ?? 'cpu', '--max-ram', (d.ramMb / 1024 * (light ? 0.35 : 0.55)).toStringAsFixed(1), if (d.gpu != null && light) ...['--max-vram', (d.gpu!.vramMb / 1024 * 0.55).toStringAsFixed(1)]];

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

  Future<List<String>> _ff(Device d, List<String> args, Directory work) => runner.run(_exe(d, 'video', 'ffmpeg'), ['-hide_banner', '-nostdin', '-nostats', '-y', ...args], work);

  /// Junta [count] quadros em uma cena sem som, a partir de [start]: os anteriores só servem para a imagem se acomodar.
  /// Sai em [size], na proporção exata do formato: sobra da borda é cortada e a imagem é ampliada.
  Future<void> scene(Device d, Directory frames, File to, Directory work, {required int start, required int count, required (int, int) from, required (int, int) size}) async {
    final (w, h) = size;
    final (iw, ih) = from;
    final cw = min(iw, ih * w ~/ h) ~/ 2 * 2, ch = min(ih, iw * h ~/ w) ~/ 2 * 2;
    await _encode(d, ['-framerate', '$fps', '-start_number', '$start', '-i', '${frames.path}${Platform.pathSeparator}q_%04d.png', '-frames:v', '$count'], to, work, size == from ? '' : 'crop=$cw:$ch,scale=$w:$h:flags=lanczos,');
  }

  /// O mesmo que [scene], a partir de um vídeo que o motor já entregou montado.
  Future<void> recut(Device d, File from, File to, Directory work, {required int count, required (int, int) size}) async {
    final (w, h) = size;
    await _encode(d, ['-i', from.path, '-map', '0:v:0', '-r', '$fps', '-frames:v', '$count'], to, work, 'scale=$w:$h:force_original_aspect_ratio=increase:flags=lanczos,crop=$w:$h,setsar=1,tpad=stop_mode=clone:stop_duration=1,');
  }

  /// Uma imagem parada com movimento de câmera: aproxima, afasta ou desliza, sem tremer.
  Future<void> camera(Device d, File image, File to, Directory work, {required int count, required (int, int) size, required int move}) async {
    final (w, h) = size;
    // O corte desliza sobre a imagem bem ampliada: assim o movimento fica liso, sem saltos de um ponto.
    final t = 'on/$count', ease = '(0.5-0.5*cos(PI*$t))';
    final (z, x, y) = switch (move % 4) { 0 => ('1+0.14*$ease', 'iw/2-iw/zoom/2', 'ih/2-ih/zoom/2'), 1 => ('1.14-0.14*$ease', 'iw/2-iw/zoom/2', 'ih/2-ih/zoom/2'), 2 => ('1.12', '(iw-iw/zoom)*$ease', 'ih/2-ih/zoom/2'), _ => ('1.12', '(iw-iw/zoom)*(1-$ease)', 'ih/2-ih/zoom/2') };
    await _encode(d, ['-i', image.path, '-frames:v', '$count'], to, work, "scale=${w * 4}:${h * 4}:force_original_aspect_ratio=increase:flags=lanczos,crop=${w * 4}:${h * 4},setsar=1,zoompan=z='$z':x='$x':y='$y':d=$count:s=${w}x$h:fps=$fps,");
  }

  Future<void> _encode(Device d, List<String> input, File to, Directory work, String filter) async {
    for (final c in _codec != null ? [_codec!] : _h264.keys) {
      try {
        await _ff(d, [...input, ..._h264[c]!, '-pix_fmt', 'yuv420p', '-colorspace', 'bt709', '-color_primaries', 'bt709', '-color_trc', 'bt709', '-vf', '${filter}scale=out_color_matrix=bt709:out_range=tv', '-g', '24', '-bf', '0', '-an', '-video_track_timescale', '12288', to.path], work);
        _codec = c;
        if (c == _h264.keys.last) Log.add('Sem codificador H.264 neste computador: o vídeo saiu em MPEG-4.');
        return;
      } on AiError catch (e) {
        if (_codec != null || c == _h264.keys.last) throw AiError(e.message.contains('memória') ? e.message : 'Não consegui montar o vídeo. Verifique o espaço livre no disco.');
      }
    }
  }

  File _list(List<File> files, Directory work) => File('${work.path}${Platform.pathSeparator}cenas.txt')..writeAsStringSync([for (final s in files) "file '${s.path.replaceAll(r'\', '/').replaceAll("'", r"'\''")}'"].join('\n'));

  /// Emenda planos iguais em uma cena, sem recomprimir.
  Future<void> glue(Device d, List<File> shots, File to, Directory work) => _ff(d, ['-f', 'concat', '-safe', '0', '-i', _list(shots, work).path, '-c', 'copy', to.path], work);

  /// Deixa qualquer som no formato das cenas: 48 kHz, estéreo, com a duração exata.
  Future<void> sound(Device d, File from, File to, Directory work, {required double seconds}) => _ff(d, ['-i', from.path, '-map', '0:a:0', '-af', 'aresample=48000,apad,atrim=end=${seconds.toStringAsFixed(4)}', '-ar', '48000', '-ac', '2', '-c:a', 'pcm_s16le', to.path], work);

  /// Os primeiros segundos com som de uma gravação, para servir de voz.
  Future<void> voiceSample(Device d, File from, File to, Directory work) => _ff(d, ['-i', from.path, '-map', '0:a:0', '-af', 'silenceremove=start_periods=1:start_threshold=-45dB,atrim=end=12,aresample=24000', '-ar', '24000', '-ac', '1', '-c:a', 'pcm_s16le', to.path], work);

  /// Grava a legenda na imagem de uma cena.
  Future<void> burn(Device d, File scene, File subtitles, Directory fonts, File to, Directory work) {
    // O caminho entra em um filtro: dois-pontos, barras e aspas têm significado nele. Os arquivos ficam na pasta de trabalho, com nomes simples.
    final name = subtitles.uri.pathSegments.last;
    return _encode(d, ['-i', scene.path], to, work, 'subtitles=$name:fontsdir=${fonts.uri.pathSegments.lastWhere((x) => x.isNotEmpty)},');
  }

  /// Junta as cenas e o som. A trilha repete se for curta, abaixa quando alguém fala e some no fim; o conjunto sai no volume das plataformas.
  Future<void> join(Device d, List<File> scenes, File to, Directory work, {required double seconds, String music = '', File? voices}) async {
    final time = seconds.toStringAsFixed(3), fade = (seconds * 0.2).clamp(0.3, 2.0), ends = 'afade=t=in:d=0.05,afade=t=out:st=${(seconds - fade).toStringAsFixed(2)}:d=${fade.toStringAsFixed(2)}', list = _list(scenes, work);
    File? audio;
    if (voices != null && music.isNotEmpty) {
      audio = File('${work.path}${Platform.pathSeparator}mistura.wav');
      await _ff(d, ['-i', voices.path, '-stream_loop', '-1', '-i', music, '-t', time, '-filter_complex',
        '[1:a:0]aresample=48000,aformat=channel_layouts=stereo,loudnorm=I=-22:TP=-3:LRA=9,aresample=48000,$ends[m];[0:a]asplit=2[v][k];[m][k]sidechaincompress=threshold=0.02:ratio=6:attack=40:release=600[q];[v][q]amix=inputs=2:normalize=0:duration=first[a]', '-map', '[a]', '-ar', '48000', '-ac', '2', '-c:a', 'pcm_s16le', audio.path], work);
    } else {
      audio = voices;
    }
    final input = audio?.path ?? music, loop = audio == null && music.isNotEmpty ? const ['-stream_loop', '-1'] : const <String>[];
    var level = '';
    if (input.isNotEmpty) {
      // Primeiro mede, depois corrige: tudo sai em -14 LUFS.
      level = loudnessFilter(await _ff(d, [...loop, '-i', input, '-t', time, '-map', '0:a:0', '-af', '$_norm:print_format=json', '-f', 'null', '-'], work));
    }
    await _ff(d, ['-f', 'concat', '-safe', '0', '-i', list.path, if (input.isNotEmpty) ...[...loop, '-i', input, '-map', '0:v', '-map', '1:a:0', '-c:a', 'aac', '-b:a', '256k', '-ar', '48000', '-ac', '2', '-af', audio == null ? '$level$ends' : '${level}aresample=48000', '-t', time],
        '-c:v', 'copy', '-metadata', 'comment=Criado com inteligência artificial no Claquete', '-movflags', '+faststart', to.path], work);
  }

  static const _norm = 'loudnorm=I=-14:TP=-1.5:LRA=11';

  /// Monta a correção de volume com o que o FFmpeg mediu. Vazio se a trilha é muda ou a medida não veio.
  static String loudnessFilter(List<String> lines) {
    String? read(String key) => RegExp('"$key"\\s*:\\s*"(-?[\\d.]+)"').firstMatch(lines.join('\n'))?.group(1);
    final i = read('input_i'), tp = read('input_tp'), lra = read('input_lra'), th = read('input_thresh'), off = read('target_offset');
    if (i == null || tp == null || lra == null || th == null || off == null || double.parse(i) < -60) return '';
    return '$_norm:measured_I=$i:measured_TP=$tp:measured_LRA=$lra:measured_thresh=$th:offset=$off:linear=true,';
  }

  /// Olha um vídeo pronto: quantos quadros tem, de que tamanho e se a cor pisca.
  Future<Look> look(Device d, File video, Directory work) async {
    final raw = File('${work.path}${Platform.pathSeparator}olhar.raw');
    final lines = await _ff(d, ['-i', video.path, '-map', '0:v:0', '-vf', 'scale=32:32', '-f', 'rawvideo', '-pix_fmt', 'rgb24', raw.path], work);
    final size = RegExp(r'Video:.*?\b(\d{2,5})x(\d{2,5})\b').firstMatch(lines.join('\n'));
    return Look.read(raw.readAsBytesSync(), width: int.parse(size?.group(1) ?? '0'), height: int.parse(size?.group(2) ?? '0'), sound: lines.any((l) => l.contains('Audio:')));
  }

  /// Uma imagem do vídeo, para a capa.
  Future<void> still(Device d, File video, File to, Directory work, {double at = 0.5}) => _ff(d, ['-ss', at.toStringAsFixed(2), '-i', video.path, '-frames:v', '1', '-vf', "scale='min(960,iw)':-2", '-q:v', '3', to.path], work);

  /// Recorta a foto para o tamanho do vídeo, sem deformar.
  Future<void> fitImage(Device d, String from, File to, int w, int h, Directory work) => _ff(d, ['-i', from, '-frames:v', '1', '-vf', 'scale=$w:$h:force_original_aspect_ratio=increase,crop=$w:$h', to.path], work);

  /// Todos os quadros de uma pasta, pequenos e em cores, para comparar a placa com o processador.
  Future<Uint8List> colors(Device d, Directory frames, Directory work) async {
    final out = File('${work.path}${Platform.pathSeparator}cores.raw');
    await _ff(d, ['-framerate', '$fps', '-i', '${frames.path}${Platform.pathSeparator}q_%04d.png', '-vf', 'scale=64:64', '-f', 'rawvideo', '-pix_fmt', 'rgb24', out.path], work);
    return out.readAsBytesSync();
  }
}

/// O que dá para ver em um vídeo só com contas nos quadros.
class Look {
  const Look({required this.frames, required this.flicker, required this.dark, required this.still, this.width = 0, this.height = 0, this.sound = false});
  final int frames, width, height;

  /// Quanto a cor média salta de um quadro para o outro. Nas 25 amostras boas ficou abaixo de 3; nas que piscam, entre 5,7 e 53.
  final double flicker;

  /// Parte dos quadros que é preta, e se a imagem não se mexe.
  final double dark;
  final bool still, sound;

  bool get flickers => flicker > 5;
  bool get black => dark > 0.3;

  /// O problema em palavras; nulo se a cena parece certa.
  String? get trouble => flickers ? 'as cores piscam' : black ? 'parte da imagem ficou preta' : still ? 'a imagem ficou parada' : null;

  static Look read(List<int> raw, {int width = 0, int height = 0, bool sound = false}) {
    const size = 32 * 32 * 3;
    final n = raw.length ~/ size, mean = [for (var f = 0; f < n; f++) [0.0, 0.0, 0.0]];
    var moved = 0.0;
    for (var f = 0; f < n; f++) {
      for (var i = 0; i < size; i++) {
        mean[f][i % 3] += raw[f * size + i] / 1024;
        if (f > 0) moved += (raw[f * size + i] - raw[(f - 1) * size + i]).abs();
      }
    }
    var jump = 0.0;
    for (var f = 2; f < n; f++) {
      for (var c = 0; c < 3; c++) {
        jump += (mean[f][c] - 2 * mean[f - 1][c] + mean[f - 2][c]).abs();
      }
    }
    return Look(frames: n, flicker: n < 3 ? 0 : jump / 3 / (n - 2), dark: n == 0 ? 1 : mean.where((m) => m[0] + m[1] + m[2] < 12).length / n, still: n > 12 && moved / size / (n - 1) < 0.02, width: width, height: height, sound: sound);
  }
}

/// As duas sequências mostram a mesma coisa, com as mesmas cores? Quadros de 64 x 64 em RGB.
bool samePictures(List<int> a, List<int> b) {
  const size = 64 * 64 * 3;
  final n = min(a.length, b.length) ~/ size;
  if (n == 0 || a.length != b.length) return false;
  for (var f = 0; f < n; f++) {
    final x = a.sublist(f * size, (f + 1) * size), y = b.sublist(f * size, (f + 1) * size);
    var off = 0.0;
    for (var i = 0; i < size; i++) {
      off += (x[i] - y[i]).abs();
    }
    if (off / size > 14 || similarity(x, y) < 0.9) return false;
  }
  return true;
}

/// Quanto duas imagens são parecidas: 1 é idêntica, perto de 0 não tem relação.
double similarity(List<int> x, List<int> y) {
  final n = min(x.length, y.length);
  if (n < 100) return 0;
  double mean(List<int> v) => v.take(n).fold(0.0, (a, b) => a + b) / n;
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

/// llama.cpp escutando só dentro do computador, com senha nova a cada abertura. Serve ao roteirista e às vozes.
class LocalServer {
  LocalServer(this.what);

  /// Como o motor aparece no registro.
  final String what;
  Process? _p;
  String? _open;
  late int port;
  late String key;
  Timer? _rest;
  HttpClientRequest? _request;
  var _cancelled = false;

  void _reset() {
    _cancelled = false;
    _rest?.cancel();
  }

  Future<void> _start(Device d, File model, Directory work, List<String> extra) async {
    final id = '${model.path}|${d.gpu?.id}|${d.threads}|${extra.join(' ')}';
    if (_p != null && _open == id) return;
    await stop();
    final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    port = probe.port;
    await probe.close();
    final r = Random.secure();
    key = List.generate(24, (_) => r.nextInt(36).toRadixString(36)).join();
    final tail = <String>[];
    final p = _p = await _openEngine(_exe(d, 'texto', 'llama-server'), ['-m', model.path, '-t', '${d.threads}', '-np', '1', '-b', '512', '--host', '127.0.0.1', '--port', '$port', '--no-webui', ...extra,
      '--device', d.gpu?.id ?? 'none'], work, {'LLAMA_API_KEY': key, 'LLAMA_CACHE': work.path, ...safeGpu});
    _open = id;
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
          final res = await (await client.getUrl(Uri.parse('http://127.0.0.1:$port/health'))).close();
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
    lastLog = Log.engineLines(tail);
    Log.add('$what, código $code: $lastLog');
    throw AiError(explainExit(code, tail, gpu: d.gpu != null), kind: d.gpu != null ? 'start' : '');
  }

  /// Faz um pedido e entrega a resposta a [read]. A memória é liberada se ninguém pedir mais nada por alguns minutos.
  Future<T> _post<T>(String path, Map<String, dynamic> body, Future<T> Function(HttpClientResponse) read, String failed) async {
    final client = HttpClient();
    try {
      final q = _request = await client.postUrl(Uri.parse('http://127.0.0.1:$port$path'));
      q.headers
        ..contentType = ContentType.json
        ..set('Authorization', 'Bearer $key');
      q.write(jsonEncode(body));
      final res = await q.close();
      if (res.statusCode != 200) {
        Log.add('$what respondeu ${res.statusCode}: ${await res.transform(const Utf8Decoder(allowMalformed: true)).join()}');
        throw AiError(failed);
      }
      return await read(res);
    } on IOException {
      if (_cancelled) throw const Cancelled();
      throw AiError('$failed Se acontecer de novo, feche outros aplicativos ou escolha um modelo mais leve.');
    } finally {
      _request = null;
      client.close(force: true);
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
    _open = null;
    if (p == null) return;
    p.kill(ProcessSignal.sigkill);
    await p.exitCode;
  }
}

/// O roteirista.
class TextEngine extends LocalServer {
  TextEngine() : super('Roteirista');

  Future<String> write({required Device device, required File model, required Directory work, required List<Map<String, String>> messages, void Function(String)? onText, int maxTokens = 2600, double temperature = 0.8}) async {
    _reset();
    await _start(device, model, work, const ['-c', '16384', '--reasoning-budget', '0']);
    return _post('/v1/chat/completions', {'messages': messages, 'stream': true, 'max_tokens': maxTokens, 'temperature': temperature, 'top_p': 0.95, 'repeat_penalty': 1.05, 'chat_template_kwargs': {'enable_thinking': false}}, (res) async {
      final out = StringBuffer();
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
    }, 'O roteirista parou de responder. Tente de novo.');
  }
}

/// As vozes: uma descrição vira uma amostra de voz, e a amostra fala todas as frases do personagem.
class VoiceEngine extends LocalServer {
  VoiceEngine() : super('Voz');

  Future<Wav> _speak(Map<String, dynamic> body) async {
    final data = await _post('/tts', {'raw_prompt': true, 'lang': 'portuguese', 'n_predict': 1500, ...body}, (res) => res.fold(BytesBuilder(copy: false), (b, x) => b..add(x)), 'Não consegui criar a voz. Tente de novo.');
    final w = Wav.read(data.takeBytes());
    if (w == null) throw const AiError('Não consegui criar a voz. Tente de novo.');
    return w;
  }

  /// Inventa uma voz a partir da descrição em inglês, dizendo [text].
  Future<Wav> design({required Device device, required Directory models, required Directory work, required AiModel model, required String voice, required String text, required int seed}) async {
    _reset();
    String m(ModelFile f) => '${models.path}${Platform.pathSeparator}${f.name}';
    await _start(device, File(m(model.files[0])), work, ['-c', '4096', '--mmproj', m(model.files[1])]);
    return _speak({'input': '<|voice|>$voice<|/voice|>$text', 'seed': seed});
  }

  /// Diz [text] com a voz da amostra. [said]: o que a amostra diz.
  Future<Wav> say({required Device device, required Directory models, required Directory work, required AiModel model, required File sample, required String said, required String text, required int seed}) async {
    _reset();
    String m(ModelFile f) => '${models.path}${Platform.pathSeparator}${f.name}';
    await _start(device, File(m(model.files[2])), work, ['-c', '4096', '--mmproj', m(model.files[3])]);
    return _speak({'input': text, 'seed': seed, 'speaker_ref_b64': base64Encode(await sample.readAsBytes()), if (said.isNotEmpty) 'speaker_ref_text': said});
  }
}

/// Uma fala tem o tamanho certo para o texto? Fora disso, a voz se perdeu: cortou, repetiu ou ficou muda.
bool plausible(Wav w, String text) {
  final letters = text.replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '').length, pace = letters / max(0.1, w.seconds);
  return !w.silent && (letters < 12 ? w.seconds < 4 : pace > 5 && pace < 26);
}
