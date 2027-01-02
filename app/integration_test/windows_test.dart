import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:claquete/ai/models.dart';
import 'package:claquete/data/agenda.dart';
import 'package:claquete/data/models.dart';
import 'package:claquete/data/state.dart';
import 'package:claquete/main.dart' as app;
import 'package:claquete/services/native.dart';
import 'package:claquete/ui/player.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

const shots = String.fromEnvironment('TELAS');

/// Percorre o aplicativo no Windows com tudo de verdade: janela, motores, modelos, vídeo, calendário e arquivos.
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized()..framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('da primeira abertura ao vídeo do calendário', timeout: const Timeout(Duration(minutes: 130)), (t) async {
    final errors = <String>[], old = FlutterError.onError;
    FlutterError.onError = (d) {
      errors.add(d.exceptionAsString());
      old?.call(d);
    };
    void say(String s) => debugPrint('CLAQUETE $s');
    await app.main();

    Future<void> wait([int ms = 900]) => t.pump(Duration(milliseconds: ms));
    String seen() => find.byType(Text).evaluate().map((e) => (e.widget as Text).data).whereType<String>().take(70).join(' | ');
    Future<void> until(bool Function() done, String what, {int s = 60}) async {
      final end = DateTime.now().add(Duration(seconds: s));
      while (!done()) {
        if (DateTime.now().isAfter(end)) fail('Não aconteceu: $what\nNa tela: ${seen()}');
        await t.pump(const Duration(milliseconds: 250));
      }
    }

    Future<void> shot(String name) async {
      await wait(700);
      final view = binding.renderViews.first, layer = view.debugLayer! as OffsetLayer, image = await layer.toImage(view.paintBounds), png = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$shots\\$name.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync(png!.buffer.asUint8List());
    }

    Future<void> tap(Finder f) async {
      await until(() => f.evaluate().isNotEmpty, '$f');
      await t.ensureVisible(f.first);
      await wait(400);
      await t.tap(f.first);
      await wait();
    }

    Future<void> key(String k) => tap(find.byKey(Key(k)));
    await until(() => find.byKey(const Key('baixar')).evaluate().isNotEmpty, 'primeira tela');
    final ref = ProviderScope.containerOf(t.element(find.byType(MaterialApp))), studio = ref.read(studioProvider.notifier), set = ref.read(settingsProvider.notifier);
    await until(() => studio.gpus != null, 'procura da placa de vídeo');
    final d = studio.device;
    say('computador: ${d.system}; ${d.cpu}, ${d.cores} núcleos, ${d.logical} linhas, ${d.features}; ${d.ramMb} MB, ${d.ramFreeMb} livres; placas no Windows ${d.cards.map((c) => '${c.name} ${c.vramMb} ${c.driver}').toList()}; no motor ${studio.gpus!.map((g) => '${g.id} ${g.name} ${g.vramMb}').toList()}');
    say('escolha: ${d.best(ModelKind.video)?.name}, ${d.best(ModelKind.text)?.name}');
    expect(d.cpu, isNotEmpty);
    expect(d.features, contains('AVX2'));
    await shot('01-inicio');

    // O modelo de vídeo recomendado e um roteirista menor, para o teste caber no tempo
    final clock = Stopwatch()..start();
    unawaited(studio.download([modelById('fast-q6')!, modelById('gemma-e2b')!]));
    await until(() => ref.read(studioProvider).got.values.any((n) => n > 40 << 20), 'download começar', s: 180);
    await shot('02-baixando');
    await key('entrar');
    await until(() => !ref.read(studioProvider).downloading, 'downloads', s: 2400);
    expect(ref.read(studioProvider).downloadError, isNull);
    say('modelos baixados e conferidos em ${clock.elapsed.inSeconds} s');

    Future<void> send(String text) async {
      await tap(find.byKey(const Key('mensagem')));
      await t.enterText(find.byKey(const Key('mensagem')), text);
      await wait(300);
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await wait(600);
    }

    // A ideia vira roteiro
    clock.reset();
    await send('Um cachorro caramelo que vira super-herói do bairro, 2 cenas');
    var id = ref.read(openProjectProvider)!;
    await until(() => ref.read(studioProvider).composing == null, 'roteiro', s: 900);
    var plan = (await studio.db.project(id))!.draft;
    expect(plan.scenes.length, 2, reason: seen());
    say('roteiro em ${clock.elapsed.inSeconds} s: ${plan.title}');
    for (final s in plan.scenes) {
      say('  cena: ${s.text} => ${s.prompt}');
    }
    await shot('03-roteiro');

    // Mudar o roteiro várias vezes seguidas, com o roteirista aberto: na versão 1.0, o segundo pedido falhava no Windows
    for (final change in ['deixa a história mais engraçada', 'troca a cena 2 por uma cena na praia']) {
      await send(change);
      await until(() => ref.read(studioProvider).composing == null, 'mudança no roteiro', s: 900);
      final bad = (await studio.db.messages(id)).where((m) => m.role == 'error').map((m) => m.content).toList();
      expect(bad, isEmpty, reason: change);
      say('"$change": ${(await studio.db.project(id))!.draft.scenes.map((s) => s.text).join(' | ')}');
    }
    plan = (await studio.db.project(id))!.draft;
    say('roteiro mudado: ${plan.scenes.map((s) => s.text).join(' | ')}');
    if (plan.scenes.length != 2) await studio.editScenes(id, plan.scenes.take(2).toList());
    plan = (await studio.db.project(id))!.draft;

    Future<Film> film(String what, Future<void> Function() go, {int s = 2400}) async {
      final before = (await studio.db.videos()).length, c = Stopwatch()..start();
      await go();
      await until(() => ref.read(studioProvider).generating != null, '$what começar');
      await until(() => ref.read(studioProvider).preview > 0 || !ref.read(studioProvider).busy, 'prévia', s: s);
      if (before == 0) await shot('04-gerando');
      await until(() => !ref.read(studioProvider).busy, what, s: s);
      final task = (await studio.db.tasks()).first;
      expect(task.status, 'completed', reason: task.error);
      say('$what em ${c.elapsed.inSeconds} s');
      return (await studio.db.videos()).first;
    }

    // A mesma conferência que o aplicativo faz, e o que ele avisou
    Future<void> check(Film v, String name) async {
      final look = await studio.montage.look(studio.device, File(studio.paths.video(v.id)), studio.paths.fresh('conferir'));
      say('conferência de $name: ${look.frames} quadros, ${look.width}x${look.height}, cor ${look.flicker.toStringAsFixed(1)}, som ${look.sound}, avisos ${v.params.notes}');
      expect(look.frames, closeTo(v.durationMs * 24 / 1000, 2));
      expect((look.width, look.height), (v.width, v.height));
      expect(look.trouble == null || v.params.notes.isNotEmpty, isTrue, reason: 'defeito sem aviso: ${look.trouble}');
    }

    void keep(Film v, String name) => File(studio.paths.video(v.id)).copySync('$shots\\$name.mp4');

    // Duas cenas ligadas, curtas, em rascunho
    await studio.editDraft(id, {'seconds': 2, 'grade': 'draft', 'linked': true});
    await wait();
    final first = await film('vídeo de 2 cenas de 2 s', () => key('gerar'));
    expect((first.width, first.height, first.durationMs), (512, 288, 4000));
    keep(first, 'video-roteiro');
    await check(first, 'roteiro');
    await until(() => find.byKey(Key('video_${first.id}')).evaluate().isNotEmpty, 'cartão');
    await shot('05-pronto');

    // Tocar e salvar sem sobrescrever
    await key('tocar');
    await wait(2500);
    final player = VideoBox.current!;
    expect(player.state.duration.inMilliseconds, closeTo(4000, 300));
    expect(player.state.width, 512);
    await until(() => player.state.position.inMilliseconds > 300, 'vídeo andar', s: 20);
    await shot('06-tocando');
    await player.pause();
    final folder = '${studio.paths.cache}\\Gravações';
    await set.set('save_dir', folder);
    await key('baixar_video');
    await wait(1200);
    await studio.save(first);
    expect(Directory(folder).listSync().length, 2);

    // Trilha sonora com nome acentuado, sem recriar as imagens
    final music = File('${studio.paths.cache}\\Canção d\'água.wav')..writeAsBytesSync(_tone());
    clock.reset();
    final withMusic = (await studio.changeMusic(first, music.path))!;
    say('trilha trocada em ${clock.elapsed.inSeconds} s');
    keep(withMusic, 'video-trilha');
    await check(withMusic, 'trilha');

    // Cancelar encerra o motor
    unawaited(studio.generate(id, plan.withFields({'seconds': 2, 'grade': 'draft'})));
    await until(() => ref.read(studioProvider).scene == 2 && ref.read(studioProvider).progress.fraction > 0.52, 'segunda cena da nova criação', s: 2400);
    await key('cancelar');
    await until(() => !ref.read(studioProvider).busy, 'cancelamento', s: 20);
    expect((await Process.run('tasklist', [])).stdout.toString(), isNot(contains('sd-cli')));

    // A primeira cena ficou guardada: continuar cria só a segunda
    final stopped = (await studio.db.tasks()).first;
    expect(studio.finishedScenes(stopped), [0]);
    await until(() => find.byKey(const Key('continuar_criacao')).evaluate().isNotEmpty, 'cartão de continuar');
    await shot('06b-parou');
    final resumed = await film('continuação da cena que faltava', () => key('continuar_criacao'));
    expect(resumed.params.scenes.length, 2);
    keep(resumed, 'video-continuado');
    await check(resumed, 'continuado');

    // Calendário: marcar pela tela e deixar o aplicativo criar sozinho
    await key('ir_calendar');
    await shot('07-calendario');
    final now = DateTime.now(), today = DateTime(now.year, now.month, now.day), later = DateTime(now.year, now.month + 1, 10);
    await key('mes_depois');
    await key('dia_${dayKey(later)}');
    await key('agendar');
    await t.enterText(find.byKey(Key('tema_dia_${dayKey(later)}')), 'A vida das abelhas');
    await wait();
    await shot('08-agendar');
    await key('salvar_tema');
    expect((await studio.db.plans()).single.day, later);
    final videos = (await studio.db.videos()).length;
    clock.reset();
    await studio.savePlans([Plan(id: 'agora', theme: 'Um barquinho de papel na chuva', day: today, minute: 0, scenes: 1, options: const Draft(shape: Shape.tall, grade: Grade.draft, seconds: 2, style: 'Aquarela'), createdAt: 1)]);
    Run? run;
    await until(() {
      unawaited(studio.db.runs().then((r) => run = r.firstOrNull));
      return run != null && run!.status != 'running';
    }, 'vídeo do calendário', s: 2400);
    expect(run!.status, 'completed', reason: run!.error);
    expect((await studio.db.videos()).length, videos + 1);
    expect(Directory(folder).listSync().length, 3, reason: 'o vídeo do calendário é salvo sozinho');
    final scheduled = (await studio.db.video(run!.videoId))!;
    say('vídeo do calendário em ${clock.elapsed.inSeconds} s: ${scheduled.title}, ${scheduled.width}x${scheduled.height}');
    keep(scheduled, 'video-calendario');
    await check(scheduled, 'calendario');
    await tap(find.text('Hoje'));
    await shot('09-calendario-pronto');

    // Todas as partes, nos dois temas
    for (final (section, name) in [(Section.videos, '10-videos'), (Section.models, '11-modelos'), (Section.settings, '12-configuracoes')]) {
      await key('ir_${section.name}');
      await shot(name);
    }
    await set.set('theme', 'dark');
    ref.read(sectionProvider.notifier).open(Section.calendar);
    await shot('13-calendario-escuro');
    ref.read(openProjectProvider.notifier).open(run!.projectId);
    ref.read(sectionProvider.notifier).open(Section.chat);
    await shot('14-conversa-escura');

    // Janela do sistema responde
    expect(await Native.startup(true), isTrue);
    expect(await Native.startup(false), isFalse);
    expect(await Native.downloads(), contains('Downloads'));
    await Native.schedule(later, keep: true);
    await Native.schedule(null, keep: false);
    await studio.text.stop();
    say('TUDO CERTO');
    FlutterError.onError = old;
    expect(errors, isEmpty);
  });
}

/// Um segundo e meio de som, para servir de trilha.
Uint8List _tone() {
  const n = 72000;
  final b = ByteData(44 + n * 2);
  for (final (i, s) in [(0, 'RIFF'), (8, 'WAVE'), (12, 'fmt '), (36, 'data')]) {
    for (var k = 0; k < 4; k++) {
      b.setUint8(i + k, s.codeUnitAt(k));
    }
  }
  b
    ..setUint32(4, 36 + n * 2, Endian.little)
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, 48000, Endian.little)
    ..setUint32(28, 96000, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little)
    ..setUint32(40, n * 2, Endian.little);
  for (var i = 0; i < n; i++) {
    b.setInt16(44 + i * 2, ((i ~/ 55) % 2 == 0 ? 6000 : -6000), Endian.little);
  }
  return b.buffer.asUint8List();
}
