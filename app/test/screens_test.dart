import 'dart:io';
import 'dart:ui' as ui;

import 'package:claquete/ai/models.dart';
import 'package:claquete/data/agenda.dart';
import 'package:claquete/data/models.dart';
import 'package:claquete/data/state.dart';
import 'package:claquete/main.dart';
import 'package:claquete/ui/calendar.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers.dart';

/// Percorre as telas sem motor de verdade, em vários tamanhos de janela e de letra, e guarda imagens para conferir.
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
    if (icons.existsSync()) await (FontLoader('MaterialIcons')..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())))).load();
  });
  setUp(() {
    mockPlugins();
    downloadsDir = '/tmp';
  });

  const cards = [Adapter('NVIDIA GeForce RTX 3060', 12109, '32.0.15.6614'), Adapter('Intel(R) UHD Graphics 770', 128, '31.0.101.5333')];
  Future<(Boot, ProviderContainer)> open(WidgetTester t, {Map<String, String> settings = const {'ready': '1', 'theme': 'dark'}, List<String> models = const ['fast-q6', 'gemma-e2b'], Size size = const Size(1280, 800), Future<void> Function(Boot b)? fill}) async {
    t.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final b = (await t.runAsync(() async {
      final b = await testBoot(settings: settings, on: device(cards: cards));
      for (final m in models) {
        fakeModel(b, m);
      }
      await fill?.call(b);
      return b;
    }))!;
    await t.pumpWidget(RepaintBoundary(key: const Key('tela_toda'), child: claquete(b)));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 250)));
    await t.pump(const Duration(milliseconds: 400));
    addTearDown(() async {
      await t.pumpWidget(const SizedBox());
    });
    return (b, ProviderScope.containerOf(t.element(find.byType(MaterialApp))));
  }

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 4; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
      await t.pump(const Duration(milliseconds: 300));
    }
  }

  Future<void> shot(WidgetTester t, String name) async {
    await settle(t);
    await t.runAsync(() async {
      final image = await (t.renderObject(find.byKey(const Key('tela_toda'))) as RenderRepaintBoundary).toImage(), png = await image.toByteData(format: ui.ImageByteFormat.png);
      File('build/telas/$name.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync(png!.buffer.asUint8List());
    });
  }

  final now = DateTime.now(), today = DateTime(now.year, now.month, now.day);
  Future<void> fillAll(Boot b) async {
    final id = await b.db.createProject('O Caramelo Voador');
    await b.db.addMessage(id, 'user', 'Um cachorro caramelo que vira super-herói do bairro');
    final d = plan.withFields({'title': 'O Caramelo Voador'}).withScenes(const [Scene('Um cachorro caramelo põe uma capa vermelha no quintal, ao amanhecer.'), Scene('Ele corre pela rua e salva um gatinho preso em uma árvore.'), Scene('Os vizinhos aplaudem enquanto o sol se põe.')]);
    await b.db.saveDraft(id, d);
    await b.db.addMessage(id, 'assistant', 'Pensei nisto. Quer mudar algo ou posso gerar o vídeo?', draft: d);
    final v = await addVideo(b, project: id);
    await addVideo(b, title: 'Semente', w: 480, h: 832);
    final plans = [
      Plan(id: 'a', theme: 'A vida das abelhas', day: today, createdAt: 1),
      Plan(id: 'b', theme: 'Curiosidades do fundo do mar que quase ninguém conhece', day: today, minute: 1439, repeat: Repeat.weekly, createdAt: 2),
      Plan(id: 'c', theme: 'Como nasce um arco-íris', day: DateTime(today.year, today.month, today.day + 3), createdAt: 3),
    ];
    await b.db.savePlans(plans);
    await b.db.saveRun(Run(planId: 'a', day: dayKey(today), status: 'completed', projectId: id, videoId: v.id));
  }

  testWidgets('primeira abertura mostra o computador e a escolha', (t) async {
    await open(t, settings: const {'theme': 'light'}, models: const []);
    expect(find.text('NVIDIA GeForce RTX 3060'), findsOneWidget);
    expect(find.text('AMD Ryzen 5 5600'), findsOneWidget);
    expect(find.byKey(const Key('baixar')), findsOneWidget);
    await shot(t, '01-inicio');
    await t.ensureVisible(find.byKey(const Key('depois')));
    await t.tap(find.byKey(const Key('depois')));
    await settle(t);
    expect(find.text('O que vamos filmar?'), findsOneWidget);
    await shot(t, '02-vazio');
  });

  testWidgets('roteiro: dá para mudar cenas e ajustes', (t) async {
    final (b, c) = await open(t, fill: fillAll);
    final id = (await t.runAsync(b.db.projects))!.single.id;
    c.read(openProjectProvider.notifier).open(id);
    await shot(t, '03-roteiro');
    await t.tap(find.byKey(const Key('formato')));
    await settle(t);
    await t.tap(find.text('Em pé 9:16').last);
    await settle(t);
    expect((await t.runAsync(() => b.db.project(id)))!.draft.shape, Shape.tall);
    await t.tap(find.byKey(const Key('cena_1')));
    await settle(t);
    await t.enterText(find.byType(TextField).last, 'Ele voa sobre os telhados.');
    await t.tap(find.text('Salvar'));
    await settle(t);
    final d = (await t.runAsync(() => b.db.project(id)))!.draft;
    expect((d.scenes.length, d.scenes[1].text, d.scenes[1].prompt), (3, 'Ele voa sobre os telhados.', ''));
  });

  testWidgets('calendário: escolhe o dia, dá o tema e agenda', (t) async {
    final (b, c) = await open(t, fill: fillAll);
    c.read(sectionProvider.notifier).open(Section.calendar);
    await shot(t, '04-calendario');
    await t.tap(find.byKey(const Key('mes_depois')));
    await settle(t);
    final day = DateTime(today.year, today.month + 1, 10);
    await t.tap(find.byKey(Key('dia_${dayKey(day)}')));
    await settle(t);
    await t.tap(find.byKey(const Key('agendar')));
    await settle(t);
    await t.enterText(find.byKey(Key('tema_dia_${dayKey(day)}')), 'O dia em que a lua desceu para pescar');
    await shot(t, '05-agendar');
    await t.tap(find.byKey(const Key('salvar_tema')));
    await settle(t);
    final p = (await t.runAsync(b.db.plans))!.last;
    expect((p.theme, p.day), ('O dia em que a lua desceu para pescar', day));
    await shot(t, '06-agendado');
  });

  testWidgets('calendário: vários dias, um tema para cada', (t) async {
    final (b, c) = await open(t, settings: const {'ready': '1', 'theme': 'light'});
    c.read(sectionProvider.notifier).open(Section.calendar);
    await settle(t);
    await t.tap(find.byKey(const Key('varios')));
    await t.tap(find.byKey(const Key('mes_depois')));
    await settle(t);
    final days = [for (final n in [5, 10, 20]) DateTime(today.year, today.month + 1, n)];
    for (final d in days) {
      await t.tap(find.byKey(Key('dia_${dayKey(d)}')));
      await t.pump();
    }
    await shot(t, '07-varios-dias');
    await t.tap(find.byKey(const Key('dar_temas')));
    await settle(t);
    for (final (i, d) in days.indexed) {
      await t.enterText(find.byKey(Key('tema_dia_${dayKey(d)}')), 'Tema ${i + 1}');
    }
    await shot(t, '08-varios-temas');
    await t.tap(find.byKey(const Key('salvar_tema')));
    await settle(t);
    expect((await t.runAsync(b.db.plans))!.map((p) => (p.theme, p.day)), [for (final (i, d) in days.indexed) ('Tema ${i + 1}', d)]);
  });

  testWidgets('dias que passaram não aceitam temas', (t) async {
    final (_, c) = await open(t);
    c.read(sectionProvider.notifier).open(Section.calendar);
    await settle(t);
    await t.tap(find.byKey(const Key('mes_antes')));
    await settle(t);
    await t.tap(find.byKey(Key('dia_${dayKey(DateTime(today.year, today.month - 1, 10))}')));
    await settle(t);
    expect(find.byKey(const Key('agendar')), findsNothing);
    expect(find.text('Nada foi marcado neste dia.'), findsOneWidget);
  });

  testWidgets('todas as partes cabem em janela pequena com letra grande', (t) async {
    final (b, c) = await open(t, size: const Size(980, 640), settings: const {'ready': '1', 'theme': 'light', 'zoom': '1.4'}, fill: fillAll);
    c.read(openProjectProvider.notifier).open((await t.runAsync(b.db.projects))!.single.id);
    for (final s in Section.values) {
      c.read(sectionProvider.notifier).open(s);
      await settle(t);
      expect(t.takeException(), isNull, reason: s.name);
      await shot(t, 'p-${s.name}');
    }
  });

  testWidgets('calendário em janela estreita: o dia abre por cima', (t) async {
    final (_, c) = await open(t, size: const Size(1100, 700), settings: const {'ready': '1', 'theme': 'light'}, fill: fillAll);
    c.read(sectionProvider.notifier).open(Section.calendar);
    await shot(t, '12-estreito');
    expect(find.byKey(const Key('agendar')), findsNothing);
    await t.tap(find.byKey(Key('dia_${dayKey(today)}')));
    await shot(t, '13-estreito-dia');
    expect(find.byKey(const Key('agendar')), findsOneWidget);
    await t.tap(find.byKey(const Key('agendar')));
    await settle(t);
    await t.enterText(find.byKey(Key('tema_dia_${dayKey(today)}')), 'Meio escrito');
    await t.tap(find.byTooltip('Fechar'));
    await settle(t);
    await t.tap(find.byKey(const Key('agendar')));
    await settle(t);
    expect(find.text('Meio escrito'), findsOneWidget, reason: 'o rascunho do tema continua lá');
  });

  testWidgets('criação que parou: continuar, montar e refazer', (t) async {
    final png = (await t.runAsync(() => File('assets/teste/cena.png').existsSync() ? File('assets/teste/cena.png').readAsBytes() : Future.value(Uint8List(0))))!;
    final (b, c) = await open(t, settings: const {'ready': '1', 'theme': 'light'}, fill: (b) async {
      final id = await b.db.createProject('O Caramelo Voador'), d = plan.withFields({'grade': 'draft', 'notes': ['Cena 2: as cores piscam. Tentei duas vezes; refaça a cena ou mude a descrição dela.']});
      await b.db.addMessage(id, 'user', 'Um café na chuva');
      await b.db.saveTask(GenTask(id: 'meio', projectId: id, status: 'failed', error: 'Acabou a memória da placa de vídeo.', request: d, createdAt: 1));
      b.paths.folder('meio').createSync(recursive: true);
      for (final f in [b.paths.scene('meio', 0), b.paths.still('meio', 0)]) {
        File(f).writeAsBytesSync(png);
      }
      await b.db.addMessage(id, 'task', '', taskId: 'meio');
      final v = await addVideo(b, project: id, params: d, w: 512, h: 288);
      await b.db.saveTask(GenTask(id: v.id, projectId: id, status: 'completed', request: d, createdAt: 2));
      await b.db.addMessage(id, 'task', '', taskId: v.id);
    });
    c.read(openProjectProvider.notifier).open((await t.runAsync(b.db.projects))!.single.id);
    await shot(t, '14-video-com-aviso');
    expect(find.byKey(const Key('avisos')), findsOneWidget);
    expect(find.byKey(const Key('melhorar')), findsOneWidget);
    await t.tap(find.byKey(const Key('refazer')));
    await settle(t);
    await t.enterText(find.byKey(const Key('texto_cena')), 'Um café com leite');
    await t.tap(find.byKey(const Key('tira_1')).last);
    await settle(t);
    await t.tap(find.byKey(const Key('tira_0')).last);
    await settle(t);
    expect(find.text('Um café com leite'), findsOneWidget, reason: 'o que foi escrito não se perde ao olhar outra cena');
    await shot(t, '15-refazer');
    await t.tap(find.text('Voltar'));
    await settle(t);
    await t.drag(find.byType(ListView).last, const Offset(0, 500));
    await shot(t, '16-parou');
    expect(find.byKey(const Key('continuar_criacao')), findsOneWidget);
    expect(find.byKey(const Key('montar_prontas')), findsOneWidget);
  });

  testWidgets('biblioteca, modelos e configurações', (t) async {
    final (_, c) = await open(t, fill: fillAll);
    for (final (s, n) in [(Section.videos, '09-videos'), (Section.models, '10-modelos'), (Section.settings, '11-configuracoes')]) {
      c.read(sectionProvider.notifier).open(s);
      await shot(t, n);
    }
    expect(find.textContaining('driver 32.0.15.6614'), findsOneWidget);
    expect(find.text('Automático'), findsWidgets);
  });

  testWidgets('calendário desenha qualquer mês', (t) async {
    final (_, c) = await open(t);
    c.read(sectionProvider.notifier).open(Section.calendar);
    await settle(t);
    for (var i = 0; i < 14; i++) {
      await t.tap(find.byKey(const Key('mes_depois')));
      await t.pump();
      expect(t.takeException(), isNull);
    }
    final d = DateTime(today.year, today.month + 14);
    expect(find.text('${months[d.month - 1]} de ${d.year}'), findsOneWidget);
  });
}
