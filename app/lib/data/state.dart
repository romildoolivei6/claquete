import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ai/downloader.dart';
import '../ai/engines.dart';
import '../ai/models.dart';
import '../ai/writer.dart';
import '../core/catalog.dart';
import '../core/util.dart';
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
  Directory fresh(String name) {
    final d = Directory(_join(cache, name));
    if (d.existsSync()) d.deleteSync(recursive: true);
    return d..createSync(recursive: true);
  }
}

class Boot {
  const Boot({required this.db, required this.paths, required this.settings, required this.device, required this.downloader, this.version = '1.0.0'});
  final AppDatabase db;
  final Paths paths;
  final Map<String, String> settings;
  final Device device;
  final Downloader downloader;
  final String version;
}

final bootProvider = Provider<Boot>((ref) => throw UnimplementedError());
final dbProvider = Provider((ref) => ref.watch(bootProvider).db);

class Revision extends Notifier<int> {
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

enum Section { chat, calendar, videos, models, settings }

class SectionNotifier extends Notifier<Section> {
  @override
  Section build() => Section.chat;
  void open(Section s) => state = s;
}

final sectionProvider = NotifierProvider<SectionNotifier, Section>(SectionNotifier.new);

/// O que está acontecendo agora.
class Work {
  const Work({this.queue = const [], this.got = const {}, this.verifying = false, this.downloadError, this.composing, this.partial = '', this.generating, this.progress = const Progress(0, 'Preparando'), this.startedAt = 0, this.scene = 0, this.scenes = 0, this.testing, this.preview = 0});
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
  bool get busy => generating != null || testing != null;
  bool get downloading => queue.isNotEmpty;
  Work copy({List<String>? queue, Map<String, int>? got, bool? verifying, String? Function()? downloadError, String? Function()? composing, String? partial, String? Function()? generating, Progress? progress, int? startedAt, int? scene, int? scenes, String? Function()? testing, int? preview}) => Work(
      queue: queue ?? this.queue, got: got ?? this.got, verifying: verifying ?? this.verifying, downloadError: downloadError == null ? this.downloadError : downloadError(), composing: composing == null ? this.composing : composing(),
      partial: partial ?? this.partial, generating: generating == null ? this.generating : generating(), progress: progress ?? this.progress, startedAt: startedAt ?? this.startedAt, scene: scene ?? this.scene, scenes: scenes ?? this.scenes,
      testing: testing == null ? this.testing : testing(), preview: preview ?? this.preview);
}

const _monthlyShort = ['jan', 'fev', 'mar', 'abr', 'mai', 'jun', 'jul', 'ago', 'set', 'out', 'nov', 'dez'];

class Studio extends Notifier<Work> {
  final engine = VideoEngine(), text = TextEngine();
  late final montage = Montage(engine.runner);
  Timer? _clock;
  var _lastNotice = 0;

  @override
  Work build() {
    ref.onDispose(() {
      _clock?.cancel();
      engine.runner.cancel();
      text.stop();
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

  // --- tempo e qualidade ---
  String _speedKey(AiModel m, Grade g) => 'speed_${gpu?.id ?? 'CPU'}_${m.id}_${g.name}';
  double _speed(AiModel m, Grade g) => double.tryParse(_setting(_speedKey(m, g)) ?? '') ?? tested[gpu?.id ?? 'CPU'] ?? (gpu == null ? (4 / device.threads).clamp(0.3, 1.6) : gpu!.integrated ? 0.3 : 0.03);
  double _sceneSeconds(AiModel m, Grade g, Draft d) => referenceSeconds(m, g, d.shape, d.seconds, quick: _quick(g)) * _speed(m, g);

  /// O decodificador completo leva dezenas de minutos no processador; lá, e no rascunho, vale o pequeno.
  bool _quick(Grade g) => gpu == null || g == Grade.draft;

  /// A melhor qualidade que este computador faz em um tempo razoável por cena.
  Grade autoGrade(Draft d, [AiModel? model]) {
    final m = model ?? active(ModelKind.video) ?? device.best(ModelKind.video);
    if (m == null) return Grade.draft;
    final tight = device.gpu != null && device.gpu!.vramMb < 7000;
    if (!tight && _sceneSeconds(m, Grade.high, d) <= 420) return Grade.high;
    return _sceneSeconds(m, Grade.standard, d) <= 1200 ? Grade.standard : Grade.draft;
  }

  Grade gradeOf(Draft d) => d.grade ?? autoGrade(d);
  int _toCreate(Draft d) => d.redo == null ? d.scenes.length : (d.redo!['scene'] as int) < 0 ? 0 : 1;

  /// Previsão para este computador. Depois do primeiro vídeo, usa a velocidade medida nele.
  int estimateSeconds(Draft d) {
    final m = active(ModelKind.video) ?? device.best(ModelKind.video);
    return m == null ? 0 : (_sceneSeconds(m, gradeOf(d), d) * _toCreate(d)).round() + 5;
  }

  bool calibrated(Draft d) {
    final m = active(ModelKind.video);
    return m != null && (_setting(_speedKey(m, gradeOf(d))) != null || tested[gpu?.id ?? 'CPU'] != null);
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
  Future<void> download(List<AiModel> models) async {
    final add = [for (final m in models) if (!state.queue.contains(m.id) && !downloader.ready(m)) m.id], running = state.downloading;
    _set(state.copy(queue: [...state.queue, ...add], downloadError: () => null));
    if (running || state.queue.isEmpty) return;
    try {
      while (state.queue.isNotEmpty) {
        final m = modelById(state.queue.first)!;
        for (final f in m.files) {
          if (downloader.has(f)) continue;
          var shown = 0;
          await downloader.fetch(f, onBytes: (n) {
            if (n - shown < 400000 && n != f.size) return;
            shown = n;
            _set(state.copy(got: {...state.got, f.name: n}, verifying: false));
          }, onVerify: () => _set(state.copy(verifying: true)));
          _set(state.copy(verifying: false));
        }
        _set(state.copy(queue: state.queue.skip(1).toList()));
      }
      unawaited(_quiet(() => Native.finished('Modelos prontos', 'Já dá para criar vídeos sem internet.')));
      unawaited(checkCard());
    } on Cancelled {
      _set(state.copy(queue: [], verifying: false));
    } on AiError catch (e) {
      _set(state.copy(queue: [], verifying: false, downloadError: () => e.message));
    }
  }

  /// Baixa o modelo que faltou para uma conversa e, quando é o roteirista, já atende o pedido que ficou esperando.
  Future<void> downloadFor(String id, ModelKind kind) async {
    final m = device.best(kind);
    if (m == null) return;
    await download([m]);
    while (ref.mounted && state.queue.contains(m.id)) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
    if (!ref.mounted) return;
    final waiting = (await db.messages(id)).lastOrNull;
    if (kind == ModelKind.text && active(kind) != null && waiting?.role == 'model') await retry(id);
  }

  void pauseDownload() => downloader.pause();

  /// Troca a pasta dos modelos e leva os arquivos junto.
  Future<void> moveModels(String folder, {void Function(String)? onFile}) async {
    await text.stop();
    await downloader.moveTo(Directory(folder), onFile: onFile);
    await _save.set('models_dir', folder);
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
    final current = (await db.project(id))?.draft ?? const Draft(), has = current.ready, r = understand(message, hasDraft: has, sceneSeconds: current.seconds);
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
    final base = (has ? current : _defaults(current)).withFields({...r.fields, 'redo': null});
    if (ready) {
      final scenes = [for (final s in splitPrompt(message)) Scene(s, looksEnglish(s) ? s : '')];
      return say(scenes.length == 1 ? 'Recebi seu prompt. É só gerar.' : 'Recebi seu prompt e dividi em ${scenes.length} cenas. É só gerar.', draft: base.withFields({'title': has ? current.title : titleFrom(message)}).withScenes(scenes));
    }
    final model = active(ModelKind.text);
    if (model == null) return db.addMessage(id, 'model', ModelKind.text.name);
    if (state.busy) return say('Estou criando um vídeo agora, e o computador não dá conta das duas coisas. Peça de novo quando ele terminar.');
    try {
      final d = await _compose(id, message, base, model, scenes: r.scenes, revise: has);
      await say(has ? 'Mudei o roteiro. O que achou?' : 'Pensei nisto. Quer mudar algo ou posso gerar o vídeo?', draft: d);
    } on Cancelled {
      await say('Parei de escrever.');
    } on AiError catch (e) {
      await db.addMessage(id, 'error', e.message);
    } catch (_) {
      await db.addMessage(id, 'error', 'Não consegui escrever o roteiro. Tente de novo.');
    }
  }

  /// As escolhas do último vídeo valem para o próximo.
  Draft _defaults(Draft d) => d.withFields({'shape': _setting('last_shape'), 'style': _setting('last_style') ?? '', 'seconds': int.tryParse(_setting('last_seconds') ?? '') ?? (gpu == null ? 3 : 5)});

  Future<Draft> _compose(String id, String message, Draft base, AiModel model, {int? scenes, bool revise = false}) async {
    _set(state.copy(composing: () => id, partial: ''));
    try {
      for (var attempt = 0; attempt < 2; attempt++) {
        final out = await text.write(device: _textDevice(model), model: downloader.file(model.main), work: paths.fresh('texto'), messages: ideaMessages(message, scenes: scenes, style: styleOf(base.style).name, current: revise ? base : null), onText: (t) {
          if (ref.mounted && (t.length - state.partial.length > 12 || t.endsWith('\n'))) state = state.copy(partial: t);
        });
        final d = parsePlan(out, base);
        if (d != null && !refuses(formatPlan(d))) return d;
      }
      throw const AiError('O roteiro não saiu direito desta vez. Tente de novo ou conte a ideia com mais detalhes.');
    } finally {
      _set(state.copy(composing: () => null, partial: ''));
    }
  }

  /// O roteirista vai para a placa só se couber inteiro nela.
  Device _textDevice(AiModel m) => gpu != null && m.gpuMb <= gpu!.vramMb ? device : _boot.device.using(threads: device.threads);

  void cancelCompose() => text.cancel();
  Future<void> editDraft(String id, Map<String, dynamic> changes) async {
    for (final k in ['shape', 'style', 'seconds']) {
      if (changes[k] != null) await _save.set('last_$k', '${changes[k]}');
    }
    await db.updateLastDraft(id, ((await db.project(id))?.draft ?? const Draft()).withFields(changes));
  }

  Future<void> editScenes(String id, List<Scene> scenes) async => db.updateLastDraft(id, ((await db.project(id))?.draft ?? const Draft()).withScenes(scenes));

  // --- criação do vídeo ---
  var _stopped = false;
  bool _fast(Gpu? g) => g != null && _setting('fast_${g.id}') == '1';
  File get previewFile => File(_join(paths.cache, 'previa.webp'));

  /// Cria o vídeo e devolve o resultado. Nulo se não deu certo; o motivo fica na tarefa.
  Future<Film?> generate(String id, Draft d) async {
    final model = active(ModelKind.video);
    if (model == null) {
      await db.clearErrors(id);
      await db.addMessage(id, 'model', ModelKind.video.name);
      return null;
    }
    if (state.busy) {
      await db.addMessage(id, 'assistant', 'Já estou criando um vídeo. Faço um de cada vez: este pode ir em seguida.');
      return null;
    }
    final task = GenTask(id: newId(), projectId: id, status: 'generating', request: d.withFields({'seed': d.seed ?? Random().nextInt(1 << 31), 'grade': gradeOf(d).name}), createdAt: nowMs());
    _stopped = false;
    engine.runner.reset();
    _set(state.copy(generating: () => task.id, progress: const Progress(0, 'Preparando'), startedAt: nowMs(), scene: 0, scenes: max(1, _toCreate(d)), preview: 0));
    await db.saveTask(task);
    await db.addMessage(id, 'task', '', taskId: task.id);
    try {
      final v = await _create(task, model);
      await db.insertVideo(v);
      await db.updateTask(task.id, 'completed');
      unawaited(_quiet(() => Native.finished(v.title, 'Seu vídeo está pronto.')));
      return v;
    } on Cancelled {
      await _fail(task, 'cancelled', '');
    } on AiError catch (e) {
      await _fail(task, 'failed', e.message);
      unawaited(_quiet(() => Native.finished('O vídeo não ficou pronto', e.message)));
    } catch (e) {
      await _fail(task, 'failed', e is FileSystemException ? 'Não consegui gravar o vídeo. Verifique o espaço livre.' : 'O motor de vídeo não abriu neste computador.');
    } finally {
      _set(state.copy(generating: () => null));
    }
    return null;
  }

  Future<void> _fail(GenTask t, String status, String error) async {
    final d = paths.folder(t.id);
    if (d.existsSync()) d.deleteSync(recursive: true);
    await db.updateTask(t.id, status, error);
  }

  Future<Film> _create(GenTask task, AiModel model) async {
    var d = task.request;
    final grade = d.grade!;
    final (w, h) = grade.size(d.shape);
    final quick = _quick(grade), where = device, id = task.id, work = paths.fresh('video'), from = d.redo?['video'] as String?;
    paths.folder(id).createSync(recursive: true);
    final only = d.redo?['scene'] as int?, todo = [for (var i = 0; i < d.scenes.length; i++) if (only == null || only == i) i];
    if (d.image.isNotEmpty && !File(d.image).existsSync()) throw const AiError('A foto escolhida não está mais na pasta. Escolha outra ou tire a foto do vídeo.');
    if (d.music.isNotEmpty && !File(d.music).existsSync()) throw const AiError('A música escolhida não está mais na pasta. Escolha outra ou tire a trilha do vídeo.');
    if (from != null) {
      if (!paths.folder(from).existsSync()) throw const AiError('O vídeo original foi apagado, então não dá para refazer uma parte dele.');
      for (var i = 0; i < d.scenes.length; i++) {
        if (i == only) continue;
        for (final path in [paths.scene, paths.still, paths.last]) {
          if (File(path(from, i)).existsSync()) await File(path(from, i)).copy(path(id, i));
        }
      }
    }
    // O modelo de vídeo entende melhor em inglês: o roteirista passa as cenas que ainda estão só em português.
    final writer = active(ModelKind.text);
    if (writer != null && todo.any((i) => d.scenes[i].prompt.isEmpty)) {
      final scenes = [...d.scenes];
      for (final i in todo) {
        if (scenes[i].prompt.isNotEmpty) continue;
        _set(state.copy(progress: const Progress(0, 'Preparando as cenas')));
        final english = await text.write(device: _textDevice(writer), model: downloader.file(writer.main), work: paths.fresh('texto'), maxTokens: 260, temperature: 0.4, messages: translateMessages(scenes[i].text, styleOf(d.style).tags, story: scenes.length > 1 ? scenes.map((s) => s.text).join('\n') : ''));
        if (_stopped) throw const Cancelled();
        final clean = english.replaceAll(RegExp(r'\s+'), ' ').replaceAll(RegExp(r'^["*\s]+|["*\s]+$'), '');
        if (clean.length > 30 && !refuses(clean)) scenes[i] = Scene(scenes[i].text, clean.length > 900 ? clean.substring(0, 900) : clean);
      }
      d = d.withScenes(scenes);
      if (only == null) await _keepPrompts(task.projectId, d);
    }
    await text.stop(); // a memória fica toda para o vídeo
    final started = nowMs();
    for (final (n, i) in todo.indexed) {
      _set(state.copy(scene: n + 1, scenes: todo.length));
      File? first;
      if (i == 0 && d.image.isNotEmpty) {
        first = File(_join(work.path, 'foto.png'));
        await montage.fitImage(where, d.image, first, w, h, work);
      } else if (i > 0 && d.linked && File(paths.last(id, i - 1)).existsSync()) {
        first = File(paths.last(id, i - 1));
      }
      final folder = Directory(_join(work.path, 'quadros')), clock = Stopwatch()..start(), preview = previewFile;
      if (folder.existsSync()) folder.deleteSync(recursive: true);
      if (preview.existsSync()) preview.deleteSync();
      var seen = '';
      final frames = await engine.frames(device: where, models: downloader.dir, work: work, out: folder, model: model, prompt: enginePrompt(d.scenes[i], d.style), width: w, height: h, count: framesOf(d.seconds), seed: d.seed! + i, quick: quick, fast: _fast(where.gpu), first: first, preview: preview, onProgress: (p) {
        final stamp = preview.existsSync() ? '${preview.lastModifiedSync()}' : '';
        _set(state.copy(progress: Progress((n + p.fraction * 0.98) / todo.length, p.label), preview: stamp != seen ? state.preview + 1 : null));
        seen = stamp;
      });
      await _save.set(_speedKey(model, grade), (clock.elapsedMilliseconds / 1000 / referenceSeconds(model, grade, d.shape, d.seconds, quick: quick)).toStringAsFixed(4));
      await montage.scene(where, folder, File(paths.scene(id, i)), work);
      await frames.last.copy(paths.last(id, i));
      await montage.still(where, File(paths.scene(id, i)), File(paths.still(id, i)), work, at: d.seconds / 2);
    }
    _set(state.copy(progress: const Progress(0.99, 'Juntando as cenas')));
    final seconds = d.scenes.length * d.seconds.toDouble();
    await montage.join(where, [for (var i = 0; i < d.scenes.length; i++) File(paths.scene(id, i))], File(paths.video(id)), work, seconds: seconds, music: d.music);
    await File(paths.still(id, 0)).copy(paths.cover(id));
    if (Directory(work.path).existsSync()) work.deleteSync(recursive: true);
    return Film(id: id, title: d.title.isEmpty ? 'Meu vídeo' : d.title, projectId: task.projectId, durationMs: (seconds * 1000).round(), width: w, height: h, model: model.name, params: d.withFields({'redo': null}), size: File(paths.video(id)).lengthSync(), tookS: (nowMs() - started) ~/ 1000, createdAt: nowMs());
  }

  /// Guarda as versões em inglês, para não traduzir de novo na próxima vez.
  Future<void> _keepPrompts(String projectId, Draft d) async {
    final now = (await db.project(projectId))?.draft;
    if (now == null || now.scenes.length != d.scenes.length) return;
    await db.updateLastDraft(projectId, now.withScenes([for (final (i, s) in now.scenes.indexed) s.prompt.isEmpty && s.text == d.scenes[i].text ? d.scenes[i] : s]));
  }

  void cancelGeneration() {
    _stopped = true;
    text.cancel();
    engine.runner.cancel();
  }

  /// Refaz uma cena de um vídeo pronto. O original não é alterado.
  Future<Film?> redoScene(Film v, int scene, String description) async {
    final old = v.params.scenes[scene], scenes = [...v.params.scenes];
    if (description != old.text) scenes[scene] = Scene(description, looksEnglish(description) ? description : '');
    return _change(v, v.params.withScenes(scenes).withFields({'title': v.title, 'seed': Random().nextInt(1 << 31), 'redo': {'video': v.id, 'scene': scene}}), 'Refazer a cena ${scene + 1} de "${v.title}"');
  }

  /// Troca a trilha de um vídeo pronto, sem recriar as imagens.
  Future<Film?> changeMusic(Film v, String music) => _change(v, v.params.withFields({'title': v.title, 'music': music, 'redo': {'video': v.id, 'scene': -1}}), music.isEmpty ? 'Tirar a trilha de "${v.title}"' : 'Trocar a trilha de "${v.title}"');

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

    // A mesma imagem, em uma etapa só, para comparar.
    Future<List<int>> picture(Gpu? g, String label, {bool fast = false}) async {
      final list = await run(g, label, fast: fast, probe: true);
      return montage.gray(_boot.device, list[list.length ~/ 2], Directory(_join(paths.cache, 'teste')));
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
          if (similarity(truth, await picture(g, g.name)) < 0.9) {
            bad.add(g.id);
            continue;
          }
          await _save.set('fast_${g.id}', '0');
          final best = speeds[g.id] = await measure(g, g.name);
          // Com a aceleração extra: só fica ligada se a imagem continuar certa e for mais rápida.
          final name = '${g.name}, modo rápido';
          if (similarity(truth, await picture(g, name, fast: true)) >= 0.9) {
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

  var _ticking = false;

  /// Cria um vídeo do calendário, se houver algum na hora e o computador estiver livre.
  Future<void> tick({DateTime? now}) async {
    if (_ticking || !ref.mounted || state.busy || state.composing != null || state.downloading) return;
    _ticking = true;
    try {
      final next = due(await db.plans(), await db.runs(), now ?? DateTime.now()).firstOrNull;
      if (next != null) await _runPlan(next.$1, next.$2);
      if (ref.mounted) await _schedule();
    } finally {
      _ticking = false;
    }
  }

  Future<void> _schedule() async => _quiet(() async {
        final next = nextTime(await db.plans(), DateTime.now());
        await Native.schedule(next, keep: next != null && _setting('background') != '0');
      });

  Future<void> _runPlan(Plan p, DateTime day) async {
    final key = dayKey(day), when = '${day.day} ${_monthlyShort[day.month - 1]}, ${p.time}', id = await db.createProject(titleFrom(p.theme));
    Future<void> mark(String status, {String video = '', String error = ''}) => db.saveRun(Run(planId: p.id, day: key, status: status, projectId: id, videoId: video, error: error));
    await mark('running');
    await db.addMessage(id, 'user', p.theme);
    try {
      if (active(ModelKind.video) == null) throw const AiError('Falta baixar um modelo de vídeo.');
      if (refuses(p.theme)) throw const AiError('Não crio vídeos com nudez ou sexo.');
      Draft d;
      if (p.ready) {
        d = p.options.withFields({'title': titleFrom(p.theme)}).withScenes([for (final s in splitPrompt(p.theme)) Scene(s, looksEnglish(s) ? s : '')]);
      } else {
        final model = active(ModelKind.text);
        if (model == null) throw const AiError('Falta baixar o modelo que escreve o roteiro.');
        engine.runner.reset();
        d = await _compose(id, p.theme, p.options, model, scenes: p.scenes);
      }
      await db.saveDraft(id, d);
      await db.addMessage(id, 'assistant', 'Vídeo do calendário, $when.', draft: d);
      final v = await generate(id, d);
      if (v == null) {
        final t = (await db.tasks()).where((t) => t.projectId == id).firstOrNull;
        return await mark('failed', error: t?.status == 'cancelled' ? 'Você cancelou esta criação.' : t?.error ?? 'O vídeo não ficou pronto.');
      }
      if (_setting('auto_save') != '0') await _quiet(() async => save(v));
      await mark('completed', video: v.id);
    } on Cancelled {
      await mark('failed', error: 'Você cancelou esta criação.');
    } on AiError catch (e) {
      await db.addMessage(id, 'error', e.message);
      await mark('failed', error: e.message);
    } catch (_) {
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
    await db.deleteRun(planId, day);
    unawaited(tick());
  }

  /// Pede ao roteirista uma lista de temas.
  Future<List<String>> suggestThemes(String subject, int count) async {
    final model = active(ModelKind.text);
    if (model == null) throw const AiError('Baixe o modelo que escreve roteiros para pedir sugestões.');
    if (state.busy || state.composing != null) throw const AiError('Espere o trabalho atual terminar.');
    _set(state.copy(composing: () => 'temas', partial: ''));
    try {
      final list = parseThemes(await text.write(device: _textDevice(model), model: downloader.file(model.main), work: paths.fresh('texto'), messages: themesMessages(subject, count), maxTokens: 1200, temperature: 1), count);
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

  /// Salva uma cópia e devolve o caminho completo.
  Future<String> save(Film v) async => Native.copyTo(paths.video(v.id), await saveFolder, safeFileName(v.title, 'mp4'));
  Future<void> reveal(Film v) => Native.reveal(paths.video(v.id));
  Future<void> delete(Film v) async {
    await db.removeVideo(v.id);
    final d = paths.folder(v.id);
    if (d.existsSync()) d.deleteSync(recursive: true);
  }
}

final studioProvider = NotifierProvider<Studio, Work>(Studio.new);
