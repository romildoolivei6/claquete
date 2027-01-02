import 'dart:convert';
import 'dart:io';

import 'package:claquete/ai/engines.dart';
import 'package:claquete/ai/models.dart';
import 'package:claquete/data/agenda.dart';
import 'package:claquete/data/models.dart';
import 'package:claquete/data/state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  late Directory engines;
  setUp(() {
    mockPlugins();
    downloadsDir = Directory.systemTemp.createTempSync('baixadas').path;
  });

  Future<(ProviderContainer, Studio)> start({String video = '', String gpus = '', String wrong = 'false', String? answer, Map<String, String> settings = const {'ready': '1'}, List<String> models = const ['fast-q6', 'gemma-e2b'], int ramMb = 16000}) async {
    engines = fakeEngines(video: video, gpus: gpus, wrong: wrong, answer: answer);
    final b = await testBoot(settings: settings, on: device(ramMb: ramMb, libDir: engines.path)), c = containerFor(b);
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

  String log(String name) => File('${engines.path}/$name').existsSync() ? File('${engines.path}/$name').readAsStringSync() : '';

  group('computador', () {
    test('lê as placas do motor e separa embutidas e emuladas', () {
      final g = Gpu.parse('Available devices:\n$rtx\n$uhd\n  Vulkan2: llvmpipe (LLVM 19.1, 256 bits) (16000 MiB, 16000 MiB free)');
      expect(g.map((x) => (x.id, x.vramMb, x.integrated, x.software)), [('Vulkan0', 12288, false, false), ('Vulkan1', 16000, true, false), ('Vulkan2', 16000, false, true)]);
    });
    test('a recomendação acompanha a placa e a memória', () {
      String? best(int vram, {int ram = 32000}) => device(ramMb: ram).using(gpu: Gpu('v', 'x', vram)).best(ModelKind.video)?.id;
      expect((best(4096), best(8192), best(12288), best(8192, ram: 8000)), ('fast-q6', 'fast-q6', 'fast-q8', 'fast-q6'));
      expect(device(ramMb: 7900).best(ModelKind.video)!.id, 'fast-q6');
      expect(device(ramMb: 16000).best(ModelKind.video)!.id, 'fast-q6');
      expect(device(ramMb: 32000).best(ModelKind.video)!.id, 'fast-q6', reason: 'no processador, o maior só demora mais');
      expect(device(ramMb: 3900).best(ModelKind.video), isNull);
    });
    test('a qualidade não cai em computador fraco: só o tempo cresce', () async {
      final (c, s) = await start(gpus: rtx);
      await s.refreshGpus();
      await c.read(settingsProvider.notifier).set('tested', jsonEncode({'CPU': 1, 'Vulkan0': 0.005}));
      expect((s.gpu!.id, s.gradeOf(plan)), ('Vulkan0', Grade.high));
      final fast = s.estimateSeconds(plan);
      await c.read(settingsProvider.notifier).set('tested', jsonEncode({'CPU': 4, 'Vulkan0': 9}));
      expect((s.gpu, s.gradeOf(plan)), (null, Grade.high));
      expect(s.estimateSeconds(plan), greaterThan(fast * 50));
    });
  });

  group('teste da placa', () {
    test('imagem igual: mede, compara e guarda', () async {
      final (c, s) = await start(gpus: rtx);
      await s.refreshGpus();
      await s.checkCard();
      expect(s.tested.keys, {'CPU', 'Vulkan0'});
      expect(s.broken, isEmpty);
      expect(c.read(settingsProvider)['checked'], '1');
      expect(await s.db.videos(), isEmpty);
      final before = log('pedidos.txt').length;
      await s.checkCard();
      expect(log('pedidos.txt').length, before, reason: 'só confere sozinho uma vez');
    });
    test('imagem errada tira a placa do automático', () async {
      final (_, s) = await start(gpus: rtx, wrong: 'true');
      await s.refreshGpus();
      expect(s.gpu!.id, 'Vulkan0');
      await s.testCards();
      expect(s.broken, ['Vulkan0']);
      expect(s.tested.keys, {'CPU'});
      expect(s.gpu, isNull);
    });
    test('errada só no modo rápido mantém o modo seguro', () async {
      final (c, s) = await start(gpus: rtx, wrong: r'[ -z "$GGML_VK_DISABLE_COOPMAT" ]');
      await s.refreshGpus();
      await s.testCards();
      expect(s.tested.keys, contains('Vulkan0'));
      expect(c.read(settingsProvider)['fast_Vulkan0'], '0');
    });
    test('comparação de imagens', () {
      final a = [for (var i = 0; i < 4096; i++) i ~/ 17], b = [for (final x in a) x + (x.isEven ? 6 : 0)], c = [for (var i = 0; i < 4096; i++) (i * i ~/ 7) % 251];
      expect(similarity(a, a), closeTo(1, 1e-9));
      expect(similarity(a, b), greaterThan(0.95));
      expect(similarity(a, c).abs(), lessThan(0.3));
    });
  });

  group('conversa', () {
    test('ideia vira roteiro, e pode gerar cria o vídeo', () async {
      final (c, s) = await start();
      await s.send('Um cachorro caramelo super-herói, vertical');
      final id = c.read(openProjectProvider)!;
      final d = (await s.db.project(id))!.draft;
      expect((d.title, d.scenes.length, d.shape), ('O Caramelo Voador', 3, Shape.tall));
      await s.send('pode gerar');
      final v = (await s.db.videos()).single, files = s.paths.folder(v.id).listSync().map((f) => f.uri.pathSegments.last).toSet();
      expect(v.height, greaterThan(v.width));
      expect(files, containsAll(['video.mp4', 'capa.jpg', 'cena_01.mp4', 'cena_03.mp4', 'fim_03.png']));
      expect(log('prompts.txt'), contains('The same caramel-colored mongrel dog'));
      expect(log('prompts.txt'), startsWith('Cinematic live-action film. A caramel'));
      expect(log('pedidos.txt').split('\n').first, allOf(contains('--steps 3'), contains('--sigmas 1,0.757,0.522,0'), contains('--backend cpu'), contains('--max-ram 8.6'), contains('--taesd')));
      expect((await s.db.messages(id)).last.role, 'task');
      expect(nativeCalls.where((m) => m.method == 'guard'), isNotEmpty, reason: 'os motores terminam junto com o aplicativo');
    });
    test('prompt pronto não passa pelo roteirista, só pela tradução', () async {
      final (c, s) = await start();
      await s.send('Cena 1: um gato dorme no sofá\nCena 2: A cat wakes up in the morning light and stretches', ready: true);
      final id = c.read(openProjectProvider)!;
      var d = (await s.db.project(id))!.draft;
      expect(d.scenes.map((x) => x.prompt.isEmpty), [true, false]);
      await s.generate(id, d);
      d = (await s.db.project(id))!.draft;
      expect(d.scenes.first.prompt, startsWith('A fluffy gray cat'), reason: 'a tradução fica guardada');
      expect(d.scenes.first.text, 'um gato dorme no sofá');
      expect(log('prompts.txt'), contains('A cat wakes up'));
    });
    test('sem roteirista, pede o modelo e aceita usar o texto', () async {
      final (c, s) = await start(models: ['fast-q6']);
      await s.send('Um barco no mar');
      final id = c.read(openProjectProvider)!;
      expect((await s.db.messages(id)).last.role, 'model');
      await s.retry(id, ready: true);
      await s.generate(id, (await s.db.project(id))!.draft);
      expect((await s.db.videos()).length, 1);
      expect(log('prompts.txt'), startsWith('Cinematic live-action film. Um barco no mar. Natural'));
    });
    test('recusa nudez', () async {
      final (c, s) = await start();
      await s.send('uma mulher nua');
      final m = (await s.db.messages(c.read(openProjectProvider)!)).last;
      expect(m.content, contains('Não crio'));
      expect(m.draft, isNull);
    });
  });

  group('criação', () {
    test('cenas ligadas começam no último quadro da anterior, e a trilha entra no fim', () async {
      final (c, s) = await start();
      final id = await s.db.createProject('x'), music = File('${engines.path}/trilha.mp3')..writeAsStringSync('x'), photo = File('${engines.path}/foto.jpg')..writeAsStringSync('x');
      await s.generate(id, plan.withFields({'linked': true, 'music': music.path, 'image': photo.path}));
      final calls = log('pedidos.txt').trim().split('\n');
      expect(calls.first, contains('-i ${s.paths.cache}/video/foto.png'));
      expect(calls.last, contains('fim_01.png'));
      expect(log('montagem.txt'), allOf(contains('-start_number 1 '), isNot(contains('-start_number 5')), contains('measured_I=-20.10'), contains(music.path), contains('afade=t=out')));
    });
    test('refazer uma cena aproveita as outras', () async {
      final (c, s) = await start();
      final old = await addVideo(c.read(bootProvider));
      final v = (await s.redoScene(old, 1, 'Neve na janela'))!;
      expect(log('pedidos.txt').trim().split('\n').length, 1);
      expect(File(s.paths.scene(v.id, 0)).readAsStringSync(), startsWith('original cena_01.mp4'));
      expect((v.width, v.height), (832, 480), reason: 'a cena nova sai do tamanho das outras');
      expect(File(s.paths.scene(v.id, 1)).readAsStringSync(), isNot(contains('original')));
      expect((v.params.scenes[1].text, v.params.scenes[0].text), ('Neve na janela', 'Um café fumegante'));
      expect(File(s.paths.video(old.id)).readAsStringSync(), startsWith('original video.mp4'));
    });
    test('trocar a trilha não cria imagens de novo', () async {
      final (c, s) = await start();
      final old = await addVideo(c.read(bootProvider)), music = File('${engines.path}/m.mp3')..writeAsStringSync('x');
      expect((await s.changeMusic(old, music.path))!.params.music, music.path);
      expect(log('pedidos.txt'), isEmpty);
    });
    test('falta de memória vira uma mensagem clara e não deixa restos', () async {
      final (_, s) = await start(gpus: rtx, video: 'echo "ggml_vulkan: Device memory allocation failed: ErrorOutOfDeviceMemory" >&2; exit 1');
      await s.refreshGpus();
      final id = await s.db.createProject('x');
      expect(await s.generate(id, plan), isNull);
      final t = (await s.db.tasks()).single;
      expect(t.status, 'failed');
      expect(t.error, contains('placa de vídeo'));
      expect(s.paths.folder(t.id).existsSync(), isFalse);
    });
    test('cancelar encerra o motor', () async {
      final (c, s) = await start(video: 'sleep 30');
      final id = await s.db.createProject('x'), clock = Stopwatch()..start(), going = s.generate(id, plan);
      while (c.read(studioProvider).progress.fraction < 0.1) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      s.cancelGeneration();
      expect(await going, isNull);
      expect(clock.elapsed.inSeconds, lessThan(10));
      expect((await s.db.tasks()).single.status, 'cancelled');
    });
    test('progresso lido das mensagens do motor', () {
      final r = SceneReader(3);
      expect(r.read('  |====>  | 120/825 - 1.20GB/s'), isNull);
      expect(r.read('  |====>  | 1/3 - 12.10s/it')!.fraction, closeTo(0.303, 0.01));
      expect(r.read('  |====>  | 3/3 - 12.10s/it')!.fraction, closeTo(0.75, 0.01));
      expect(r.pace, 12.1);
      expect(r.read('[I] sample completed in 36.30 s')!.label, 'Montando os quadros');
      expect(r.read('  |====>  | 2/4 - 3.10s/it')!.fraction, closeTo(0.87, 0.01));
    });
  });

  group('calendário', () {
    final today = DateTime.now();
    Plan p(String theme, {bool ready = false, int minute = 0, DateTime? day, String id = 'p'}) => Plan(id: id, theme: theme, day: day ?? DateTime(today.year, today.month, today.day), minute: minute, ready: ready, scenes: 3, options: const Draft(seconds: 2, shape: Shape.tall), createdAt: 1);
    test('no dia, escreve o roteiro, cria o vídeo e salva na pasta', () async {
      final (c, s) = await start();
      await s.db.savePlans([p('A vida das abelhas')]);
      await s.tick();
      final r = (await s.db.runs()).single, v = (await s.db.videos()).single;
      expect((r.status, r.videoId, r.day), ('completed', v.id, dayKey(today)));
      expect(v.params.scenes.length, 3);
      expect(Directory(downloadsDir).listSync().length, 1);
      expect((await s.db.messages(r.projectId)).map((m) => m.role), ['user', 'assistant', 'task']);
      await s.tick();
      expect((await s.db.videos()).length, 1, reason: 'uma vez só');
      expect(nativeCalls.where((m) => m.method == 'schedule'), isNotEmpty);
    });
    test('um de cada vez, na ordem, e futuros esperam', () async {
      final (c, s) = await start();
      await s.db.savePlans([p('Cena 1: a boat on the sea', ready: true, minute: 1, id: 'b'), p('a cat in the house', ready: true, id: 'a'), p('futuro', day: DateTime(today.year, today.month, today.day + 3), id: 'c')]);
      await s.tick();
      expect((await s.db.runs()).map((r) => r.planId), ['a']);
      await s.tick();
      await s.tick();
      expect((await s.db.runs()).map((r) => r.planId).toSet(), {'a', 'b'});
    });
    test('sem modelo, o dia fica com o motivo e dá para tentar de novo', () async {
      final (c, s) = await start(models: ['fast-q6']);
      await s.db.savePlans([p('A vida das abelhas')]);
      await s.tick();
      expect((await s.db.runs()).single.error, contains('roteiro'));
      fakeModel(c.read(bootProvider), 'gemma-e2b');
      await s.rerun('p', dayKey(today));
      while ((await s.db.runs()).single.status != 'completed') {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    });
    test('interrompido no meio é criado de novo ao abrir', () async {
      final (c, s) = await start();
      await s.db.savePlans([p('x')]);
      await s.db.saveRun(Run(planId: 'p', day: dayKey(today), status: 'running'));
      await s.db.cleanUp();
      expect((await s.db.runs()).single.status, 'retry');
      await s.tick();
      final r = (await s.db.runs()).single;
      expect((r.status, r.attempts), ('completed', 2));
    });
    test('depois de duas quedas, para de insistir', () async {
      final (_, s) = await start();
      await s.db.savePlans([p('x')]);
      await s.db.saveRun(Run(planId: 'p', day: dayKey(today), status: 'running', attempts: 2));
      await s.db.cleanUp();
      expect((await s.db.runs()).single.error, contains('duas vezes'));
      await s.tick();
      expect(await s.db.videos(), isEmpty);
    });
    test('sugere temas', () async {
      final (c, s) = await start();
      expect(await s.suggestThemes('natureza', 3), ['A vida das abelhas', 'Como nasce um arco-íris', 'O fundo do mar']);
      expect(c.read(studioProvider).composing, isNull);
    });
  });
}
