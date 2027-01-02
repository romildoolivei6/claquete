import 'dart:convert';
import 'dart:io';

import 'package:claquete/ai/engines.dart';
import 'package:claquete/ai/models.dart';
import 'package:claquete/ai/writer.dart';
import 'package:claquete/data/agenda.dart';
import 'package:claquete/data/database.dart';
import 'package:claquete/data/models.dart';
import 'package:claquete/data/state.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'helpers.dart';

/// Um teste para cada problema que a auditoria de janeiro de 2027 encontrou, para ele não voltar.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  late Directory engines;
  setUp(() {
    mockPlugins();
    downloadsDir = Directory.systemTemp.createTempSync('baixadas').path;
  });

  Future<(ProviderContainer, Studio)> start({String video = '', String gpus = '', String? answer, List<String> models = const ['fast-q6', 'gemma-e2b'], Map<String, String> settings = const {'ready': '1'}}) async {
    engines = fakeEngines(video: video, gpus: gpus, answer: answer);
    final b = await testBoot(settings: settings, on: device(libDir: engines.path)), c = containerFor(b);
    for (final m in models) {
      fakeModel(b, m);
    }
    addTearDown(() async {
      await c.read(studioProvider.notifier).text.stop();
      c.dispose();
      await b.db.db.close();
      Directory(b.paths.docs).parent.deleteSync(recursive: true);
    });
    return (c, c.read(studioProvider.notifier));
  }

  List<String> calls() => File('${engines.path}/pedidos.txt').existsSync() ? File('${engines.path}/pedidos.txt').readAsStringSync().trim().split('\n') : const [];

  group('roteiro', () {
    test('três pedidos seguidos usam a mesma pasta do motor, que o Windows não deixa apagar', () async {
      final (c, s) = await start();
      await s.send('Um cachorro caramelo super-herói');
      final mark = File('${s.paths.cache}/texto/em-uso')..writeAsStringSync('x');
      await s.send('troca a cena 2 por uma praia');
      await s.send('troca a cena 3 por uma festa');
      expect(mark.existsSync(), isTrue);
      expect((await s.db.messages(c.read(openProjectProvider)!)).where((m) => m.role == 'error'), isEmpty);
    });
    test('mudar uma cena não mexe nas outras', () async {
      expect(scenesCited('troca a cena 2 por uma praia'), {1});
      expect(scenesCited('muda as cenas 1 e 3'), {0, 2});
      expect(scenesCited('deixa mais engraçado, com 3 cenas'), isEmpty);
      expect(scenesCited('põe uma cena nova depois da cena 2'), isEmpty);
      const now = Draft(title: 'Outro', scenes: [Scene('Uma mão na areia', 'x'), Scene('Uma praia', 'A beach')]);
      final d = keepOthers(plan, now, 'troca a cena 2 por uma praia');
      expect((d.title, d.scenes[0].text, d.scenes[1].text), ('Café na chuva', 'Um café fumegante', 'Uma praia'));
    });
    test('pasta de trabalho presa não impede a criação', () async {
      final (_, s) = await start();
      expect(s.paths.fresh('video').path, endsWith('video'));
    });
    test('só aprova quando a frase inteira é uma aprovação', () {
      for (final yes in ['pode gerar', 'Sim!', 'ficou ótimo', 'gostei, pode fazer', 'ta bom, gera aí', 'perfeito, pode criar o vídeo']) {
        expect(understand(yes, hasDraft: true).approved, isTrue, reason: yes);
      }
      for (final no in ['sim, mas sem chuva', 'não gostei', 'pode ser à noite', 'cria um gato também', 'gera com mais suspense', 'ok mas mais curto', 'legal, agora com um robô']) {
        expect(understand(no, hasDraft: true).approved, isFalse, reason: no);
      }
    });
    test('a duração pedida usa os segundos de cada cena deste computador', () async {
      final (c, s) = await start(settings: const {'ready': '1', 'last_seconds': '3'});
      await s.send('um vídeo de 12 segundos sobre o mar');
      expect(File('${engines.path}/resposta.txt').existsSync(), isTrue);
      expect(understand('um vídeo de 12 segundos sobre o mar', sceneSeconds: 3).scenes, 4);
      await s.send('um vídeo de 3 minutos sobre o mar');
      expect((await s.db.messages(c.read(openProjectProvider)!)).last.content, contains('12 cenas'));
    });
    test('filtro não confunde futebol nem bebê com nudez', () {
      expect(refuses('uma pelada de futebol na rua'), isFalse);
      expect(refuses('chá de bebê, sexo masculino'), isFalse);
      expect(refuses('mulher pelada na praia'), isTrue);
      expect(refuses('cena de sexo'), isTrue);
    });
    test('o texto final também passa pelo filtro', () async {
      final (_, s) = await start();
      final id = await s.db.createProject('x');
      expect(await s.generate(id, plan.withScenes(const [Scene('uma praia', 'a naked woman on the beach')])), isNull);
      expect(calls(), isEmpty);
    });
    test('pedido que esperava o roteirista é atendido ao terminar o download', () async {
      final (c, s) = await start(models: ['fast-q6']);
      await s.send('Um barco no mar');
      final id = c.read(openProjectProvider)!;
      expect((await s.db.messages(id)).last.role, 'model');
      fakeModel(c.read(bootProvider), 'gemma-e2b');
      await s.download([modelById('gemma-e2b')!]);
      await s.retry(id);
      expect((await s.db.project(id))!.draft.scenes, hasLength(3));
    });
    test('as cenas já traduzidas acompanham a próxima, para o personagem não mudar', () {
      final m = translateMessages('Ele volta para casa', 'x', before: ['A boy with a red hat']);
      expect(m.last['content'], allOf(contains('A boy with a red hat'), contains('Ele volta para casa')));
      expect(m.first['content'], contains('word for word'));
    });
  });

  group('cenas que não se perdem', () {
    const third = r'''[ "$(wc -l < "$(dirname "$0")/../pedidos.txt")" -ge 2 ] && [ ! -f "$(dirname "$0")/../pronto" ] && { echo "erro qualquer" >&2; exit 1; }''';
    test('falha no meio guarda o que ficou pronto e continua dali', () async {
      final (_, s) = await start(video: third);
      final id = await s.db.createProject('x');
      expect(await s.generate(id, plan), isNull);
      final t = (await s.db.tasks()).single;
      expect(s.finishedScenes(t), [0]);
      final ready = File(s.paths.scene(t.id, 0)).readAsStringSync(), before = calls().length;
      File('${engines.path}/pronto').createSync();
      final v = (await s.resume(t))!;
      expect(calls().length - before, 1, reason: 'só a cena que faltava');
      expect(File(s.paths.scene(v.id, 0)).readAsStringSync(), ready);
      expect(v.params.seed, t.request.seed);
      expect(s.paths.folder(t.id).existsSync(), isFalse, reason: 'as sobras saem');
    });
    test('dá para montar só com as prontas', () async {
      final (_, s) = await start(video: third);
      final id = await s.db.createProject('x');
      await s.generate(id, plan);
      final before = calls().length, v = (await s.joinFinished((await s.db.tasks()).single))!;
      expect((v.params.scenes.length, v.durationMs, calls().length - before), (1, 2000, 0));
    });
    test('pedidos da versão 1.0 continuam valendo', () {
      final d = plan.withFields({'redo': {'video': 'a', 'scene': 1}});
      expect(d.kept, {0: 0});
      expect(plan.withFields({'redo': {'video': 'a', 'scene': -1}}).kept, {0: 0, 1: 1});
      expect(plan.kept, isEmpty);
    });
    test('limpeza só apaga pastas sem dono', () async {
      final (c, s) = await start(video: third);
      final v = await addVideo(c.read(bootProvider)), id = await s.db.createProject('x');
      await s.generate(id, plan);
      final t = (await s.db.tasks()).single;
      s.paths.folder('perdida').createSync();
      s.paths.sweep(await s.db.folders());
      expect([s.paths.folder('perdida'), s.paths.folder(v.id), s.paths.folder(t.id)].map((f) => f.existsSync()), [false, true, true]);
    });
  });

  group('conferência', () {
    test('cores piscando: tenta de novo e, se continuar, avisa', () async {
      final (_, s) = await start(video: 'marca=pisca');
      final id = await s.db.createProject('x'), v = (await s.generate(id, plan))!;
      expect(calls(), hasLength(4));
      expect(v.params.notes, [contains('Cena 1: as cores piscam'), contains('Cena 2')]);
    });
    test('se a segunda tentativa fica boa, vale ela e não há aviso', () async {
      final (_, s) = await start(video: r'[ "$(wc -l < "$(dirname "$0")/../pedidos.txt")" -eq 1 ] && marca=pisca');
      final id = await s.db.createProject('x'), v = (await s.generate(id, plan))!;
      expect(calls(), hasLength(3));
      expect(v.params.notes, isEmpty);
      expect(File(s.paths.scene(v.id, 0)).readAsStringSync(), isNot(contains('pisca')));
    });
    test('o que conta como defeito', () {
      List<int> video(int Function(int f) color) => [for (var f = 0; f < 24; f++) ...List.filled(3072, color(f))];
      expect(Look.read(video((f) => 90 + f)).trouble, isNull);
      expect(Look.read(video((f) => f < 12 ? 40 : 200)).trouble, isNotNull, reason: 'um corte seco no meio de uma cena é defeito');
      expect(Look.read(video((f) => f.isEven ? 0 : 200)).trouble, contains('piscam'));
      expect(Look.read(video((f) => f < 12 ? 0 : 1)).trouble, contains('preta'));
      expect(Look.read(video((f) => 90)).trouble, contains('parada'));
      expect(Look.read(video((f) => 100 + (f % 6 < 3 ? f % 6 : 6 - f % 6) * 16)).trouble, contains('piscam'), reason: 'brilho que sobe e desce várias vezes por segundo');
    });
    test('falta de memória na placa: tenta pelo caminho leve antes de desistir', () async {
      final (c, s) = await start(gpus: rtx, video: r'echo "$*" > /dev/null; grep -q -- "--taesd" <(tail -1 "$(dirname "$0")/../pedidos.txt") || { echo "ErrorOutOfDeviceMemory" >&2; exit 1; }', settings: {'ready': '1', 'tested': jsonEncode({'CPU': 1, 'Vulkan0': 0.01})});
      await s.refreshGpus();
      await c.read(settingsProvider.notifier).set('tested', jsonEncode({'CPU': 1, 'Vulkan0': 0.01}));
      final id = await s.db.createProject('x'), v = await s.generate(id, plan.withFields({'grade': 'standard'}));
      expect(v, isNotNull);
      expect(calls().first, contains('--vae '));
      expect(calls()[1], contains('--taesd'));
    });
    test('motor mudo por tempo demais é encerrado', () async {
      final clock = Stopwatch()..start();
      await expectLater(Runner().run('/bin/sleep', ['20'], Directory.systemTemp, gpu: true, silence: const Duration(milliseconds: 300)), throwsA(isA<AiError>().having((e) => e.kind, 'kind', 'stuck')));
      expect(clock.elapsed.inSeconds, lessThan(5));
    });
    test('comparação da placa percebe cor trocada e quadro trocado', () {
      final a = [for (var f = 0; f < 3; f++) for (var i = 0; i < 64 * 64 * 3; i++) (i ~/ 50 + f) % 256];
      expect(samePictures(a, [for (final x in a) (x + 3).clamp(0, 255)]), isTrue);
      expect(samePictures(a, [for (final x in a) (x + 60).clamp(0, 255)]), isFalse, reason: 'mesma forma, outra cor');
      expect(samePictures(a, [...a.take(64 * 64 * 6), ...List.filled(64 * 64 * 3, 0)]), isFalse, reason: 'só o último quadro está errado');
    });
  });

  group('arquivo entregue', () {
    test('foto com % no nome não confunde o motor de montagem', () async {
      final (_, s) = await start();
      final id = await s.db.createProject('x'), photo = File('${engines.path}/minha%20foto.jpg')..writeAsStringSync('x');
      expect(await s.generate(id, plan.withFields({'image': photo.path})), isNotNull);
      expect(File('${engines.path}/montagem.txt').readAsStringSync(), allOf(contains('original.jpg'), isNot(contains('%20'))));
    });
    test('proporção exata em todos os formatos', () {
      expect([for (final s in Shape.values) Grade.standard.output(s)], unorderedEquals([(1280, 720), (720, 1280), (720, 720)]));
      expect([for (final s in Shape.values) Grade.high.output(s)], unorderedEquals([(1920, 1080), (1080, 1920), (1080, 1080)]));
      for (final s in [Shape.wide, Shape.tall]) {
        final (w, h) = Grade.draft.output(s);
        expect((w.isEven, h.isEven), (true, true));
        expect(w * 9 == h * 16 || h * 9 == w * 16, isTrue);
      }
    });
    test('volume: monta a correção com o que foi medido e ignora trilha muda', () {
      expect(Montage.loudnessFilter(const ['{', '"input_i" : "-20.10",', '"input_tp" : "-3.20",', '"input_lra" : "4.00",', '"input_thresh" : "-30.20",', '"target_offset" : "0.10"', '}']), allOf(contains('I=-14'), contains('measured_I=-20.10'), contains('offset=0.10')));
      expect(Montage.loudnessFilter(const ['"input_i" : "-inf",']), isEmpty);
      expect(Montage.loudnessFilter(const []), isEmpty);
    });
    test('modelos baixados sempre da mesma versão', () {
      for (final f in aiModels.expand((m) => m.files)) {
        expect(f.url, matches(RegExp(r'/resolve/[0-9a-f]{40}/')), reason: f.name);
      }
    });
  });

  group('calendário', () {
    final now = DateTime.now(), today = DateTime(now.year, now.month, now.day);
    Plan p(String id, {DateTime? day, Repeat repeat = Repeat.none}) => Plan(id: id, theme: 'a cat in the house', day: day ?? today, minute: 0, ready: true, repeat: repeat, options: const Draft(seconds: 2), createdAt: 1);
    test('em pausa nada é criado sozinho, mas a pessoa pode mandar criar', () async {
      final (_, s) = await start();
      await s.db.savePlans([p('a')]);
      await s.pauseCalendar(true);
      await s.tick();
      expect(await s.db.videos(), isEmpty);
      await s.rerun('a', dayKey(today));
      while ((await s.db.runs()).single.status != 'completed') {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(await s.db.videos(), hasLength(1));
    });
    test('tentar de novo vale para qualquer dia, não só o último', () {
      final old = DateTime(today.year, today.month, today.day - 9), plan = p('a', day: old, repeat: Repeat.daily);
      final list = due([plan], [Run(planId: 'a', day: dayKey(old), status: 'retry'), Run(planId: 'a', day: dayKey(today), status: 'completed')], now);
      expect(list.map((x) => dayKey(x.$2)), contains(dayKey(old)));
    });
    test('cancelar um vídeo do calendário dá um descanso antes do próximo', () async {
      final (c, s) = await start(video: 'sleep 30');
      await s.db.savePlans([p('a'), p('b')]);
      final going = s.tick();
      while (c.read(studioProvider).progress.fraction < 0.1) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      s.cancelGeneration();
      await going;
      await s.tick();
      expect(await s.db.runs(), hasLength(1));
      expect(s.restUntil, isNotNull);
    });
    test('retomada aproveita a mesma conversa e as cenas prontas', () async {
      final (_, s) = await start();
      await s.db.savePlans([Plan(id: 'a', theme: 'Cena 1: a cat in the house\nCena 2: a dog in the yard', day: today, minute: 0, ready: true, options: const Draft(seconds: 2), createdAt: 1)]);
      final id = await s.db.createProject('x'), t = GenTask(id: 'meio', projectId: id, status: 'failed', request: plan.withFields({'grade': 'draft', 'seed': 5}), createdAt: 1);
      await s.db.saveTask(t);
      s.paths.folder('meio').createSync(recursive: true);
      for (final f in [s.paths.scene('meio', 0), s.paths.still('meio', 0), s.paths.last('meio', 0)]) {
        File(f).writeAsStringSync('quadros=48 tam=512x288');
      }
      await s.db.saveRun(Run(planId: 'a', day: dayKey(today), status: 'retry', projectId: id));
      await s.tick();
      final r = (await s.db.runs()).single;
      expect((r.status, r.projectId, r.attempts), ('completed', id, 2));
      expect(calls(), hasLength(1));
    });
  });

  test('os textos das licenças vão dentro do aplicativo', () async {
    for (final f in ['motores', 'LGPL-3', 'GPL-3']) {
      expect((await rootBundle.loadString('assets/licencas/$f.txt')).length, greaterThan(3000));
    }
  });

  group('dados', () {
    test('banco da versão 1.0 abre, ganha a coluna nova e deixa uma cópia', () async {
      sqfliteFfiInit();
      final dir = Directory.systemTemp.createTempSync('banco'), path = '${dir.path}/claquete.db';
      final old = await databaseFactoryFfiNoIsolate.openDatabase(path, options: OpenDatabaseOptions(version: 1, singleInstance: false, onCreate: (d, _) async {
        for (final sql in [
          'CREATE TABLE projects(id TEXT PRIMARY KEY, title TEXT NOT NULL, draft TEXT NOT NULL, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL)',
          'CREATE TABLE tasks(id TEXT PRIMARY KEY, project_id TEXT NOT NULL, status TEXT NOT NULL, error TEXT NOT NULL, request TEXT NOT NULL, created_at INTEGER NOT NULL)',
          'CREATE TABLE plans(id TEXT PRIMARY KEY, theme TEXT NOT NULL, day TEXT NOT NULL, minute INTEGER NOT NULL, repeat TEXT NOT NULL, ready INTEGER NOT NULL, scenes INTEGER NOT NULL, options TEXT NOT NULL, created_at INTEGER NOT NULL)',
          'CREATE TABLE runs(plan_id TEXT NOT NULL REFERENCES plans(id) ON DELETE CASCADE, day TEXT NOT NULL, status TEXT NOT NULL, project_id TEXT NOT NULL, video_id TEXT NOT NULL, error TEXT NOT NULL, PRIMARY KEY(plan_id, day))',
        ]) {
          await d.execute(sql);
        }
      }));
      await old.insert('plans', p0);
      await old.insert('runs', {'plan_id': 'a', 'day': '2027-01-01', 'status': 'running', 'project_id': '', 'video_id': '', 'error': ''});
      await old.close();
      AppDatabase.backUp(path);
      final db = await AppDatabase.open(path, factory: databaseFactoryFfiNoIsolate);
      await db.cleanUp();
      final r = (await db.runs()).single;
      expect((r.status, r.attempts, (await db.plans()).single.theme), ('retry', 1, 'tema'));
      await db.db.close();
      expect(dir.listSync().map((f) => f.uri.pathSegments.last), containsAll(['claquete-antes-da-versao-2.db', 'claquete-copia.db']));
      dir.deleteSync(recursive: true);
    });
    test('placas embutidas pelo nome', () {
      bool built(String n) => Adapter(n, 8000, '').integrated;
      for (final n in ['Intel(R) Arc(TM) Graphics', 'Intel(R) Arc(TM) 140V GPU (16GB)', 'Intel(R) Iris(R) Xe Graphics', 'AMD Radeon(TM) Graphics', 'AMD Radeon 780M']) {
        expect(built(n), isTrue, reason: n);
      }
      for (final n in ['Intel(R) Arc(TM) A770 Graphics', 'Intel(R) Arc(TM) B580 Graphics', 'NVIDIA GeForce RTX 4060', 'AMD Radeon RX 7800 XT']) {
        expect(built(n), isFalse, reason: n);
      }
    });
    test('a previsão usa o meio das últimas medidas', () async {
      final (c, s) = await start();
      await c.read(settingsProvider.notifier).set('speed_CPU_fast-q6_draft', '9.0 1.0 1.2');
      final slow = s.estimateSeconds(plan.withFields({'grade': 'draft'}));
      await c.read(settingsProvider.notifier).set('speed_CPU_fast-q6_draft', '1.2');
      expect(slow, s.estimateSeconds(plan.withFields({'grade': 'draft'})));
    });
  });
}

const p0 = {'id': 'a', 'theme': 'tema', 'day': '2027-01-01', 'minute': 540, 'repeat': 'none', 'ready': 0, 'scenes': 3, 'options': '{}', 'created_at': 1};
