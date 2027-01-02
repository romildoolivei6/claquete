import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/painting.dart' show FileImage;
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ai/downloader.dart';
import '../ai/engines.dart';
import '../ai/models.dart';
import '../ai/shots.dart';
import '../ai/sound.dart';
import '../ai/writer.dart';
import '../core/catalog.dart';
import '../core/util.dart';
import '../services/log.dart';
import '../services/native.dart';
import 'agenda.dart';
import 'database.dart';
import 'models.dart';

String _join(String a, String b) => '$a${Platform.pathSeparator}$b';

class Paths {
  Paths(this.docs, this.cache) {
    Directory(_join(docs, 'videos')).createSync(recursive: true);
    Directory(cache).createSync(recursive: true);
  }
  final String docs, cache;
  Directory folder(String video) => Directory(_join(_join(docs, 'videos'), video));
  String _in(String video, String name) => _join(folder(video).path, name);
  String video(String id) => _in(id, 'video.mp4');
  String cover(String id) => _in(id, 'capa.jpg');
  String scene(String id, int i) => _in(id, 'cena_${'${i + 1}'.padLeft(2, '0')}.mp4');
  String still(String id, int i) => _in(id, 'cena_${'${i + 1}'.padLeft(2, '0')}.jpg');
  String last(String id, int i) => _in(id, 'fim_${'${i + 1}'.padLeft(2, '0')}.png');

  /// O som da cena, e as falas dela com os tempos.
  String sound(String id, int i) => _in(id, 'som_${'${i + 1}'.padLeft(2, '0')}.wav');
  String cues(String id, int i) => _in(id, 'falas_${'${i + 1}'.padLeft(2, '0')}.json');
  String subtitles(String id) => _in(id, 'legenda.srt');

  /// Um plano pronto de uma cena que ainda não terminou: serve para continuar do mesmo ponto.
  String shot(String id, int i, int k) => _in(id, 'plano_${i + 1}_${k + 1}.mp4');

  /// O que foi preparado antes de filmar. O nome é o resumo do pedido: se nada mudou, é reaproveitado.
  String prepared(String key, String ext) => _join((Directory(_join(docs, 'preparo'))..createSync(recursive: true)).path, '$key.$ext');
  String _cast(String character, String name) => _join((Directory(_join(_join(docs, 'elenco'), character))..createSync(recursive: true)).path, name);
  String portrait(String character) => _cast(character, 'retrato.png');
  String voice(String character) => _cast(character, 'voz.wav');
  String voiceText(String character) => _cast(character, 'voz.txt');
  void dropCharacter(String character) {
    final d = Directory(_join(_join(docs, 'elenco'), character));
    if (d.existsSync()) d.deleteSync(recursive: true);
  }

  /// Cenas que ficaram prontas em uma pasta. A imagem da cena é gravada por último: se ela existe, a cena está inteira.
  List<int> done(String id, int count) => [for (var i = 0; i < count; i++) if (File(scene(id, i)).existsSync() && File(still(id, i)).existsSync()) i];

  /// Pasta vazia para um trabalho. Se a anterior ainda estiver em uso por outro programa, usa outra.
  Directory fresh(String name) {
    for (var n = 0; ; n++) {
      final d = Directory(_join(cache, n == 0 ? name : '$name-$n'));
      try {
        if (d.existsSync()) d.deleteSync(recursive: true);
        return d..createSync(recursive: true);
      } on FileSystemException {
        if (n == 5) rethrow;
      }
    }
  }

  /// Pasta que continua a mesma. O roteirista mora nela por alguns minutos, e o Windows não deixa apagar a pasta de um programa aberto.
  Directory lasting(String name) => Directory(_join(cache, name))..createSync(recursive: true);

  /// Apaga as pastas que não são de vídeo nenhum nem de uma criação que ainda dá para continuar.
  void sweep(Set<String> keep) {
    for (final d in Directory(_join(docs, 'videos')).listSync().whereType<Directory>()) {
      if (keep.contains(d.path.split(Platform.pathSeparator).last)) continue;
      try {
        d.deleteSync(recursive: true);
      } on FileSystemException {/* fica para a próxima abertura */}
    }
    final old = DateTime.now().subtract(const Duration(days: 60)), box = Directory(_join(docs, 'preparo'));
    if (!box.existsSync()) return;
    for (final f in box.listSync().whereType<File>()) {
      try {
        if (f.lastModifiedSync().isBefore(old)) f.deleteSync();
      } on FileSystemException {/* fica para a próxima abertura */}
    }
  }
}

class Boot {
  const Boot({required this.db, required this.paths, required this.settings, required this.device, required this.downloader, this.version = '2.0.0', this.modelsAway = ''});
  final AppDatabase db;
  final Paths paths;
  final Map<String, String> settings;
  final Device device;
  final Downloader downloader;
  final String version;

  /// Pasta dos modelos que não foi encontrada ao abrir, como um disco externo desligado.
  final String modelsAway;
}

final bootProvider = Provider<Boot>((ref) => throw UnimplementedError());
final dbProvider = Provider((ref) => ref.watch(bootProvider).db);

/// Uma cena pronta para filmar: duração em quadros, falas no tempo, o som delas e os planos.
class _Ready {
  const _Ready(this.frames, this.cues, this.sound, this.shots);
  final int frames;
  final List<Cue> cues;
  final Wav? sound;
  final List<Shot> shots;
}

class Revision extends Notifier<int> {
  void bump() => state++;

  @override
  int build() {
    final db = ref.watch(dbProvider)..onChange = () => state++;
    ref.onDispose(() => db.onChange = null);
    return 0;
  }
}

final revisionProvider = NotifierProvider<Revision, int>(Revision.new);
FutureProvider<T> _live<T>(Future<T> Function(AppDatabase db) read) => FutureProvider<T>((ref) {
      ref.watch(revisionProvider);
      return read(ref.watch(dbProvider));
    });
final videosProvider = _live((db) => db.videos());
final projectsProvider = _live((db) => db.projects());
final tasksProvider = _live((db) => db.tasks());
final plansProvider = _live((db) => db.plans());
final runsProvider = _live((db) => db.runs());
final seriesProvider = _live((db) => db.allSeries());
final castProvider = _live((db) => db.characters());
final messagesProvider = FutureProvider.family<List<ChatMessage>, String>((ref, id) {
  ref.watch(revisionProvider);
  return ref.watch(dbProvider).messages(id);
});

class SettingsNotifier extends Notifier<Map<String, String>> {
  @override
  Map<String, String> build() => ref.watch(bootProvider).settings;
  Future<void> set(String key, String value) async {
    state = {...state, key: value};
    await ref.read(dbProvider).setSetting(key, value);
  }
}

final settingsProvider = NotifierProvider<SettingsNotifier, Map<String, String>>(SettingsNotifier.new);

/// Conversa aberta. Nulo: vídeo novo, ainda sem nenhuma mensagem.
class OpenProject extends Notifier<String?> {
  @override
  String? build() => null;
  void open(String? id) => state = id;
}

final openProjectProvider = NotifierProvider<OpenProject, String?>(OpenProject.new);

enum Section { chat, series, calendar, videos, models, settings }

class SectionNotifier extends Notifier<Section> {
  @override
  Section build() => Section.chat;
  void open(Section s) => state = s;
}

final sectionProvider = NotifierProvider<SectionNotifier, Section>(SectionNotifier.new);

/// O que está acontecendo agora.
class Work {
  const Work({this.queue = const [], this.got = const {}, this.verifying = false, this.downloadError, this.composing, this.partial = '', this.generating, this.progress = const Progress(0, 'Preparando'), this.startedAt = 0, this.scene = 0, this.scenes = 0, this.testing, this.preview = 0, this.moving = false, this.speed = 0, this.rehearsing, this.writing = ''});
  final List<String> queue; // modelos sendo baixados, na ordem
  final Map<String, int> got; // bytes por arquivo
  final bool verifying;
  final String? downloadError;
  final String? composing; // conversa esperando o roteiro
  final String partial;
  final String? generating; // criação em andamento
  final Progress progress;
  final int startedAt;

  /// Cena atual, começando em 1, e quantas serão criadas.
  final int scene, scenes;

  /// Teste da placa em andamento: o que está sendo medido.
  final String? testing;

  /// Muda a cada prévia nova da imagem.
  final int preview;

  /// Mudando os modelos de pasta.
  final bool moving;

  /// Velocidade do download, em bytes por segundo.
  final double speed;

  /// Conversa em que as vozes e as imagens estão sendo preparadas, ou o personagem em criação.
  final String? rehearsing;

  /// O que o roteirista está fazendo em um roteiro longo.
  final String writing;
  bool get busy => generating != null || testing != null || moving || rehearsing != null;

  /// Não dá para começar nada que use os motores.
  bool get locked => busy || composing != null;
  bool get downloading => queue.isNotEmpty;
  Work copy({List<String>? queue, Map<String, int>? got, bool? verifying, String? Function()? downloadError, String? Function()? composing, String? partial, String? Function()? generating, Progress? progress, int? startedAt, int? scene, int? scenes, String? Function()? testing, int? preview, bool? moving, double? speed, String? Function()? rehearsing, String? writing}) => Work(
      queue: queue ?? this.queue, got: got ?? this.got, verifying: verifying ?? this.verifying, downloadError: downloadError == null ? this.downloadError : downloadError(), composing: composing == null ? this.composing : composing(),
      partial: partial ?? this.partial, generating: generating == null ? this.generating : generating(), progress: progress ?? this.progress, startedAt: startedAt ?? this.startedAt, scene: scene ?? this.scene, scenes: scenes ?? this.scenes,
      testing: testing == null ? this.testing : testing(), preview: preview ?? this.preview, moving: moving ?? this.moving, speed: speed ?? this.speed, rehearsing: rehearsing == null ? this.rehearsing : rehearsing(), writing: writing ?? this.writing);
}

const _monthlyShort = ['jan', 'fev', 'mar', 'abr', 'mai', 'jun', 'jul', 'ago', 'set', 'out', 'nov', 'dez'];

class Studio extends Notifier<Work> {
  final engine = VideoEngine(), text = TextEngine(), voice = VoiceEngine();
  late final montage = Montage(engine.runner);
  Timer? _clock;
  var _lastNotice = 0;

  @override
  Work build() {
    ref.onDispose(() {
      _clock?.cancel();
      engine.runner.cancel();
      text.stop();
      voice.stop();
    });
    return const Work();
  }

  Boot get _boot => ref.read(bootProvider);
  AppDatabase get db => _boot.db;
  Paths get paths => _boot.paths;
  Downloader get downloader => _boot.downloader;
  SettingsNotifier get _save => ref.read(settingsProvider.notifier);
  String? _setting(String key) => ref.read(settingsProvider)[key];

  // --- o computador ---
  /// O computador com a placa de vídeo e os núcleos escolhidos nas configurações.
  Device get device => _boot.device.using(gpu: gpu, threads: int.tryParse(_setting('threads') ?? ''));

  /// Placas que o motor consegue usar. Nulo: ainda procurando.
  List<Gpu>? get gpus => _setting('gpus') == null ? null : [for (final g in jsonDecode(_setting('gpus')!) as List) Gpu.fromJson((g as Map).cast<String, dynamic>())];

  /// Quantas vezes mais lento (ou mais rápido, se menor que 1) que o computador de referência, por opção.
  Map<String, double> get tested => _setting('tested') == null ? const {} : (jsonDecode(_setting('tested')!) as Map).map((k, v) => MapEntry(k as String, (v as num).toDouble()));

  /// Placas que criaram imagens diferentes do processador no teste: não são usadas no automático.
  List<String> get broken => (_setting('broken') ?? '').split(',').where((x) => x.isNotEmpty).toList();

  /// Onde calcular. Automático: o mais rápido no teste; sem teste, a placa dedicada com mais memória.
  Gpu? get gpu {
    final list = gpus ?? const <Gpu>[], mode = _setting('processing') ?? 'auto';
    if (mode == 'cpu' || list.isEmpty) return null;
    if (mode != 'auto') return list.where((g) => g.id == mode).firstOrNull;
    final times = tested;
    if (times.length > 1) {
      final best = (times.entries.toList()..sort((a, b) => a.value.compareTo(b.value))).first.key;
      return list.where((g) => g.id == best).firstOrNull;
    }
    return (list.where((g) => !g.integrated && !broken.contains(g.id) && g.vramMb >= 3500).toList()..sort((a, b) => b.vramMb - a.vramMb)).firstOrNull;
  }

  Future<void> refreshGpus() async {
    final list = await findGpus(_boot.device) ?? gpus ?? const <Gpu>[], found = jsonEncode([for (final g in list) g.toJson()]);
    if (!ref.mounted || found == _setting('gpus')) return;
    if (_setting('gpus') != null) {
      await _save.set('tested', '{}'); // mudou a placa: as medidas antigas não valem
      await _save.set('broken', '');
      await _save.set('checked', '');
      for (final g in list) {
        await _save.set('fast_${g.id}', '0');
      }
    }
    await _save.set('gpus', found);
  }

  /// O modelo em uso: o escolhido pela pessoa, ou o melhor entre os baixados.
  AiModel? active(ModelKind kind) {
    final chosen = modelById(_setting('model_${kind.name}')), d = device;
    if (chosen != null && chosen.kind == kind && downloader.ready(chosen)) return chosen;
    final ready = aiModels.where((m) => m.kind == kind && downloader.ready(m)).toList()..sort((a, b) => a.studio != b.studio ? (a.studio ? 1 : -1) : d.fit(a) == d.fit(b) ? b.quality - a.quality : d.fit(a).index - d.fit(b).index);
    return ready.firstOrNull;
  }

  // --- tempo ---
  String _speedKey(AiModel m, Grade g) => 'speed_${gpu?.name ?? 'CPU'}_${m.id}_${g.name}';

  /// O valor do meio das últimas três medidas: uma cena lenta, com o computador ocupado, não estraga a previsão.
  double? _measured(AiModel m, Grade g) {
    final list = [for (final v in (_setting(_speedKey(m, g)) ?? '').split(' ')) ?double.tryParse(v)]..sort();
    return list.isEmpty ? null : list[list.length ~/ 2];
  }

  Future<void> _learn(AiModel m, Grade g, double v) => _save.set(_speedKey(m, g), [v.toStringAsFixed(4), ...(_setting(_speedKey(m, g)) ?? '').split(' ').where((x) => x.isNotEmpty)].take(3).join(' '));
  double _speed(AiModel m, Grade g) => _measured(m, g) ?? tested[gpu?.id ?? 'CPU'] ?? (gpu == null ? (4 / device.threads).clamp(0.3, 1.6) : gpu!.integrated ? 0.3 : 0.03);

  /// O decodificador completo leva dezenas de minutos no processador; lá, e na prévia, vale o pequeno.
  bool _quick(Grade g) => gpu == null || g == Grade.draft;

  /// Sem escolha, sempre a melhor: um computador mais simples só demora mais.
  Grade gradeOf(Draft d) => d.grade ?? Grade.high;
  int _toCreate(Draft d) => d.scenes.length - d.kept.length;

  /// O modelo que filma. Nulo no modo fotográfico, que usa só as imagens paradas.
  AiModel? filmModel(Draft d) => d.motion == Motion.photo ? null : active(ModelKind.video);

  /// Os planos previstos de uma cena, antes de as vozes existirem.
  List<Shot> _expected(Draft d, int i, AiModel? film) {
    final lines = d.speech ? d.scenes[i].lines : const <Line>[];
    return planShots(d.sceneSeconds(i), placeLines([for (final l in lines) (l.who, l.text, speechSeconds(l.text))]), most: _longest(film), visible: [for (final c in d.visible(i)) c.key], perSpeaker: film?.joint != true);
  }

  double _longest(AiModel? film) => film == null ? 8 : film.joint ? 10 : 5;

  double _filmSeconds(AiModel m, Grade g, Draft d, Iterable<int> scenes) => scenes.fold(0.0, (n, i) => n + _expected(d, i, m).fold(0.0, (x, s) => x + referenceSeconds(m, g, d.shape, s.frames, quick: _quick(g)))) * _speed(m, g);
  double _stillSeconds(AiModel m, Draft d) {
    final (w, h) = d.shape.still;
    return referenceStill(m, w, h) * _speed(m, Grade.high);
  }

  /// Quanto falta de preparação: vozes, retratos e o primeiro quadro de cada plano.
  double _prepareSeconds(Draft d, Iterable<int> scenes, AiModel? film) {
    final image = active(ModelKind.image);
    var n = 0.0;
    if (image != null) n += _stillSeconds(image, d) * (scenes.fold(0, (x, i) => x + _stillsIn(d, _expected(d, i, film), film)) + d.cast.where((c) => !c.narrator && c.id.isNotEmpty && !File(paths.portrait(c.id)).existsSync()).length);
    if (d.speaks && film?.joint != true) n += scenes.fold(0.0, (x, i) => x + d.scenes[i].lines.fold(0.0, (y, l) => y + speechSeconds(l.text))) * 4 * (4 / device.threads).clamp(0.3, 1.6);
    return n;
  }

  /// O H3 recebe o elenco e uma imagem do lugar; os outros modelos começam cada plano de uma imagem.
  int _stillsIn(Draft d, List<Shot> shots, AiModel? film) => film?.joint == true ? 1 : shots.length;

  /// Previsão para este computador. Depois do primeiro vídeo, usa a velocidade medida nele.
  int estimateSeconds(Draft d) {
    final m = d.motion == Motion.photo ? null : active(ModelKind.video) ?? device.best(ModelKind.video), todo = [for (var i = 0; i < d.scenes.length; i++) if (!d.kept.containsKey(i)) i];
    return ((m == null ? todo.length * 6 : _filmSeconds(m, gradeOf(d), d, todo)) + _prepareSeconds(d, todo, m)).round() + 5;
  }

  bool calibrated(Draft d) {
    final m = active(ModelKind.video);
    return m != null && (_measured(m, gradeOf(d)) != null || tested[gpu?.id ?? 'CPU'] != null);
  }

  /// Quanto tempo leva um minuto de vídeo com este modelo aqui: caber na memória não quer dizer ser rápido.
  int minuteSeconds(AiModel m, {Shape shape = Shape.wide, Grade grade = Grade.high}) => (referenceSeconds(m, grade, shape, _longest(m).round() * fps, quick: _quick(grade)) * (60 / _longest(m)) * _speed(m, grade)).round();
  static String _long(int s) => s < 90 ? '$s s' : s < 5400 ? '${(s / 60).round()} min' : s < 129600 ? '${(s / 3600).toStringAsFixed(1).replaceAll('.', ',')} h' : '${(s / 86400).toStringAsFixed(1).replaceAll('.', ',')} dias';
  String slowNote(AiModel m) {
    final s = minuteSeconds(m), known = _measured(m, Grade.high) != null || tested[gpu?.id ?? 'CPU'] != null;
    return 'Um minuto de vídeo na melhor qualidade leva cerca de ${_long(s)}${known ? '' : ', pela minha estimativa'}.';
  }

  // --- avisos do sistema ---
  void _notify() {
    final w = state;
    int? percent;
    if (w.busy) {
      percent = (w.progress.fraction * 100).round();
    } else if (w.downloading) {
      final files = {for (final id in w.queue) for (final f in modelById(id)!.files) f.name: f}.values, total = files.fold(0, (n, f) => n + f.size);
      percent = total == 0 ? null : files.fold(0, (n, f) => n + (downloader.has(f) ? f.size : w.got[f.name] ?? 0)) * 100 ~/ total;
    } else if (w.composing == null) {
      _lastNotice = 0;
      unawaited(_quiet(Native.idle));
      return;
    }
    if (nowMs() - _lastNotice < 900) return;
    _lastNotice = nowMs();
    unawaited(_quiet(() => Native.working(percent)));
  }

  void _set(Work w) {
    if (!ref.mounted) return;
    state = w;
    _notify();
  }

  static Future<void> _quiet(Future<void> Function() f) async {
    try {
      await f();
    } catch (_) {/* o aviso é um extra: não impede o trabalho */}
  }

  // --- modelos ---
  /// Modelos que ficaram para baixar quando a pessoa pausou, a conexão caiu ou o aplicativo fechou.
  List<AiModel> get unfinished => [for (final id in (_setting('downloads') ?? '').split(',')) if (modelById(id) case final m? when !downloader.ready(m)) m];

  /// Baixa o que falta. A lista fica guardada: dá para pausar, fechar e continuar.
  Future<void> download(List<AiModel> models) async {
    final add = [for (final m in models) if (!state.queue.contains(m.id) && !downloader.ready(m)) m.id], settings = ref.read(settingsProvider.notifier);
    final running = state.downloading;
    _set(state.copy(queue: [...state.queue, ...add], downloadError: () => null));
    await settings.set('downloads', state.queue.join(','));
    if (running || state.queue.isEmpty) return;
    downloader.resume();
    String? problem;
    var mark = nowMs(), bytes = 0;
    try {
      while (state.queue.isNotEmpty) {
        final m = modelById(state.queue.first)!;
        for (final f in m.files) {
          if (downloader.has(f)) continue;
          var shown = 0, before = downloader.part(f).existsSync() ? downloader.part(f).lengthSync() : 0;
          await downloader.fetch(f, onBytes: (n) {
            bytes += max(0, n - before);
            before = n;
            if (n - shown < 400000 && n != f.size) return;
            shown = n;
            var speed = state.speed;
            if (nowMs() - mark > 4000) {
              final now = bytes * 1000 / (nowMs() - mark);
              speed = speed == 0 ? now : speed * 0.6 + now * 0.4;
              mark = nowMs();
              bytes = 0;
            }
            _set(state.copy(got: {...state.got, f.name: n}, verifying: false, speed: speed));
          }, onVerify: () => _set(state.copy(verifying: true)));
          _set(state.copy(verifying: false));
        }
        _set(state.copy(queue: state.queue.skip(1).toList()));
        await settings.set('downloads', state.queue.join(','));
        if (m.kind == ModelKind.text) await _attendWaiting();
      }
      unawaited(_quiet(() => Native.finished('Modelos prontos', 'Já dá para criar vídeos sem internet.')));
    } on Cancelled {
      /* pausado: a lista guardada permite continuar */
    } on AiError catch (e) {
      problem = e.message;
    } catch (e, s) {
      Log.error('Download', e, s);
      problem = 'O download parou. Toque em Continuar para tentar de novo.';
    } finally {
      // Aconteça o que acontecer, a fila é liberada: senão nenhum outro download começaria.
      if (ref.mounted) _set(state.copy(queue: [], verifying: false, speed: 0, downloadError: () => problem));
    }
    if (ref.mounted && problem == null && unfinished.isEmpty) unawaited(checkCard());
  }

  /// Desiste dos downloads que ficaram pela metade e libera o espaço.
  Future<void> discardDownloads() async {
    for (final m in unfinished) {
      for (final f in m.files) {
        if (downloader.part(f).existsSync()) downloader.part(f).deleteSync();
      }
    }
    await ref.read(settingsProvider.notifier).set('downloads', '');
    _set(state.copy(downloadError: () => null, got: {}));
  }

  /// Baixa o modelo que faltou para uma conversa.
  Future<void> downloadFor(ModelKind kind) async {
    final m = device.best(kind);
    if (m != null) await download([m]);
  }

  /// O roteirista chegou: atende as conversas que ficaram esperando por ele, antes de qualquer outra coisa.
  Future<void> _attendWaiting() async {
    for (final p in (await db.projects()).take(8)) {
      if (!ref.mounted || state.locked) return;
      final last = (await db.messages(p.id)).lastOrNull;
      if (last?.role == 'model' && last?.content == ModelKind.text.name) await retry(p.id);
    }
  }

  void pauseDownload() => downloader.pause();

  /// Troca a pasta dos modelos e leva os arquivos junto.
  Future<void> moveModels(String folder, {void Function(String)? onFile}) async {
    if (state.locked || state.downloading) throw const AiError('Espere o trabalho atual terminar.');
    _set(state.copy(moving: true, progress: const Progress(0, 'Copiando os arquivos'), startedAt: nowMs()));
    try {
      await text.stop();
      await downloader.moveTo(Directory(folder), onFile: onFile, commit: () => ref.read(settingsProvider.notifier).set('models_dir', folder));
    } finally {
      _set(state.copy(moving: false));
    }
  }

  Future<void> deleteModel(AiModel m) async {
    if (m.kind == ModelKind.text) await text.stop();
    downloader.delete(m);
    state = state.copy(got: {...state.got}..removeWhere((k, _) => m.files.any((f) => f.name == k && !downloader.has(f))));
  }

  // --- conversa ---
  /// Recebe o que a pessoa escreveu. [ready]: é um prompt pronto, sem passar pelo roteirista.
  Future<void> send(String message, {bool ready = false}) async {
    message = message.trim();
    if (message.isEmpty || state.composing != null) return;
    var id = ref.read(openProjectProvider);
    if (id == null) {
      id = await db.createProject(titleFrom(message));
      ref.read(openProjectProvider.notifier).open(id);
    }
    await db.clearErrors(id);
    await db.addMessage(id, 'user', message);
    await _answer(id, message, ready);
  }

  /// Tenta de novo a última mensagem. [ready]: usa o texto como está.
  Future<void> retry(String id, {bool ready = false}) async {
    final last = (await db.messages(id)).where((m) => m.role == 'user').lastOrNull;
    if (last == null || state.composing != null) return;
    await db.clearErrors(id);
    await _answer(id, last.content, ready);
  }

  Future<void> _answer(String id, String message, bool ready) async {
    final current = (await db.project(id))?.draft ?? const Draft(), has = current.ready, start = has ? current : await _defaults(current), r = understand(message, hasDraft: has, sceneSeconds: typicalScene);
    Future<void> say(String s, {Draft? draft}) async {
      if (draft != null) await db.saveDraft(id, draft);
      await db.addMessage(id, 'assistant', s, draft: draft);
    }

    if (refuses(message)) return say('Não crio vídeos com nudez ou sexo. Conte outra ideia e eu faço.');
    if (r.approved) {
      await generate(id, current);
      return;
    }
    if (r.onlySettings) return say('Mudei. Confira e toque em gerar.', draft: current.withFields(r.fields));
    final base = start.withFields({...r.fields, 'redo': null});
    if (ready) {
      final d = await _enlist(id, readScript(message, base.withFields({'title': has ? current.title : ''}))), lines = d.scenes.fold(0, (n, s) => n + s.lines.length);
      return say('Li seu roteiro: ${plural(d.scenes.length, 'cena', 'cenas')}${lines == 0 ? ', sem falas' : ' e ${plural(lines, 'fala', 'falas')}'}. Confira o elenco e toque em gerar.', draft: d);
    }
    final model = active(ModelKind.text);
    if (model == null) return db.addMessage(id, 'model', ModelKind.text.name);
    if (state.busy) return say('Estou criando um vídeo agora, e o computador não dá conta das duas coisas. Peça de novo quando ele terminar.');
    final length = int.tryParse(_setting('length') ?? '') ?? 0, wanted = has ? null : r.scenes ?? (length > 0 ? scenesFor(length, typicalScene) : isSource(message) ? scenesFor(max(60, message.length ~/ 12), typicalScene) : null);
    try {
      final d = await _enlist(id, await _compose(id, message, base, model, scenes: wanted, revise: has));
      await say(has ? 'Mudei o roteiro. O que achou?' : 'Pensei nisto. Quer mudar algo ou posso gerar o vídeo?', draft: d);
    } on Cancelled {
      await say('Parei de escrever.');
    } on AiError catch (e) {
      await db.addMessage(id, 'error', e.message);
    } catch (e, s) {
      Log.error('Roteiro', e, s);
      await db.addMessage(id, 'error', 'Não consegui escrever o roteiro. Tente de novo.');
    }
  }

  /// As escolhas do último vídeo valem para o próximo. Em uma série, valem as dela.
  Future<Draft> _defaults(Draft d) async {
    final series = await db.series(_setting('series') ?? '');
    return d.withFields({'series': series?.id ?? '', 'shape': series?.shape.name ?? _setting('last_shape'), 'style': series?.style ?? _setting('last_style') ?? '', 'seconds': int.tryParse(_setting('last_seconds') ?? '') ?? 5, 'speech': _setting('last_speech') != '0', 'subtitles': _setting('last_subtitles')});
  }

  Future<String> _bible(Draft d) async {
    final s = d.series.isEmpty ? null : await db.series(d.series);
    if (s == null) return '';
    final films = (await db.videos()).where((v) => v.params.series == s.id).toList().reversed;
    return seriesBible(s, await db.characters(s.id), [for (final v in films) (v.title, _short(v.params.scenes.map((x) => x.text).join(' '), 500))]);
  }

  static String _short(String s, int most) => s.length <= most ? s : '${s.substring(0, most)}...';

  /// Liga o elenco do roteiro ao elenco guardado. Quem já existe na série mantém o rosto e a voz; quem é novo entra nela.
  Future<Draft> _enlist(String project, Draft d) async {
    final owner = d.series.isEmpty ? project : d.series, known = await db.characters(owner), list = <Character>[];
    for (final c in d.cast) {
      final old = known.where((x) => x.key == c.key).firstOrNull;
      if (old != null) {
        final now = old.withFields({if (old.look.isEmpty) 'look': c.look, if (old.voice.isEmpty) 'voice': c.voice});
        if (now.look != old.look || now.voice != old.voice) await db.saveCharacter(now);
        list.add(now);
      } else {
        final now = c.withFields({'id': newId(), 'owner': owner, 'seed': Random().nextInt(1 << 30), 'created_at': nowMs() + list.length});
        await db.saveCharacter(now);
        list.add(now);
      }
    }
    return d.withCast(list);
  }

  Future<String> _ask(AiModel model, List<Map<String, String>> messages, {int maxTokens = 2600, double temperature = 0.8, String before = ''}) => text.write(device: _textDevice(model), model: downloader.file(model.main), work: paths.lasting('texto'), messages: messages, maxTokens: maxTokens, temperature: temperature, onText: (t) {
        final all = '$before$t';
        if (ref.mounted && ((all.length - state.partial.length).abs() > 12 || t.endsWith('\n'))) state = state.copy(partial: all);
      });

  Future<Draft> _compose(String id, String message, Draft base, AiModel model, {int? scenes, bool revise = false}) async {
    _set(state.copy(composing: () => id, partial: '', writing: ''));
    try {
      if (!revise && (scenes ?? 3) > atOnce) return await _composeLong(message, base, model, scenes!.clamp(1, maxScenes));
      if (revise && base.scenes.length > atOnce) return await _reviseLong(message, base, model);
      final bible = await _bible(base);
      for (var attempt = 0; attempt < 2; attempt++) {
        final out = await _ask(model, ideaMessages(message, scenes: scenes, style: styleOf(base.style).name, current: revise ? base : null, speech: base.speech, bible: bible));
        final d = parsePlan(out, base);
        if (d != null && !refuses(formatPlan(d))) return revise ? keepOthers(base, d, message) : d;
      }
      throw const AiError('O roteiro não saiu direito desta vez. Tente de novo ou conte a ideia com mais detalhes.');
    } finally {
      _set(state.copy(composing: () => null, partial: '', writing: ''));
    }
  }

  /// Um episódio: primeiro o plano da história, depois a lista de cenas e, por fim, as cenas em blocos.
  Future<Draft> _composeLong(String message, Draft base, AiModel model, int count) async {
    final parts = partsFor(count), style = styleOf(base.style).name;
    _set(state.copy(writing: 'Planejando a história'));
    ({String title, List<Character> cast, List<String> parts})? plan;
    for (var attempt = 0; attempt < 3 && plan == null; attempt++) {
      plan = parseOutline(await _ask(model, outlineMessages(message, parts: parts, scenes: count, style: style, speech: base.speech, bible: await _bible(base)), maxTokens: 1600));
    }
    if (plan == null) throw const AiError('O roteiro não saiu direito desta vez. Tente de novo ou conte a ideia com mais detalhes.');
    final known = base.series.isEmpty ? const <Character>[] : await db.characters(base.series), cast = [for (final c in plan.cast) known.where((x) => x.key == c.key).firstOrNull ?? c];
    final outline = ['Título: ${plan.title}', ...cast.map(formatCharacter), for (final (i, p) in plan.parts.indexed) 'Parte ${i + 1}: $p'].join('\n'), steps = <String>[];
    for (var k = 0; k < plan.parts.length; k++) {
      _set(state.copy(writing: plan.parts.length == 1 ? 'Dividindo a história em cenas' : 'Dividindo a parte ${k + 1} de ${plan.parts.length} em cenas'));
      final want = (count - steps.length) ~/ (plan.parts.length - k);
      var list = const <String>[];
      for (var attempt = 0; attempt < 2 && list.length < want * 0.6; attempt++) {
        list = parseSteps(await _ask(model, stepsMessages(outline, k + 1, want, before: steps), maxTokens: 120 + want * 60, temperature: 0.7)).take(want).toList();
      }
      steps.addAll(list);
    }
    if (steps.isEmpty) throw const AiError('O roteiro não saiu direito desta vez. Tente de novo ou conte a ideia com mais detalhes.');
    final scenes = <Scene>[], done = StringBuffer('Título: ${plan.title}\n');
    while (scenes.length < steps.length) {
      final first = scenes.length, n = min(blockSize, steps.length - first);
      _set(state.copy(writing: n == 1 ? 'Escrevendo a cena ${first + 1} de ${steps.length}' : 'Escrevendo as cenas ${first + 1} a ${first + n} de ${steps.length}'));
      var block = const <Scene>[];
      for (var attempt = 0; attempt < 2 && block.length < n; attempt++) {
        final got = parseScenes(await _ask(model, blockMessages(outline, steps, first, n, style: style, last: scenes.isEmpty ? '' : formatScene(first - 1, scenes.last), speech: base.speech), maxTokens: n * 420, before: '$done'));
        if (got.length > block.length) block = got.take(n).toList();
      }
      // O que o roteirista pulou entra só com a descrição do plano, para a história não ficar com buraco.
      for (var i = 0; i < n; i++) {
        final s = i < block.length ? block[i] : Scene(steps[first + i]);
        scenes.add(s);
        done.writeln(formatScene(first + i, s));
      }
    }
    final d = base.withFields({'title': plan.title.isEmpty ? titleFrom(message) : _short(plan.title, 70)}).withScenes(scenes).withCast(fullCast(cast, scenes));
    if (refuses(formatPlan(d))) throw const AiError('Não crio vídeos com nudez ou sexo. Conte outra ideia e eu faço.');
    return d;
  }

  /// Em um roteiro longo, só as cenas citadas são reescritas: o roteirista não guarda o episódio inteiro de uma vez.
  Future<Draft> _reviseLong(String message, Draft base, AiModel model) async {
    final cited = (scenesCited(message).where((i) => i < base.scenes.length).toList()..sort()).take(6).toList();
    if (cited.isEmpty) throw const AiError('Este roteiro é longo. Diga o número da cena que você quer mudar, como "na cena 12, ela descobre a carta", ou toque no lápis ao lado da cena.');
    final scenes = [...base.scenes];
    for (final i in cited) {
      _set(state.copy(writing: 'Reescrevendo a cena ${i + 1}'));
      final around = [for (var k = max(0, i - 2); k < min(scenes.length, i + 3); k++) 'Cena ${k + 1}: ${scenes[k].text}'].join('\n');
      final got = parseScenes(await _ask(model, blockMessages(['Título: ${base.title}', ...base.cast.map(formatCharacter), around, 'A cena ${i + 1} está assim:\n${formatScene(i, scenes[i])}', 'Mudança pedida: $message'].join('\n'), [for (final s in scenes) s.text], i, 1, style: styleOf(base.style).name, speech: base.speech), maxTokens: 600));
      if (got.isNotEmpty) scenes[i] = got.first;
    }
    final d = base.withScenes(scenes);
    return d.withCast(fullCast(base.cast, scenes));
  }

  /// O roteirista vai para a placa só se couber inteiro nela.
  Device _textDevice(AiModel m) => gpu != null && m.gpuMb <= gpu!.vramMb ? device : _boot.device.using(threads: device.threads);

  void cancelCompose() => text.cancel();
  Future<void> editDraft(String id, Map<String, dynamic> changes) async {
    for (final k in ['shape', 'style', 'seconds', 'speech', 'subtitles']) {
      if (changes[k] != null) await _save.set('last_$k', changes[k] is bool ? (changes[k] == true ? '1' : '0') : '${changes[k]}');
    }
    await db.updateLastDraft(id, ((await db.project(id))?.draft ?? const Draft()).withFields(changes));
  }

  Future<void> editScenes(String id, List<Scene> scenes) async {
    final d = ((await db.project(id))?.draft ?? const Draft()).withScenes(scenes), cast = fullCast(d.cast, scenes);
    await db.updateLastDraft(id, cast.length == d.cast.length ? d : await _enlist(id, d.withCast(cast)));
  }

  // --- criação do vídeo ---
  var _stopped = false;
  bool _fast(Gpu? g) => g != null && _setting('fast_${g.id}') == '1';
  File get previewFile => File(_join(paths.cache, 'previa.webp'));

  /// O modelo que falta para este vídeo. O H3 cria a própria voz, mas precisa de uma amostra dela.
  ModelKind? _lacking(Draft d, AiModel? film) {
    if (d.motion == Motion.photo ? active(ModelKind.image) == null : film == null) return d.motion == Motion.photo ? ModelKind.image : ModelKind.video;
    return d.speaks && active(ModelKind.voice) == null ? ModelKind.voice : null;
  }

  /// Cria o vídeo e devolve o resultado. Nulo se não deu certo; o motivo fica na tarefa.
  Future<Film?> generate(String id, Draft d) async {
    if (!d.ready) return null;
    if (refuses('${formatPlan(d)}\n${d.scenes.map((s) => s.prompt).join('\n')}')) {
      await db.addMessage(id, 'assistant', 'Não crio vídeos com nudez ou sexo. Mude essa parte do roteiro e eu faço.');
      return null;
    }
    final model = filmModel(d), lacks = _toCreate(d) == 0 ? null : _lacking(d, model);
    if (lacks != null) {
      await db.clearErrors(id);
      await db.addMessage(id, 'model', lacks.name);
      return null;
    }
    if (state.busy) {
      await db.addMessage(id, 'assistant', 'Estou ocupado com outro trabalho. Faço um de cada vez: este pode ir em seguida.');
      return null;
    }
    var task = GenTask(id: newId(), projectId: id, status: 'generating', request: d.withFields({'seed': d.seed ?? Random().nextInt(1 << 31), 'grade': gradeOf(d).name, 'notes': const <String>[]}), createdAt: nowMs());
    _stopped = false;
    engine.runner.reset();
    _spent = 0;
    _set(state.copy(generating: () => task.id, progress: const Progress(0, 'Preparando'), startedAt: nowMs(), scene: 0, scenes: max(1, _toCreate(d)), preview: 0));
    await db.saveTask(task);
    await db.addMessage(id, 'task', '', taskId: task.id);
    try {
      final v = await _create(task, model, onDraft: (now) async {
        // O pedido fica guardado como foi feito, com as versões em inglês, para continuar do mesmo ponto se algo parar.
        task = GenTask(id: task.id, projectId: id, status: 'generating', request: now, createdAt: task.createdAt);
        await db.saveTask(task);
      });
      await db.insertVideo(v);
      await db.updateTask(task.id, 'completed');
      await _dropPartial(d.redo?['video'] as String?);
      unawaited(_quiet(() => Native.finished(v.title, 'Seu vídeo está pronto.')));
      return v;
    } on Cancelled {
      await _fail(task, 'cancelled', '');
    } on AiError catch (e) {
      await _fail(task, 'failed', e.message);
      unawaited(_quiet(() => Native.finished('O vídeo não ficou pronto', e.message)));
    } catch (e, s) {
      Log.error('Criação', e, s);
      await _fail(task, 'failed', e is FileSystemException ? 'Não consegui gravar o vídeo. Verifique o espaço livre.' : 'O motor de vídeo não abriu neste computador.');
    } finally {
      _set(state.copy(generating: () => null));
    }
    return null;
  }

  /// As cenas que ficaram prontas continuam guardadas, para a pessoa continuar de onde parou.
  Future<void> _fail(GenTask t, String status, String error) async {
    final d = paths.folder(t.id);
    if (d.existsSync() && paths.done(t.id, t.request.scenes.length).isEmpty && !_hasShots(t.id)) d.deleteSync(recursive: true);
    await db.updateTask(t.id, status, error);
  }

  /// A continuação deu certo: as sobras da tentativa anterior não servem mais.
  Future<void> _dropPartial(String? id) async {
    if (id == null || (await db.videos()).any((v) => v.id == id)) return;
    final d = paths.folder(id);
    if (d.existsSync()) await _quiet(() async => d.deleteSync(recursive: true));
  }

  bool _hasShots(String id) => paths.folder(id).existsSync() && paths.folder(id).listSync().any((f) => f.path.split(Platform.pathSeparator).last.startsWith('plano_'));

  /// Cenas já prontas de uma criação que parou no meio.
  List<int> finishedScenes(GenTask t) => paths.done(t.id, t.request.scenes.length);

  /// Continua uma criação que parou: só as cenas que faltam são criadas.
  Future<Film?> resume(GenTask t) {
    final done = finishedScenes(t);
    return generate(t.projectId, t.request.withFields({'redo': done.isEmpty && !_hasShots(t.id) ? null : {'video': t.id, 'map': {for (final i in done) '$i': i}, 'shots': true}}));
  }

  /// Um episódio pode levar dias. Se o computador reiniciou no meio, continua sozinho, desde que a última tentativa tenha avançado.
  Future<void> resumeInterrupted() async {
    if (!ref.mounted || _setting('auto_resume') == '0' || state.locked || state.downloading) return;
    final t = (await db.tasks()).firstOrNull;
    if (t == null || t.status != 'failed' || t.error != AppDatabase.closedMidway || await db.project(t.projectId) == null) return;
    if ((await db.runs()).any((r) => r.projectId == t.projectId && r.status == 'retry')) return; // o calendário cuida
    final kept = t.request.kept.length, now = finishedScenes(t).length;
    if (now <= kept && !_hasShots(t.id)) return;
    await db.addMessage(t.projectId, 'assistant', 'O Claquete fechou no meio da criação de "${t.request.title}". Continuei de onde parou.');
    unawaited(resume(t));
  }

  /// Monta um vídeo só com as cenas que ficaram prontas.
  Future<Film?> joinFinished(GenTask t) {
    final done = finishedScenes(t);
    return generate(t.projectId, t.request.withScenes([for (final i in done) t.request.scenes[i]]).withFields({'redo': {'video': t.id, 'map': {for (final (n, i) in done.indexed) '$n': i}}}));
  }

  // O andamento de um vídeo soma etapas de custos bem diferentes: cada uma avança a sua parte.
  var _spent = 0.0, _whole = 1.0;
  void _step(double cost, Progress p, {int? scene}) => _set(state.copy(progress: Progress(((_spent + cost * p.fraction) / _whole).clamp(0, 0.99), p.label), scene: scene));
  void _paid(double cost) => _spent += cost;
  void _checkStop() {
    if (_stopped) throw const Cancelled();
  }

  /// O elenco como está guardado agora: a pessoa pode ter mudado um rosto depois do roteiro.
  Future<List<Character>> _castNow(Draft d) async {
    final all = {for (final c in await db.characters()) c.id: c};
    return [for (final c in d.cast) all[c.id] ?? c];
  }

  /// Passa o elenco para o inglês, que os modelos de imagem e de voz entendem melhor. Sem o roteirista, vai em português.
  Future<Character> _describe(Character c) async {
    final writer = active(ModelKind.text);
    if (writer == null || (c.look.isEmpty || c.lookPrompt.isNotEmpty) && (c.voice.isEmpty || c.voicePrompt.isNotEmpty)) return c;
    final out = await text.write(device: _textDevice(writer), model: downloader.file(writer.main), work: paths.lasting('texto'), maxTokens: 220, temperature: 0.3, messages: characterMessages(c)), r = parseCharacter(out);
    _checkStop();
    final now = c.withFields({if (c.lookPrompt.isEmpty && r.$1.length > 10 && !refuses(r.$1)) 'look_prompt': r.$1, if (c.voicePrompt.isEmpty && r.$2.length > 10) 'voice_prompt': r.$2});
    if (c.id.isNotEmpty) await db.saveCharacter(now);
    return now;
  }

  /// A voz de um personagem: criada uma vez e usada em todas as falas dele.
  Future<void> _voiceOf(Character c, AiModel m) async {
    final file = File(paths.voice(c.id));
    if (file.existsSync()) return;
    final said = c.narrator ? 'Esta é uma história que pouca gente conhece. Ela começa em uma noite comum, e termina de um jeito que ninguém esperava.' : 'Eu lembro muito bem daquele dia. Ninguém quis acreditar em mim, mas eu vou contar tudo o que aconteceu, do começo ao fim.';
    Wav? best;
    for (var i = 0; i < 3; i++) {
      final w = await voice.design(device: _quietDevice, models: downloader.dir, work: paths.lasting('voz'), model: m, voice: voicePrompt(c), text: said, seed: (c.seed + i) & 0x7fffffff);
      _checkStop();
      if (best == null || plausible(w, said)) best = w;
      if (plausible(w, said)) break;
    }
    await file.writeAsBytes(best!.cleaned().bytes());
    await File(paths.voiceText(c.id)).writeAsString(said);
  }

  /// As vozes são leves e ficam no processador, que dá sempre o mesmo resultado.
  Device get _quietDevice => _boot.device.using(threads: device.threads);

  static String _stamp(List<Object?> parts) => sha256.convert(utf8.encode(parts.join('\u0001'))).toString().substring(0, 32);

  /// O arquivo de uma fala. Muda de nome se o texto, a voz ou o personagem mudarem.
  File _lineFile(Character c, Line l) => File(paths.prepared('fala_${_stamp([c.id, c.seed, c.voice, _edited(paths.voice(c.id)), l.text])}', 'wav'));
  static int _edited(String path) => File(path).existsSync() ? File(path).lastModifiedSync().millisecondsSinceEpoch : 0;

  Future<Wav> _sayLine(Character c, Line l, AiModel m) async {
    final file = _lineFile(c, l);
    if (file.existsSync()) {
      if (Wav.read(await file.readAsBytes()) case final w?) return w;
    }
    final words = spoken(l.text), sample = File(paths.voice(c.id)), said = File(paths.voiceText(c.id));
    Wav? best;
    for (var i = 0; i < 3; i++) {
      final w = await voice.say(device: _quietDevice, models: downloader.dir, work: paths.lasting('voz'), model: m, sample: sample, said: said.existsSync() ? await said.readAsString() : '', text: words, seed: (c.seed + 101 * i) & 0x7fffffff), good = plausible(w, words);
      _checkStop();
      if (best == null || good) best = w;
      if (good) break;
      Log.add('A fala "${_short(l.text, 40)}" saiu com ${w.seconds.toStringAsFixed(1)} s; tentando de novo.');
    }
    final clean = best!.cleaned();
    await file.writeAsBytes(clean.bytes());
    return clean;
  }

  Future<void> _portraitOf(Character c, String style, AiModel m, void Function(Progress) onProgress) async {
    final file = File(paths.portrait(c.id));
    if (file.existsSync()) return;
    await engine.still(device: device, models: downloader.dir, work: paths.lasting('imagem'), model: m, to: file, prompt: portraitPrompt(c, style), width: 768, height: 1024, seed: c.seed, label: 'Criando o rosto de ${c.name}', onProgress: onProgress);
  }

  /// Tudo o que uma cena precisa antes de ser filmada.
  Future<_Ready> _readyScene(Draft d, int i, AiModel? film, {required void Function(Progress) onVoice}) async {
    final s = d.scenes[i], lines = d.speech ? s.lines : const <Line>[], voices = active(ModelKind.voice), own = film?.joint == true, cues = <Cue>[], sounds = <Wav>[];
    if (lines.isNotEmpty && !own) {
      for (final (k, l) in lines.indexed) {
        onVoice(Progress(k / lines.length, 'Gravando a voz de ${l.who}'));
        sounds.add(await _sayLine(d.member(l.who)!, l, voices!));
      }
    }
    cues.addAll(placeLines([for (final (k, l) in lines.indexed) (l.who, l.text, own ? speechSeconds(l.text) : sounds[k].seconds)]));
    final seconds = max(d.seconds.toDouble(), cues.isEmpty ? 0.0 : cues.last.end + leadOut), frames = (seconds * fps).ceil();
    return _Ready(frames, cues, sounds.isEmpty ? null : mixCues([for (final (k, c) in cues.indexed) (c, sounds[k])], frames / fps), planShots(frames / fps, cues, most: _longest(film), visible: [for (final c in d.visible(i)) c.key], perSpeaker: !own));
  }

  /// O primeiro quadro de um plano. As referências são o elenco que aparece e, a partir do segundo plano, a imagem do lugar.
  Future<File> _stillOf(Draft d, int i, int k, Shot shot, AiModel m, {File? place, required void Function(Progress) onProgress}) async {
    final (w, h) = d.shape.still;
    final all = [for (final c in d.visible(i)) if (File(paths.portrait(c.id)).existsSync()) c];
    // Em um plano de perto, só entra quem está nele: assim o modelo não mistura os rostos.
    final cast = (shot.close.isEmpty ? all : all.where((c) => c.key == shot.close).toList()).take(3).toList(), s = d.scenes[i], prompt = stillPrompt(s, shot, d.style, cast: cast, place: place != null);
    final file = File(paths.prepared('quadro_${_stamp([prompt, w, h, d.seed, s.take, i, k, m.id, for (final c in cast) _edited(paths.portrait(c.id)), if (place != null) _edited(place.path)])}', 'png'));
    if (!file.existsSync()) await engine.still(device: device, models: downloader.dir, work: paths.lasting('imagem'), model: m, to: file, prompt: prompt, width: w, height: h, seed: ((d.seed ?? 1) + i * 131 + k * 17 + s.take * 7919) & 0x7fffffff, refs: [for (final c in cast) File(paths.portrait(c.id)), ?place], label: 'Criando a imagem da cena ${i + 1}', onProgress: onProgress);
    return file;
  }

  /// Traduz as cenas e o elenco, e cria vozes e rostos. Serve ao ensaio e à filmagem.
  Future<Draft> _prepareCast(Draft d, List<int> todo, AiModel? film, {Future<void> Function(Draft)? onDraft}) async {
    final writer = active(ModelKind.text), image = active(ModelKind.image), voices = active(ModelKind.voice);
    if (writer != null && todo.any((i) => d.scenes[i].prompt.isEmpty)) {
      final scenes = [...d.scenes];
      for (final i in todo) {
        if (scenes[i].prompt.isNotEmpty) continue;
        _set(state.copy(progress: const Progress(0, 'Preparando as cenas')));
        final before = [for (final s in scenes.take(i)) if (s.prompt.isNotEmpty) s.prompt];
        final english = await text.write(device: _textDevice(writer), model: downloader.file(writer.main), work: paths.lasting('texto'), maxTokens: 260, temperature: 0.4, messages: translateMessages(scenes[i].text, styleOf(d.style).tags, story: scenes.length > 1 ? _short([for (var k = max(0, i - 4); k < min(scenes.length, i + 5); k++) scenes[k].text].join('\n'), 3000) : '', before: before.length > 3 ? [before.first, ...before.skip(before.length - 2)] : before));
        _checkStop();
        final clean = english.replaceAll(RegExp(r'\s+'), ' ').replaceAll(RegExp(r'^["*\s]+|["*\s]+$'), '');
        if (clean.length > 30 && !refuses(clean)) scenes[i] = Scene(scenes[i].text, clean.length > 900 ? clean.substring(0, 900) : clean, scenes[i].lines, scenes[i].take);
      }
      d = d.withScenes(scenes);
    }
    final used = {for (final i in todo) ...[for (final c in d.visible(i)) c.key, if (d.speech) for (final l in d.scenes[i].lines) nameKey(l.who)]}, cast = [...await _castNow(d)];
    for (final (n, c) in cast.indexed) {
      if (!used.contains(c.key) || c.id.isEmpty) continue;
      _set(state.copy(progress: const Progress(0, 'Preparando o elenco')));
      cast[n] = await _describe(c);
    }
    d = d.withCast(cast);
    await onDraft?.call(d);
    await text.stop(); // a memória fica toda para as vozes, as imagens e o vídeo
    if (d.speaks && voices != null) {
      final talking = {for (final i in todo) for (final l in d.scenes[i].lines) nameKey(l.who)};
      for (final c in cast) {
        if (c.id.isEmpty || !talking.contains(c.key)) continue;
        if (!File(paths.voice(c.id)).existsSync()) _set(state.copy(progress: Progress(state.progress.fraction, 'Criando a voz de ${c.name}')));
        await _voiceOf(c, voices);
      }
    }
    if (image != null) {
      final cost = _stillSeconds(image, d), faces = {for (final i in todo) for (final c in d.visible(i)) c.key};
      for (final c in cast) {
        if (c.id.isEmpty || !faces.contains(c.key) || File(paths.portrait(c.id)).existsSync()) continue;
        await voice.stop();
        await _portraitOf(c, d.style, image, (p) => _step(cost, p));
        _paid(cost);
      }
    }
    return d;
  }

  /// O ensaio: cria as vozes e as imagens de cada cena, para a pessoa aprovar antes de gastar horas filmando. Nada se perde: a filmagem usa o mesmo material.
  Future<void> rehearse(String id, Draft d) async {
    if (state.locked || !d.ready) return;
    final film = filmModel(d), image = active(ModelKind.image), voices = active(ModelKind.voice), todo = [for (var i = 0; i < d.scenes.length; i++) i];
    if (d.seed == null) {
      d = d.withFields({'seed': Random().nextInt(1 << 30)});
      await db.updateLastDraft(id, d);
    }
    _stopped = false;
    _spent = 0;
    _whole = max(1, _prepareSeconds(d, todo, null));
    engine.runner.reset();
    _set(state.copy(rehearsing: () => id, progress: const Progress(0, 'Preparando'), startedAt: nowMs(), scene: 0, scenes: todo.length));
    String? problem;
    try {
      d = await _prepareCast(d, todo, film, onDraft: (now) async => db.updateLastDraft(id, now));
      if (d.speaks && voices != null) {
        for (final i in todo) {
          for (final l in d.scenes[i].lines) {
            final cost = speechSeconds(l.text) * 4;
            _step(cost, Progress(0, 'Gravando a voz de ${l.who}'), scene: i + 1);
            await _sayLine(d.member(l.who)!, l, voices);
            _paid(cost);
          }
        }
        await voice.stop();
      }
      if (image != null) {
        for (final i in todo) {
          final cost = _stillSeconds(image, d);
          await _stillOf(d, i, 0, _opening(d, i, film), image, onProgress: (p) => _step(cost, p, scene: i + 1));
          _paid(cost);
          ref.read(revisionProvider.notifier).bump();
        }
      }
      unawaited(_quiet(() => Native.finished(d.title, 'O ensaio está pronto. Veja as imagens e ouça as vozes.')));
    } on Cancelled {
      /* o que ficou pronto continua guardado */
    } on AiError catch (e) {
      problem = e.message;
    } catch (e, s) {
      Log.error('Ensaio', e, s);
      problem = 'O ensaio parou. Tente de novo: o que ficou pronto está guardado.';
    } finally {
      await voice.stop();
      _set(state.copy(rehearsing: () => null));
      if (ref.mounted) ref.read(revisionProvider.notifier).bump();
    }
    if (problem != null) await db.addMessage(id, 'error', problem);
  }

  /// O primeiro plano de uma cena, igual no ensaio e na filmagem: o pedido da imagem só depende de quem aparece.
  Shot _opening(Draft d, int i, AiModel? film) => _expected(d, i, film).first;

  /// A imagem do ensaio de uma cena, se já existe.
  File? rehearsed(Draft d, int i) {
    final image = active(ModelKind.image);
    if (image == null || d.seed == null || i >= d.scenes.length) return null;
    final (w, h) = d.shape.still;
    final shot = _opening(d, i, filmModel(d)), all = [for (final c in d.visible(i)) if (File(paths.portrait(c.id)).existsSync()) c], cast = (shot.close.isEmpty ? all : all.where((c) => c.key == shot.close).toList()).take(3).toList();
    final f = File(paths.prepared('quadro_${_stamp([stillPrompt(d.scenes[i], shot, d.style, cast: cast), w, h, d.seed, d.scenes[i].take, i, 0, image.id, for (final c in cast) _edited(paths.portrait(c.id))])}', 'png'));
    return f.existsSync() ? f : null;
  }

  /// A gravação de uma fala, se já existe.
  File? recorded(Draft d, Line l) {
    final c = d.member(l.who);
    if (c == null || c.id.isEmpty) return null;
    final f = _lineFile(c, l);
    return f.existsSync() ? f : null;
  }

  Future<Film> _create(GenTask task, AiModel? model, {required Future<void> Function(Draft) onDraft}) async {
    var d = task.request;
    final grade = d.grade!, where = device, id = task.id, work = paths.fresh('video'), from = d.redo?['video'] as String?, kept = d.kept, image = active(ModelKind.image), photo = d.motion == Motion.photo;
    paths.folder(id).createSync(recursive: true);
    final todo = [for (var i = 0; i < d.scenes.length; i++) if (!kept.containsKey(i)) i], notes = <String>[], frames = List.filled(d.scenes.length, 0), cues = List.generate(d.scenes.length, (_) => const <Cue>[]);
    if (d.image.isNotEmpty && todo.contains(0) && !File(d.image).existsSync()) throw const AiError('A foto escolhida não está mais na pasta. Escolha outra ou tire a foto do vídeo.');
    if (d.music.isNotEmpty && !File(d.music).existsSync()) throw const AiError('A música escolhida não está mais na pasta. Escolha outra ou tire a trilha do vídeo.');
    final (w, h) = model?.joint == true ? grade.jointSize(d.shape) : grade.size(d.shape);
    var size = grade.output(d.shape);
    if (from != null) {
      if (!paths.folder(from).existsSync()) throw const AiError('O vídeo original foi apagado, então não dá para aproveitar as cenas dele.');
      for (final MapEntry(key: i, value: old) in kept.entries) {
        if (!File(paths.scene(from, old)).existsSync()) throw const AiError('Uma cena do vídeo original foi apagada, então não dá para aproveitar o resto.');
        for (final path in [paths.scene, paths.last, paths.still, paths.sound, paths.cues]) {
          if (File(path(from, old)).existsSync()) await File(path(from, old)).copy(path(id, i));
        }
      }
      // Os planos de uma cena que parou no meio também valem, se o pedido é o mesmo.
      if (d.redo?['shots'] == true) {
        for (final f in paths.folder(from).listSync().whereType<File>()) {
          final name = f.path.split(Platform.pathSeparator).last;
          if (name.startsWith('plano_')) await f.copy(_join(paths.folder(id).path, name));
        }
      }
      // Todas as cenas precisam ter o mesmo tamanho para virarem um vídeo só.
      for (final (n, i) in kept.keys.indexed) {
        final old = File(paths.cues(id, i)).existsSync() ? jsonDecode(await File(paths.cues(id, i)).readAsString()) as Map : null;
        if (n > 0 && old != null) {
          frames[i] = old['frames'] as int;
        } else {
          final look = await montage.look(where, File(paths.scene(id, i)), work);
          if (n == 0 && look.width > 0) size = (look.width, look.height);
          frames[i] = look.frames;
        }
        if (old != null) cues[i] = [for (final c in old['cues'] as List) Cue.fromJson((c as Map).cast<String, dynamic>())];
      }
    }
    final film = model == null || todo.isEmpty ? todo.length * 6.0 : _filmSeconds(model, grade, d, todo);
    _whole = max(1, film + _prepareSeconds(d, todo, model));
    d = await _prepareCast(d, todo, model, onDraft: (now) async {
      if (from == null) await _keepPrompts(task.projectId, now);
      await onDraft(now);
    });
    // Primeiro todas as vozes: elas dizem quanto dura cada cena, e o motor delas sai da memória antes de filmar.
    final ready = <int, _Ready>{};
    for (final (n, i) in todo.indexed) {
      final cost = d.speaks && model?.joint != true ? d.scenes[i].lines.fold(0.0, (x, l) => x + speechSeconds(l.text)) * 4 : 0.0;
      ready[i] = await _readyScene(d, i, model, onVoice: (p) => _step(cost, p, scene: n + 1));
      _paid(cost);
    }
    await voice.stop();
    final started = nowMs();
    for (final (n, i) in todo.indexed) {
      _set(state.copy(scene: n + 1, scenes: todo.length));
      final scene = ready[i]!, made = <File>[], sounds = <File>[];
      File? place, last;
      String? trouble;
      for (final (k, shot) in scene.shots.indexed) {
        final to = File(paths.shot(id, i, k)), sound = File('${to.path}.wav'), cost = model == null ? 6.0 : referenceSeconds(model, grade, d.shape, shot.frames, quick: _quick(grade)) * _speed(model, grade);
        final many = scene.shots.length > 1 ? ', plano ${k + 1} de ${scene.shots.length}' : '';
        // O primeiro quadro: a foto da pessoa, a imagem criada com o elenco ou o fim do plano anterior.
        File? first;
        final opening = i == 0 && k == 0 && d.image.isNotEmpty, linked = k == 0 && i > 0 && d.linked && File(paths.last(id, i - 1)).existsSync();
        if (opening) {
          first = File(_join(work.path, 'foto.png'));
          // Um nome como "minha%20foto.jpg" seria lido como sequência de imagens: trabalha em uma cópia com nome simples.
          final copy = await File(d.image).copy(_join(work.path, 'original.${d.image.split('.').last}'));
          await montage.fitImage(where, copy.path, first, photo ? size.$1 : w, photo ? size.$2 : h, work);
        } else if (linked) {
          first = File(paths.last(id, i - 1));
        } else if (image != null && (model?.joint != true || k == 0)) {
          final still = _stillSeconds(image, d), f = await _stillOf(d, i, k, shot, image, place: k == 0 ? null : place, onProgress: (p) => _step(still, p));
          _paid(still);
          if (k == 0) place = f;
          if (photo || model?.joint == true) {
            first = f;
          } else {
            first = File(_join(work.path, 'inicio.png'));
            await montage.fitImage(where, f.path, first, w, h, work);
          }
        } else if (k > 0 && last != null) {
          first = last;
        }
        if (to.existsSync() && to.lengthSync() > 1000) {
          made.add(to);
          if (sound.existsSync()) sounds.add(sound);
          last = null;
          _paid(cost);
          continue;
        }
        final part = File(_join(work.path, 'plano.mp4'));
        if (model == null) {
          _step(cost, Progress(0.1, 'Movendo a câmera'));
          await montage.camera(where, first!, part, work, count: shot.frames, size: size, move: i * 3 + k);
        } else if (model.joint) {
          trouble = await _filmJoint(d, i, k, shot, scene, model, grade, part, sound, work, size: size, from: (w, h), place: place ?? first, label: many, onProgress: (p) => _step(cost, p));
          if (sound.existsSync()) sounds.add(sound);
        } else {
          final end = File(_join(work.path, 'fim.png'));
          trouble = await _filmShot(d, i, k, shot, scene, model, grade, part, end, work, size: size, from: (w, h), first: first, label: many, onProgress: (p) => _step(cost, p));
          last = await end.copy(_join(work.path, 'fim_$k.png'));
        }
        await part.copy('${to.path}.parcial');
        await File('${to.path}.parcial').rename(to.path);
        made.add(to);
        _paid(cost);
      }
      if (trouble != null) notes.add('Cena ${i + 1}: $trouble. Tentei duas vezes; refaça a cena ou mude a descrição dela.');
      if (made.length == 1) {
        await made.first.copy(paths.scene(id, i));
      } else {
        await montage.glue(where, made, File(paths.scene(id, i)), work);
      }
      frames[i] = scene.frames;
      cues[i] = scene.cues;
      await _sceneSound(where, scene, sounds, File(paths.sound(id, i)), work);
      await File(paths.cues(id, i)).writeAsString(jsonEncode({'frames': scene.frames, 'cues': [for (final c in cues[i]) c.toJson()]}));
      if (last != null && last.existsSync()) await last.copy(paths.last(id, i));
      await montage.still(where, File(paths.scene(id, i)), File(paths.still(id, i)), work, at: min(scene.frames / fps / 2, 2.5));
      for (final f in [...made, ...sounds]) {
        if (f.existsSync()) await _quiet(() async => f.deleteSync());
      }
    }
    _set(state.copy(progress: const Progress(0.99, 'Juntando e conferindo')));
    final film0 = await _assemble(where, id, d, frames, cues, work);
    for (final f in paths.folder(id).listSync().whereType<File>()) {
      if (f.path.split(Platform.pathSeparator).last.startsWith('plano_')) await _quiet(() async => f.deleteSync());
    }
    await File(paths.still(id, 0)).copy(paths.cover(id));
    if (Directory(work.path).existsSync()) await _quiet(() async => work.deleteSync(recursive: true));
    return Film(id: id, title: d.title.isEmpty ? 'Meu vídeo' : d.title, projectId: task.projectId, durationMs: (film0 * 1000).round(), width: size.$1, height: size.$2, model: model?.name ?? image?.name ?? '', params: d.withFields({'redo': null, 'notes': notes}), size: File(paths.video(id)).lengthSync(), tookS: (nowMs() - started) ~/ 1000, createdAt: nowMs());
  }

  /// O som de uma cena: as falas mixadas, ou o som que o H3 criou em cada plano.
  Future<void> _sceneSound(Device where, _Ready scene, List<File> sounds, File to, Directory work) async {
    if (sounds.isNotEmpty) {
      await joinWavs(sounds, [for (final s in scene.shots) s.frames], to);
    } else if (scene.sound != null) {
      final raw = File(_join(work.path, 'falas.wav'));
      await raw.writeAsBytes(scene.sound!.bytes());
      await montage.sound(where, raw, to, work, seconds: scene.frames / fps);
    }
  }

  /// Monta o vídeo com as cenas da pasta, as falas, a legenda e a trilha. Devolve a duração em segundos.
  Future<double> _assemble(Device where, String id, Draft d, List<int> frames, List<List<Cue>> cues, Directory work) async {
    final total = frames.fold(0, (a, b) => a + b), seconds = total / fps, n = frames.length, spoken = [for (var i = 0; i < n; i++) File(paths.sound(id, i))], hasVoice = spoken.any((f) => f.existsSync());
    final all = <Cue>[];
    var at = 0;
    for (var i = 0; i < n; i++) {
      all.addAll(cues[i].map((c) => c.moved(at / fps)));
      at += frames[i];
    }
    final srtFile = File(paths.subtitles(id));
    if (srtFile.existsSync()) srtFile.deleteSync();
    if (all.isNotEmpty && d.subtitles != Subtitles.none) await srtFile.writeAsString('\uFEFF${srt(all)}');
    File? voices;
    if (hasVoice) await joinWavs(spoken, frames, voices = File(_join(work.path, 'vozes.wav')));
    var scenes = [for (var i = 0; i < n; i++) File(paths.scene(id, i))];
    if (all.isNotEmpty && d.subtitles == Subtitles.burned) {
      final fonts = Directory(_join(work.path, 'letras'))..createSync(recursive: true);
      await File(_join(fonts.path, 'Barlow-600.ttf')).writeAsBytes((await rootBundle.load('assets/fonts/Barlow-600.ttf')).buffer.asUint8List());
      final written = <File>[], shape = (await montage.look(where, scenes.first, work));
      for (final (i, f) in scenes.indexed) {
        if (cues[i].isEmpty) {
          written.add(f);
          continue;
        }
        _set(state.copy(progress: Progress(0.99, 'Gravando a legenda, cena ${i + 1} de $n')));
        final text = File(_join(work.path, 'legenda.ass')), out = File(_join(work.path, 'legenda_$i.mp4'));
        await text.writeAsString(ass(cues[i], shape.width, shape.height));
        await montage.burn(where, f, text, fonts, out, work);
        written.add(out);
      }
      scenes = written;
    }
    final joined = File(_join(paths.folder(id).path, 'video.parcial.mp4'));
    await montage.join(where, scenes, joined, work, seconds: seconds, music: d.music, voices: voices);
    final result = await montage.look(where, joined, work), sound = d.music.isNotEmpty || hasVoice;
    if ((result.frames - total).abs() > 2 || result.sound != sound) {
      Log.add('Conferência final: ${result.frames} quadros em vez de $total, som ${result.sound}.');
      joined.deleteSync();
      throw const AiError('O vídeo montado não passou na conferência. As cenas estão guardadas: toque em continuar para montar de novo.');
    }
    await joined.rename(paths.video(id));
    return seconds;
  }

  void Function(Progress) _watch(int attempt, String label, void Function(Progress) onProgress) {
    var seen = '';
    final preview = previewFile;
    if (preview.existsSync()) preview.deleteSync();
    return (p) {
      final stamp = preview.existsSync() ? '${preview.lastModifiedSync()}' : '';
      if (stamp != seen) _set(state.copy(preview: state.preview + 1));
      seen = stamp;
      onProgress(Progress(p.fraction, '${p.label}$label${attempt == 0 ? '' : ' (segunda tentativa)'}'));
    };
  }

  /// Filma um plano com o modelo que cria só a imagem. Devolve o defeito que sobrou, se sobrou.
  Future<String?> _filmShot(Draft d, int i, int k, Shot shot, _Ready scene, AiModel model, Grade grade, File to, File end, Directory work, {required (int, int) size, required (int, int) from, File? first, required String label, required void Function(Progress) onProgress}) async {
    final where = device;
    final (w, h) = from;
    // Com uma imagem de partida, só o quadro repetido sai. Sem ela, os primeiros quadros ainda estão se acomodando.
    final start = first == null ? warmUp : 1, count = (shot.frames + start - 1 + 3) ~/ 4 * 4 + 1;
    var quick = _quick(grade), fast = _fast(where.gpu), light = false, saved = false;
    String? trouble;
    for (var attempt = 0; attempt < 2; attempt++) {
      final folder = Directory(_join(work.path, 'quadros')), clock = Stopwatch()..start();
      if (folder.existsSync()) folder.deleteSync(recursive: true);
      final List<File> list;
      try {
        list = await engine.frames(device: where, models: downloader.dir, work: work, out: folder, model: model, prompt: first != null && active(ModelKind.image) != null ? motionPrompt(d.scenes[i], shot, d.style, scene.cues, cast: d.visible(i)) : enginePrompt(d.scenes[i], d.style), width: w, height: h, count: count, seed: (d.seed! + i + k * 977 + d.scenes[i].take * 31 + attempt * 7919) & 0x7fffffff, quick: quick, fast: fast, light: light, first: first, preview: previewFile, onProgress: _watch(attempt, label, onProgress));
      } on AiError catch (e) {
        // Faltou memória ou a placa parou: tenta outra vez usando menos memória. O tamanho e as etapas continuam iguais.
        if (attempt > 0 || where.gpu == null || e.kind.isEmpty) rethrow;
        Log.add('Cena ${i + 1}: ${e.kind}; tentando com menos memória.');
        light = true;
        fast = false;
        if (e.kind != 'memory') quick = true;
        continue;
      }
      await _learn(model, grade, clock.elapsedMilliseconds / 1000 / referenceSeconds(model, grade, d.shape, shot.frames, quick: quick));
      if (list.length < start + shot.frames) throw AiError('O motor entregou só ${list.length} quadros da cena ${i + 1}. Tente de novo.');
      final made = File(_join(work.path, 'tentativa.mp4'));
      await montage.scene(where, folder, made, work, start: start, count: shot.frames, from: (w, h), size: size);
      final look = await montage.look(where, made, work);
      if (look.frames != shot.frames) throw AiError('A cena ${i + 1} saiu incompleta. Tente de novo.');
      // Fica a melhor das duas: a segunda só substitui a primeira se não tiver defeito.
      if (!saved || look.trouble == null) {
        trouble = look.trouble;
        await made.copy(to.path);
        await list[start + shot.frames - 1].copy(end.path);
        saved = true;
      }
      if (look.trouble == null) break;
      Log.add('Cena ${i + 1}: ${look.trouble} (${look.flicker.toStringAsFixed(1)}), tentativa ${attempt + 1}.');
    }
    return trouble;
  }

  /// Filma um plano com o MiniMax H3: imagem, vozes e som do lugar saem juntos, com a boca acompanhando a fala.
  Future<String?> _filmJoint(Draft d, int i, int k, Shot shot, _Ready scene, AiModel model, Grade grade, File to, File sound, Directory work, {required (int, int) size, required (int, int) from, File? place, required String label, required void Function(Progress) onProgress}) async {
    final where = device;
    final (w, h) = from;
    final people = [for (final c in d.visible(i)) if (File(paths.portrait(c.id)).existsSync()) c].take(3).toList();
    final talking = {for (final l in shot.lines) nameKey(scene.cues[l].who)}, voices = [for (final c in d.cast) if (talking.contains(c.key) && File(paths.voice(c.id)).existsSync()) c].take(3).toList();
    // O modelo trabalha com 17n + 5 quadros, e foi treinado de 5 segundos para cima.
    final count = max(124, ((shot.frames - 5) / 17).ceil() * 17 + 5);
    var light = false, saved = false;
    String? trouble;
    for (var attempt = 0; attempt < 2; attempt++) {
      final clock = Stopwatch()..start();
      final File made;
      try {
        made = await engine.joint(device: where, models: downloader.dir, work: work, model: model, prompt: jointPrompt(d.scenes[i], shot, d.style, scene.cues, people: people, voices: voices, place: place != null), width: w, height: h, count: count, seed: (d.seed! + i + k * 977 + d.scenes[i].take * 31 + attempt * 7919) & 0x7fffffff,
            pictures: [for (final c in people) File(paths.portrait(c.id)), ?place], voices: [for (final c in voices) File(paths.voice(c.id))], light: light, preview: previewFile, onProgress: _watch(attempt, label, onProgress));
      } on AiError catch (e) {
        if (attempt > 0 || e.kind.isEmpty) rethrow;
        Log.add('Cena ${i + 1}: ${e.kind}; tentando com menos memória.');
        light = true;
        continue;
      }
      await _learn(model, grade, clock.elapsedMilliseconds / 1000 / referenceSeconds(model, grade, d.shape, shot.frames));
      final part = File(_join(work.path, 'tentativa.mp4')), heard = File(_join(work.path, 'tentativa.wav'));
      await montage.recut(where, made, part, work, count: shot.frames, size: size);
      await montage.sound(where, made, heard, work, seconds: shot.seconds);
      final look = await montage.look(where, part, work), mute = shot.lines.isNotEmpty && (Wav.read(await heard.readAsBytes())?.silent ?? true), bad = look.trouble ?? (mute ? 'a fala não saiu' : null);
      if (look.frames != shot.frames) throw AiError('A cena ${i + 1} saiu incompleta. Tente de novo.');
      if (!saved || bad == null) {
        trouble = bad;
        await part.copy(to.path);
        await heard.copy(sound.path);
        saved = true;
      }
      if (bad == null) break;
      Log.add('Cena ${i + 1}: $bad, tentativa ${attempt + 1}.');
    }
    return trouble;
  }

  /// Guarda as versões em inglês, para não traduzir de novo na próxima vez.
  Future<void> _keepPrompts(String projectId, Draft d) async {
    final now = (await db.project(projectId))?.draft;
    if (now == null || now.scenes.length != d.scenes.length) return;
    await db.updateLastDraft(projectId, now.withFields({'seed': now.seed ?? d.seed}).withScenes([for (final (i, s) in now.scenes.indexed) s.prompt.isEmpty && s.text == d.scenes[i].text ? Scene(s.text, d.scenes[i].prompt, s.lines, s.take) : s]));
  }

  void cancelGeneration() {
    _stopped = true;
    text.cancel();
    voice.cancel();
    engine.runner.cancel();
  }

  /// Refaz uma cena de um vídeo pronto. O original não é alterado.
  Future<Film?> redoScene(Film v, int scene, String description, [List<Line>? lines]) async {
    final old = v.params.scenes[scene], scenes = [...v.params.scenes];
    scenes[scene] = Scene(description, description == old.text ? old.prompt : looksEnglish(description) ? description : '', lines ?? old.lines, old.take + 1);
    return _change(v, v.params.withScenes(scenes).withFields({'title': v.title, 'redo': {'video': v.id, 'map': {for (var i = 0; i < scenes.length; i++) if (i != scene) '$i': i}}}), 'Refazer a cena ${scene + 1} de "${v.title}"');
  }

  /// Troca a trilha de um vídeo pronto, sem recriar as imagens.
  Future<Film?> changeMusic(Film v, String music) => _change(v, v.params.withFields({'title': v.title, 'music': music, 'redo': {'video': v.id, 'map': {for (var i = 0; i < v.params.scenes.length; i++) '$i': i}}}), music.isEmpty ? 'Tirar a trilha de "${v.title}"' : 'Trocar a trilha de "${v.title}"');

  /// Troca a legenda de um vídeo pronto, sem recriar as imagens.
  Future<Film?> changeSubtitles(Film v, Subtitles s) => _change(v, v.params.withFields({'title': v.title, 'subtitles': s.name, 'redo': {'video': v.id, 'map': {for (var i = 0; i < v.params.scenes.length; i++) '$i': i}}}), 'Legenda de "${v.title}": ${s.label.toLowerCase()}');

  /// Cria o mesmo roteiro em uma qualidade maior. As imagens saem parecidas, não iguais: o tamanho muda o desenho.
  Future<Film?> upgrade(Film v, Grade g) => _change(v, v.params.withFields({'title': v.title, 'grade': g.name, 'redo': null}), 'Fazer "${v.title}" em qualidade ${g.label.toLowerCase()}');

  Future<Film?> _change(Film v, Draft d, String what) async {
    var id = v.projectId;
    if (await db.project(id) == null) id = await db.createProject(v.title);
    ref.read(openProjectProvider.notifier).open(id);
    ref.read(sectionProvider.notifier).open(Section.chat);
    await db.addMessage(id, 'user', what);
    return generate(id, d);
  }

  // --- teste da placa de vídeo ---
  /// Na primeira vez com uma placa, confere sozinho se ela cria imagens certas e mede a velocidade.
  Future<void> checkCard() async {
    if (!ref.mounted || _setting('checked') == '1' || state.busy || state.composing != null || active(ModelKind.video) == null) return;
    if ((gpus ?? const []).isEmpty) return;
    await _quiet(testCards);
  }

  /// Cria a mesma imagem pequena no processador e em cada placa. Só confia na placa que chegar ao mesmo resultado.
  Future<void> testCards() async {
    final model = active(ModelKind.video);
    if (model == null) throw const AiError('Baixe um modelo de vídeo antes de testar.');
    if (state.busy || state.composing != null) throw const AiError('Espere a criação atual terminar.');
    final speeds = <String, double>{}, bad = <String>[];
    _stopped = false;
    engine.runner.reset();
    Future<List<File>> run(Gpu? g, String label, {bool fast = false, bool probe = false}) {
      _set(state.copy(testing: () => label, progress: const Progress(0, 'Preparando'), startedAt: nowMs()));
      final work = paths.fresh('teste'), real = g != null && !probe;
      final (w, h) = real ? Grade.draft.size(Shape.wide) : (256, 256);
      return engine.frames(device: _boot.device.using(gpu: g, threads: device.threads), models: downloader.dir, work: work, out: Directory(_join(work.path, 'quadros')), model: model, prompt: 'A red apple on a wooden table, soft daylight, static camera.', width: w, height: h, count: real ? framesOf(2) : 9, seed: 7, quick: true, fast: fast, probe: probe, onProgress: (p) => _set(state.copy(progress: p)));
    }

    // A mesma cena curta, em uma etapa só, para comparar todos os quadros, com as cores.
    Future<List<int>> picture(Gpu? g, String label, {bool fast = false}) async {
      await run(g, label, fast: fast, probe: true);
      final work = Directory(_join(paths.cache, 'teste'));
      return montage.colors(_boot.device, Directory(_join(work.path, 'quadros')), work);
    }

    // Quantas vezes cada etapa demora em relação ao computador de referência. A placa mede em um tamanho de verdade, em que mostra a velocidade dela.
    Future<double> measure(Gpu? g, String label, {bool fast = false}) async {
      await run(g, label, fast: fast);
      final (w, h) = g != null ? Grade.draft.size(Shape.wide) : (256, 256);
      return (engine.pace ?? 1) / referenceStep(model, w, h, g != null ? framesOf(2) : 9);
    }

    try {
      await text.stop();
      final truth = await picture(null, 'Processador');
      speeds['CPU'] = await measure(null, 'Processador');
      for (final g in gpus ?? const <Gpu>[]) {
        if (_stopped) break;
        try {
          if (!samePictures(truth, await picture(g, g.name))) {
            bad.add(g.id);
            continue;
          }
          await _save.set('fast_${g.id}', '0');
          final best = speeds[g.id] = await measure(g, g.name);
          // Com a aceleração extra: só fica ligada se a imagem continuar certa e for mais rápida.
          final name = '${g.name}, modo rápido';
          if (samePictures(truth, await picture(g, name, fast: true))) {
            final time = await measure(g, name, fast: true);
            if (time < best) {
              speeds[g.id] = time;
              await _save.set('fast_${g.id}', '1');
            }
          }
        } on AiError {
          if (!speeds.containsKey(g.id)) bad.add(g.id); // não funciona aqui; as outras opções continuam valendo
        }
      }
      if (_stopped) return;
      await _save.set('broken', bad.join(','));
      await _save.set('tested', jsonEncode(speeds));
      // As medidas antigas podem ser de um momento ruim do computador: recomeça delas.
      for (final k in ref.read(settingsProvider).keys.where((k) => k.startsWith('speed_')).toList()) {
        await _save.set(k, '');
      }
      await _save.set('checked', '1');
    } on Cancelled {
      return;
    } finally {
      _set(state.copy(testing: () => null));
    }
  }

  // --- calendário ---
  /// Liga o relógio do calendário. Ele olha a agenda de tempos em tempos e cria o que estiver na hora.
  void watchCalendar({Duration every = const Duration(seconds: 20)}) {
    _clock?.cancel();
    _clock = Timer.periodic(every, (_) => tick());
    unawaited(_schedule());
    unawaited(tick());
  }

  var _ticking = false, _restUntil = DateTime(2000);

  /// O que a pessoa mandou criar agora, mesmo com o calendário em pausa.
  final _asked = <String>{};
  bool get paused => _setting('calendar_paused') == '1';
  Future<void> pauseCalendar(bool on) async {
    await _save.set('calendar_paused', on ? '1' : '0');
    await _schedule();
    if (!on) unawaited(tick());
  }

  /// Até quando o calendário espera depois que a pessoa cancelou um vídeo dele. Nulo: não está esperando.
  DateTime? get restUntil => _restUntil.isAfter(DateTime.now()) ? _restUntil : null;

  /// Cria um vídeo do calendário, se houver algum na hora e o computador estiver livre.
  Future<void> tick({DateTime? now}) async {
    if (_ticking || !ref.mounted || state.locked || state.downloading) return;
    _ticking = true;
    try {
      final rest = paused || restUntil != null, next = due(await db.plans(), await db.runs(), now ?? DateTime.now()).where((x) => !rest || _asked.contains('${x.$1.id} ${dayKey(x.$2)}')).firstOrNull;
      if (next != null) await _runPlan(next.$1, next.$2);
      if (ref.mounted) await _schedule();
    } finally {
      _ticking = false;
    }
  }

  Future<void> _schedule() async => _quiet(() async {
        final next = paused ? null : nextTime(await db.plans(), DateTime.now());
        await Native.schedule(next, keep: next != null && _setting('background') != '0');
      });

  Future<void> _runPlan(Plan p, DateTime day) async {
    final key = dayKey(day), when = '${day.day} ${_monthlyShort[day.month - 1]}, ${p.time}';
    _asked.remove('${p.id} $key');
    final before = (await db.runs()).where((r) => r.planId == p.id && r.day == key).firstOrNull, attempts = (before?.attempts ?? 0) + 1;
    final old = before == null || before.projectId.isEmpty ? null : await db.project(before.projectId);
    final id = old?.id ?? await db.createProject(titleFrom(p.theme));
    Future<void> mark(String status, {String video = '', String error = ''}) => db.saveRun(Run(planId: p.id, day: key, status: status, projectId: id, videoId: video, error: error, attempts: attempts));
    await mark('running');
    if (old == null) await db.addMessage(id, 'user', p.theme);
    try {
      if (active(ModelKind.video) == null) throw const AiError('Falta baixar um modelo de vídeo.');
      if (refuses(p.theme)) throw const AiError('Não crio vídeos com nudez ou sexo.');
      // Se a tentativa anterior parou no meio, aproveita as cenas que ela deixou prontas.
      final stopped = old == null ? null : (await db.tasks()).where((t) => t.projectId == id && t.status != 'completed').firstOrNull;
      final Film? v;
      if (stopped != null && finishedScenes(stopped).isNotEmpty) {
        v = await resume(stopped);
      } else {
        Draft d;
        if (p.ready) {
          d = readScript(p.theme, p.options);
        } else {
          final model = active(ModelKind.text);
          if (model == null) throw const AiError('Falta baixar o modelo que escreve o roteiro.');
          engine.runner.reset();
          d = await _compose(id, p.theme, p.options, model, scenes: p.scenes);
        }
        d = await _enlist(id, d);
        await db.saveDraft(id, d);
        await db.addMessage(id, 'assistant', 'Vídeo do calendário, $when.', draft: d);
        // A pessoa pode ter começado outro vídeo enquanto o roteiro era escrito: espera a vez.
        while (state.locked) {
          await Future<void>.delayed(const Duration(seconds: 1));
          if (!ref.mounted) return;
        }
        v = await generate(id, d);
      }
      if (v == null) {
        final t = (await db.tasks()).where((t) => t.projectId == id).firstOrNull;
        if (t?.status == 'cancelled') throw const Cancelled();
        return await mark('failed', error: t?.error.isNotEmpty == true ? t!.error : 'O vídeo não ficou pronto.');
      }
      var note = v.params.notes.join(' ');
      if (_setting('auto_save') != '0') {
        try {
          await save(v);
        } catch (_) {
          note = 'O vídeo ficou pronto, mas não consegui copiar para a pasta de vídeos salvos. Ele está em Meus vídeos. $note'.trim();
        }
      }
      await mark('completed', video: v.id, error: note);
    } on Cancelled {
      _restUntil = DateTime.now().add(const Duration(minutes: 10)); // quem cancelou quer usar o computador agora
      await mark('failed', error: 'Você cancelou esta criação.');
    } on AiError catch (e) {
      await db.addMessage(id, 'error', e.message);
      await mark('failed', error: e.message);
    } catch (e, s) {
      Log.error('Calendário', e, s);
      await mark('failed', error: 'O vídeo não ficou pronto. Tente de novo.');
    }
  }

  Future<void> savePlans(List<Plan> list) async {
    await db.savePlans(list);
    await _schedule();
    unawaited(tick());
  }

  Future<void> deletePlan(String id) async {
    await db.deletePlan(id);
    await _schedule();
  }

  /// Cria de novo o vídeo de um dia que deu errado.
  Future<void> rerun(String planId, String day) async {
    final old = (await db.runs()).where((r) => r.planId == planId && r.day == day).firstOrNull;
    await db.saveRun(Run(planId: planId, day: day, status: 'retry', projectId: old?.projectId ?? '', attempts: 0));
    _asked.add('$planId $day');
    unawaited(tick());
  }

  /// Pede ao roteirista uma lista de temas.
  Future<List<String>> suggestThemes(String subject, int count) async {
    final model = active(ModelKind.text);
    if (model == null) throw const AiError('Baixe o modelo que escreve roteiros para pedir sugestões.');
    if (state.locked) throw const AiError('Espere o trabalho atual terminar.');
    _set(state.copy(composing: () => 'temas', partial: ''));
    try {
      final list = parseThemes(await text.write(device: _textDevice(model), model: downloader.file(model.main), work: paths.lasting('texto'), messages: themesMessages(subject, count), maxTokens: 1200, temperature: 1), count);
      if (list.isEmpty) throw const AiError('As sugestões não vieram direito. Tente de novo.');
      return list;
    } on Cancelled {
      return const [];
    } finally {
      _set(state.copy(composing: () => null, partial: ''));
    }
  }

  // --- vídeos prontos ---
  Future<String> get saveFolder async => _setting('save_dir') ?? await Native.downloads();

  /// Salva uma cópia e devolve o caminho completo. A legenda vai junto, com o mesmo nome.
  Future<String> save(Film v) async {
    final to = await Native.copyTo(paths.video(v.id), await saveFolder, safeFileName(v.title, 'mp4'));
    await copySubtitles(v, to);
    return to;
  }

  Future<void> copySubtitles(Film v, String video) async {
    final f = File(paths.subtitles(v.id));
    if (v.params.subtitles == Subtitles.file && f.existsSync()) await f.copy('${video.replaceFirst(RegExp(r'\.mp4$', caseSensitive: false), '')}.srt');
  }

  // --- elenco ---
  /// Guarda as mudanças de um personagem. Rosto e voz antigos só saem se a descrição deles mudou.
  Future<void> saveCharacter(Character c) async {
    final old = (await db.characters()).where((x) => x.id == c.id).firstOrNull;
    if (old != null && old.look != c.look) {
      c = c.withFields({'look_prompt': ''});
      await _forget(paths.portrait(c.id));
    }
    if (old != null && old.voice != c.voice) {
      c = c.withFields({'voice_prompt': ''});
      await _forget(paths.voice(c.id));
    }
    await db.saveCharacter(c);
  }

  Future<void> _forget(String path) async {
    final f = File(path);
    if (f.existsSync()) await f.delete();
    await FileImage(f).evict();
  }

  /// Cria o rosto e a voz de um personagem agora. [face] e [speech]: o que refazer, com outro resultado.
  Future<void> meet(Character c, {String style = 'Cinema', bool face = false, bool speech = false}) async {
    if (state.locked) throw const AiError('Espere o trabalho atual terminar.');
    final image = active(ModelKind.image), voices = active(ModelKind.voice);
    if (image == null && voices == null) throw const AiError('Baixe o modelo de imagem ou o de voz em Modelos de IA.');
    _stopped = false;
    _spent = 0;
    engine.runner.reset();
    _set(state.copy(rehearsing: () => c.id, progress: const Progress(0, 'Preparando'), startedAt: nowMs(), scene: 0, scenes: 0));
    try {
      if (face || speech) c = c.withFields({'seed': Random().nextInt(1 << 30)});
      if (face) await _forget(paths.portrait(c.id));
      if (speech) await _forget(paths.voice(c.id));
      await db.saveCharacter(c);
      c = await _describe(c);
      await text.stop();
      if (voices != null && !File(paths.voice(c.id)).existsSync()) {
        _set(state.copy(progress: Progress(0, 'Criando a voz de ${c.name}')));
        await _voiceOf(c, voices);
        await voice.stop();
      }
      if (image != null && !c.narrator) await _portraitOf(c, style, image, (p) => _set(state.copy(progress: p)));
    } on Cancelled {
      /* fica o que já existe */
    } finally {
      await voice.stop();
      _set(state.copy(rehearsing: () => null));
      if (ref.mounted) ref.read(revisionProvider.notifier).bump();
    }
  }

  /// Usa uma foto da pessoa como rosto do personagem.
  Future<void> usePhoto(Character c, String photo) async {
    final work = paths.fresh('foto'), copy = await File(photo).copy(_join(work.path, 'original.${photo.split('.').last}')), made = File(_join(work.path, 'retrato.png'));
    engine.runner.reset();
    await montage.fitImage(device, copy.path, made, 768, 1024, work);
    await _forget(paths.portrait(c.id));
    await made.copy(paths.portrait(c.id));
    if (ref.mounted) ref.read(revisionProvider.notifier).bump();
  }

  /// Usa uma gravação como voz do personagem: os primeiros 12 segundos com som.
  Future<void> useVoice(Character c, String audio) async {
    final work = paths.fresh('gravacao'), copy = await File(audio).copy(_join(work.path, 'original.${audio.split('.').last}')), made = File(_join(work.path, 'voz.wav'));
    engine.runner.reset();
    await montage.voiceSample(device, copy, made, work);
    final w = Wav.read(await made.readAsBytes());
    if (w == null || w.silent || w.seconds < 2.5) throw const AiError('A gravação precisa ter pelo menos 3 segundos de fala, sem música.');
    await File(paths.voice(c.id)).writeAsBytes(w.cleaned().bytes());
    await File(paths.voiceText(c.id)).writeAsString('');
    if (ref.mounted) ref.read(revisionProvider.notifier).bump();
  }

  Future<void> removeCharacter(Character c) async {
    await db.deleteCharacter(c.id);
    paths.dropCharacter(c.id);
  }
  Future<void> reveal(Film v) => Native.reveal(paths.video(v.id));
  Future<void> delete(Film v) async {
    await db.removeVideo(v.id);
    final d = paths.folder(v.id);
    if (d.existsSync()) d.deleteSync(recursive: true);
  }
}

final studioProvider = NotifierProvider<Studio, Work>(Studio.new);
