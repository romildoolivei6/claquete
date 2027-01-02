import 'dart:io';
import 'dart:ui' as ui;

import 'package:claquete/ai/engines.dart';
import 'package:claquete/ai/models.dart';
import 'package:claquete/core/util.dart';
import 'package:claquete/data/agenda.dart';
import 'package:claquete/data/models.dart';
import 'package:claquete/data/state.dart';
import 'package:claquete/main.dart';
import 'package:claquete/ui/widgets.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers.dart';

const ask = 'Um cachorro caramelo que põe uma capa vermelha e vira o super-herói do bairro, em 3 cenas';
const hero = Draft(title: 'O Caramelo Voador', seconds: 3, grade: Grade.standard, seed: 7, scenes: [
  Scene('Um cachorro caramelo põe uma capa vermelha no quintal, de manhã.', 'x'), Scene('Ele corre pela rua do bairro, com a capa voando.', 'x'), Scene('Os vizinhos aplaudem enquanto o sol se põe.', 'x'),
]);

/// Telas do aplicativo de verdade em alta resolução, com projetos de exemplo e cenas criadas pelo motor do Claquete.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    for (final (family, files) in [('Barlow', ['Barlow-400', 'Barlow-500', 'Barlow-600', 'Barlow-700']), ('BarlowCondensed', ['BarlowCondensed-600', 'BarlowCondensed-700'])]) {
      final l = FontLoader(family);
      for (final f in files) {
        l.addFont(rootBundle.load('assets/fonts/$f.ttf'));
      }
      await l.load();
    }
    final icons = File('${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
    await (FontLoader('MaterialIcons')..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())))).load();
  });
  setUp(() {
    mockPlugins();
    downloadsDir = r'C:\Users\Voce\Downloads';
  });

  Uint8List pic(String name) => File('vitrine/$name.jpg').readAsBytesSync();
  Future<void> settle(WidgetTester t, [int n = 8]) async {
    for (var i = 0; i < n; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await t.pump(const Duration(milliseconds: 200));
    }
  }

  Future<void> shot(WidgetTester t, String name) async {
    await settle(t, 24);
    await t.runAsync(() async {
      final image = await t.renderObject<RenderRepaintBoundary>(find.byKey(const Key('tela_toda'))).toImage(pixelRatio: t.view.devicePixelRatio);
      File('build/vitrine/$name.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync((await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
    });
  }

  final now = DateTime.now(), today = DateTime(now.year, now.month, now.day);
  DateTime plus(int n) => DateTime(today.year, today.month, today.day + n);
  Future<Film> film(Boot b, String title, List<String> scenes, {String project = '', Draft d = hero, int w = 1280, int h = 720, int took = -1, int daysAgo = 0}) async {
    final probe = containerFor(b);
    if (took < 0) took = probe.read(studioProvider.notifier).estimateSeconds(d);
    probe.dispose();
    final v = Film(id: newId(), title: title, projectId: project, durationMs: d.totalSeconds * 1000, width: w, height: h, model: 'Wan 2.2 Rápido', params: d.withFields({'title': title}), size: d.totalSeconds * 1700000, tookS: took, createdAt: nowMs() - daysAgo * 86400000);
    b.paths.folder(v.id).createSync(recursive: true);
    File(b.paths.cover(v.id)).writeAsBytesSync(pic(scenes.first));
    File(b.paths.video(v.id)).writeAsStringSync('x');
    for (final (i, s) in scenes.indexed) {
      File(b.paths.still(v.id, i)).writeAsBytesSync(pic(s));
      File(b.paths.scene(v.id, i)).writeAsStringSync('x');
    }
    await b.db.insertVideo(v);
    return v;
  }

  const three = ['caramelo-1', 'caramelo-2', 'caramelo-3'];

  Future<(ProviderContainer, String, Boot)> open(WidgetTester t, {String theme = 'light', bool ready = true, bool draftOn = false, bool done = false, bool library = false, bool task = false, bool tall = false}) async {
    const d = Device(name: 'Meu computador', cpu: 'AMD Ryzen 5 5600', ramMb: 16000, ramFreeMb: 9000, freeMb: 210000, threads: 6, cores: 6, logical: 12, system: 'Windows 11 24H2 (26100)', features: 'AVX, AVX2', libDir: '/x');
    final (b, id) = (await t.runAsync(() async {
      final b = await testBoot(settings: {if (ready) 'ready': '1', 'theme': theme, 'gpus': '[]', 'checked': '1', 'calendar_paused': '0'}, on: d), id = await b.db.createProject(tall ? 'Barco de papel' : 'O Caramelo Voador');
      if (ready) {
        for (final m in ['fast-q6', 'gemma-e4b']) {
          fakeModel(b, m);
        }
      }
      if (draftOn || done || task) {
        await b.db.addMessage(id, 'user', ask);
        await b.db.saveDraft(id, hero);
        await b.db.addMessage(id, 'assistant', 'Pensei nisto. Quer mudar algo ou posso gerar o vídeo?', draft: hero);
      }
      if (task) {
        await b.db.saveTask(GenTask(id: 'agora', projectId: id, status: 'generating', request: hero, createdAt: nowMs()));
        await b.db.addMessage(id, 'task', '', taskId: 'agora');
      }
      if (tall) {
        final boat = hero.withFields({'shape': 'tall', 'style': 'Aquarela'}).withScenes(const [Scene('Um barquinho de papel branco flutua em uma poça azul.', 'x')]);
        final v = await film(b, 'Barco de papel', ['barco-de-papel'], project: id, d: boat, w: 720, h: 1280);
        await b.db.addMessage(id, 'user', 'Um barquinho de papel em uma poça azul, em aquarela, em pé, 1 cena');
        await b.db.saveTask(GenTask(id: v.id, projectId: id, status: 'completed', request: boat, createdAt: 1));
        await b.db.addMessage(id, 'task', '', taskId: v.id);
      }
      if (library) {
        for (final (i, x) in [('Semente', 'semente'), ('Floresta ao amanhecer', 'floresta'), ('Rua à noite', 'rua-a-noite'), ('O farol', 'formato-deitado'), ('A vida das abelhas', 'abelhas'), ('Café na chuva', 'cafe-na-chuva')].indexed) {
          await b.db.createProject(x.$1);
          await film(b, x.$1, [x.$2, x.$2], daysAgo: 7 - i, d: hero.withScenes(hero.scenes.take(2).toList()));
        }
        if (!tall) await film(b, 'Barco de papel', ['barco-de-papel'], d: hero.withFields({'shape': 'tall'}), w: 720, h: 1280, daysAgo: 1);
      }
      if (done) {
        final v = await film(b, 'O Caramelo Voador', three, project: id);
        await b.db.saveTask(GenTask(id: v.id, projectId: id, status: 'completed', request: hero, createdAt: 1));
        await b.db.addMessage(id, 'task', '', taskId: v.id);
      }
      if (library) {
        final all = await b.db.videos(), bees = all.firstWhere((v) => v.title == 'A vida das abelhas');
        await b.db.savePlans([
          Plan(id: 'a', theme: 'A vida das abelhas', day: today, minute: 0, createdAt: 1), Plan(id: 'b', theme: 'Como nasce um arco-íris', day: plus(2), createdAt: 2), Plan(id: 'c', theme: 'Curiosidades do fundo do mar', day: plus(4), repeat: Repeat.weekly, createdAt: 3),
          Plan(id: 'd', theme: 'Por que as folhas caem', day: plus(6), minute: 1080, createdAt: 4), Plan(id: 'e', theme: 'O caminho da água', day: plus(9), createdAt: 5), Plan(id: 'f', theme: 'Um dia no deserto', day: plus(13), createdAt: 6), Plan(id: 'g', theme: 'As cores do outono', day: plus(20), minute: 600, createdAt: 7),
        ]);
        await b.db.saveRun(Run(planId: 'a', day: dayKey(today), status: 'completed', projectId: id, videoId: bees.id));
      }
      return (b, id);
    }))!;
    t.view.physicalSize = const Size(1280, 800) * 3;
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    debugDisableShadows = false;
    await t.pumpWidget(RepaintBoundary(key: const Key('tela_toda'), child: claquete(b)));
    await settle(t);
    final c = ProviderScope.containerOf(t.element(find.byType(MaterialApp)));
    if (draftOn || done || task || tall) {
      c.read(openProjectProvider.notifier).open(id);
      await settle(t);
    }
    return (c, id, b);
  }

  void photo(String name, Future<void> Function(WidgetTester t) go) => testWidgets(name, (t) async {
        await go(t);
        await shot(t, name);
        final e = t.takeException();
        if (e != null) debugPrint('FALHA $name: $e');
        debugDisableShadows = true;
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 20));
      });
  Future<void> Function(WidgetTester) section(Section s, {String theme = 'light'}) => (t) async {
        final (c, _, _) = await open(t, theme: theme, library: true, done: true);
        c.read(sectionProvider.notifier).open(s);
      };

  photo('cq-inicio', (t) => open(t, ready: false));
  photo('cq-conversa', (t) => open(t));
  photo('cq-ideia', (t) async {
    await open(t);
    await t.enterText(find.byKey(const Key('mensagem')), ask);
  });
  photo('cq-roteiro', (t) => open(t, draftOn: true));
  photo('cq-roteiro-escuro', (t) => open(t, theme: 'dark', draftOn: true));
  photo('cq-gerando', (t) async {
    final (c, _, b) = await open(t, task: true);
    final s = c.read(studioProvider.notifier);
    await t.runAsync(() => s.previewFile.writeAsBytes(pic('caramelo-2')));
    // ignore: invalid_use_of_protected_member
    s.state = s.state.copy(generating: () => 'agora', progress: const Progress(0.52, 'Criando as imagens'), startedAt: nowMs() - 780000, scene: 2, scenes: 3, preview: 1);
  });
  photo('cq-pronto', (t) => open(t, done: true));
  photo('cq-pronto-escuro', (t) => open(t, theme: 'dark', done: true));
  photo('cq-conversa-escura', (t) async {
    await open(t, theme: 'dark', tall: true, library: true);
    await t.drag(find.byType(ListView).last, const Offset(0, 130));
  });
  photo('cq-refazer', (t) async {
    await open(t, done: true);
    await t.tap(find.byKey(const Key('refazer')));
    await settle(t);
    await t.tap(find.byKey(const Key('tira_1')).last);
  });
  for (final (name, theme) in [('cq-calendario', 'light'), ('cq-calendario-escuro', 'dark')]) {
    photo(name, section(Section.calendar, theme: theme));
    photo('$name-dia', (t) async {
      await section(Section.calendar, theme: theme)(t);
      await settle(t);
      await t.tap(find.byKey(Key('dia_${dayKey(today)}')));
    });
  }
  photo('cq-agendar', (t) async {
    await section(Section.calendar)(t);
    await settle(t);
    await t.tap(find.byKey(Key('dia_${dayKey(plus(11))}')));
    await settle(t);
    await t.tap(find.byKey(const Key('agendar')));
    await settle(t);
    await t.enterText(find.byKey(Key('tema_dia_${dayKey(plus(11))}')), 'Por que o céu muda de cor no fim da tarde');
  });
  photo('cq-videos', section(Section.videos));
  photo('cq-videos-escuro', section(Section.videos, theme: 'dark'));
  photo('cq-modelos', section(Section.models));
  photo('cq-config', section(Section.settings));

  testWidgets('marca', (t) async {
    for (final (name, theme) in [('logo-claquete', Brightness.light), ('logo-claquete-fundo-escuro', Brightness.dark)]) {
      t.view
        ..physicalSize = const Size(2048, 2048)
        ..devicePixelRatio = 1;
      await t.pumpWidget(RepaintBoundary(key: const Key('tela_toda'), child: Theme(data: ThemeData(brightness: theme), child: Directionality(textDirection: TextDirection.ltr, child: ColoredBox(color: theme == Brightness.dark ? const Color(0xFF0E1114) : Colors.transparent, child: const Center(child: Logo(size: 1600)))))));
      await shot(t, name);
    }
    t.view.reset();
  });
}
