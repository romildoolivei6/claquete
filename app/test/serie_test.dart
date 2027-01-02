import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:claquete/ai/shots.dart';
import 'package:claquete/ai/sound.dart';
import 'package:claquete/ai/writer.dart';
import 'package:claquete/data/models.dart';
import 'package:claquete/data/state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

const _script = '''Título: A Casa do Rio

Personagens:
- Vantor: 45 anos, barba grisalha, casaco preto. Voz grave e rouca.
- Marina – 28 anos, cabelo cacheado, capa amarela. Voz clara e firme.
- Narrador: voz lenta, de documentário.

CENA 1 – INT. CASA – NOITE
A chuva bate na janela. Marina entra devagar.
Câmera: aproximação lenta
NARRADOR: Três dias depois, ela voltou.
MARINA (com medo): Tem alguém aí?

CENA 2
Vantor sai da sombra, perto da lareira.
Vantor: "Você veio sozinha?" (pausa) "Que coragem."
Marina: Eu quero a chave.''';

Wav tone(double seconds, {int rate = 24000, int level = 6000, double quiet = 0}) {
  final q = (quiet * rate).round(), n = (seconds * rate).round();
  return Wav(rate, Int16List.fromList([...List.filled(q, 0), for (var i = 0; i < n; i++) i % 200 < 100 ? level : -level, ...List.filled(q, 0)]));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  setUp(mockPlugins);

  group('roteiro com falas', () {
    test('lê um episódio escrito pela pessoa', () {
      final d = readScript(_script, const Draft());
      expect(d.title, 'A Casa do Rio');
      expect(d.cast.map((c) => c.name), ['Vantor', 'Marina', 'Narrador']);
      expect((d.cast[0].look, d.cast[0].voice), ('45 anos, barba grisalha, casaco preto.', 'Voz grave e rouca.'));
      expect(d.scenes.length, 2);
      expect(d.scenes[0].text, allOf(contains('A chuva bate na janela'), contains('Câmera: aproximação lenta')), reason: 'indicação de câmera não é fala');
      expect(d.scenes[0].lines.map((l) => (l.who, l.tone, l.text)), [('NARRADOR', '', 'Três dias depois, ela voltou.'), ('MARINA', 'com medo', 'Tem alguém aí?')]);
      expect(d.scenes[1].lines.first.text, 'Você veio sozinha? Que coragem.');
      expect(d.visible(0).map((c) => c.name), ['Marina'], reason: 'o narrador não aparece');
      expect(d.visible(1).map((c) => c.name), ['Vantor', 'Marina']);
      expect(d.member('vantor')!.name, 'Vantor');
    });
    test('sem marcação de cena, cada parágrafo é uma cena e a fala fica nela', () {
      final d = readScript('Uma sala escura.\nHelena: Oi?\n\nO mar calmo ao amanhecer.', const Draft());
      expect(d.scenes.map((s) => (s.text, s.lines.length)), [('Uma sala escura.', 1), ('O mar calmo ao amanhecer.', 0)]);
      expect(d.cast.single.name, 'Helena');
      expect(readScript('A steaming cup of coffee on the table with rain in the window', const Draft()).scenes.single.prompt, isNotEmpty);
    });
    test('lê a resposta do roteirista, mesmo bagunçada', () {
      final d = parsePlan('**Título:** A Carta\nPersonagem: Ana | 30 anos, ruiva | suave\n**Cena 1:** Ana lê uma carta.\n**Prompt 1:** Cinematic film, Ana reads a letter\nFala: **Ana** (triste): "Ele nunca voltou."\nFala: Narrador: Ela sabia.\nCena 2: Ana sai na chuva.\nPrompt 2: Ana walks in the rain', const Draft())!;
      expect(d.scenes.map((s) => s.lines.map((l) => '${l.who}|${l.tone}|${l.text}').toList()), [['Ana|triste|Ele nunca voltou.', 'Narrador||Ela sabia.'], <String>[]]);
      expect(d.cast.map((c) => c.name), ['Ana', 'Narrador']);
      expect(parsePlan(formatPlan(d), const Draft())!.toJson(), d.toJson(), reason: 'o que o aplicativo escreve ele mesmo lê');
    });
    test('números e horas são falados por extenso', () {
      expect(spoken('Era 23 de agosto, às 21h45, e faltavam R\$ 1.250,50.'), 'Era vinte e três de agosto, às vinte e uma e quarenta e cinco, e faltavam mil duzentos e cinquenta reais e cinquenta centavos.');
      expect(spoken('O Dr. Silva tem 100% de certeza: 2 horas'), 'O Doutor Silva tem cem por cento de certeza: duas horas');
      expect([0, 19, 21, 100, 101, 1000, 2100, 15342].map(numberWords), ['zero', 'dezenove', 'vinte e um', 'cem', 'cento e um', 'mil', 'dois mil e cem', 'quinze mil trezentos e quarenta e dois']);
    });
  });

  group('som', () {
    test('lê e grava, tira o silêncio e iguala o volume', () {
      final w = Wav.read(tone(2, quiet: 0.5, level: 900).bytes())!, c = w.cleaned();
      expect(w.seconds, 3);
      expect(c.seconds, inInclusiveRange(2.0, 2.3));
      expect(c.samples.fold(0, (m, v) => v.abs() > m ? v.abs() : m), inInclusiveRange(2000, 30000));
      expect(Wav.read(Uint8List(10)), isNull);
      expect(Wav(24000, Int16List(24000)).silent, isTrue);
      expect(plausible(tone(3), 'Uma frase com umas quarenta letras dentro.'), isTrue);
      expect(plausible(tone(20), 'Uma frase com umas quarenta letras dentro.'), isFalse, reason: 'repetiu ou se perdeu');
    });
    test('as falas entram uma depois da outra', () {
      final cues = placeLines([('Ana', 'Oi', 1), ('Beto', 'Olá', 2)]), mix = mixCues([(cues[0], tone(1)), (cues[1], tone(2))], 5);
      expect(cues.map((c) => c.at), [leadIn, closeTo(leadIn + 1 + turnGap, 0.001)]);
      expect(mix.seconds, 5);
      bool heard(double at) => mix.samples.sublist((at * 24000).round(), (at * 24000).round() + 400).any((v) => v.abs() > 1000);
      expect([0.1, 1.0, 1.6, 2.5, 4.5].map(heard), [false, true, false, true, false]);
    });
    test('legenda no tempo certo, em linhas curtas', () {
      const long = 'Esta é uma fala bem comprida, que não cabe em uma legenda só. Por isso ela é dividida em pedaços menores, na ordem.';
      final text = srt([const Cue(61.5, 6, 'Ana', long)]);
      expect(text, startsWith('1\r\n00:01:01,500 --> '));
      expect(text.split('\r\n').where((l) => l.length > 45), isEmpty);
      expect(captions([const Cue(0, 6, 'Ana', long)]).last.end, closeTo(6, 0.01));
      expect(ass([const Cue(0, 2, 'Ana', 'Oi {x}')], 1920, 1080), allOf(contains('PlayResX: 1920'), contains(r'Dialogue: 0,0:00:00.00,0:00:02.00,Fala,,0,0,0,,Oi x')));
    });
    test('o som das cenas junta sem perder a sincronia', () async {
      final d = Directory.systemTemp.createTempSync('som'), a = File('${d.path}/a.wav')..writeAsBytesSync(tone(1).bytes()), to = File('${d.path}/t.wav');
      await joinWavs([a, File('${d.path}/falta.wav')], [24, 48], to);
      expect(to.lengthSync(), 44 + 72 * 2000 * 4);
    });
  });

  group('planos', () {
    List<Cue> talk(List<(String, double)> l) => placeLines([for (final (w, s) in l) (w, 'x', s)]);
    test('a soma dos planos é a cena, e o corte não cai no meio de uma fala', () {
      final cues = talk([('Ana', 3), ('Beto', 3), ('Ana', 4)]), total = cues.last.end + leadOut, shots = planShots(total, cues, most: 5, visible: ['ana', 'beto']);
      expect(shots.fold(0, (n, s) => n + s.frames), (total * 24).round());
      expect(shots.every((s) => s.seconds <= 5.1), isTrue);
      for (final s in shots.skip(1)) {
        expect(cues.any((c) => s.at > c.at + 0.02 && s.at < c.end - 0.02), isFalse, reason: 'corte em ${s.at}');
      }
      expect(shots.skip(1).map((s) => s.close), everyElement(isNotEmpty));
    });
    test('cena sem fala e fala longa também cabem', () {
      expect(planShots(5, const [], most: 5).length, 1);
      expect(planShots(12, const [], most: 5).map((s) => s.frames), [96, 96, 96]);
      expect(planShots(13, talk([('Ana', 12)]), most: 5, visible: ['ana']).every((s) => s.close == 'ana' && s.seconds <= 5), isTrue);
      expect(planShots(9, talk([('Ana', 3), ('Beto', 3)]), most: 10, visible: ['ana', 'beto'], perSpeaker: false).single.lines, [0, 1]);
    });
    test('o pedido do H3 liga cada pessoa à imagem e à voz dela', () {
      const ana = Character(id: 'a', name: 'Ana', lookPrompt: 'a red-haired woman'), beto = Character(id: 'b', name: 'Beto'), told = Character(id: 'n', name: 'Narrador');
      final cues = placeLines([('Ana', 'Oi.', 1), ('Narrador', 'Ela sorriu.', 1), ('Beto', 'Tudo bem?', 1)]), text = jointPrompt(const Scene('x', 'Ana meets Beto at the door'), Shot(start: 0, frames: 120, lines: const [0, 1, 2]), 'Cinema', cues, people: const [ana, beto], voices: const [ana, told, beto], place: true);
      expect(text, allOf(contains('<Subject 1> is the person in <Picture 1>, a red-haired woman.'), contains('<Audio 1> is the voice-timbre reference for <Subject 1> (S1).'), contains('<Audio 2> is the voice-timbre reference for the off-screen narrator (S2).'), contains('<Subject 1> meets <Subject 2> at the door')));
      expect(text, allOf(contains('<Subject 1> (S1), in the voice timbre referenced from <Audio 1>, says: <d>[Portuguese] Oi.</d>'), contains('An off-screen narrator (S2)'), contains('<d>[Portuguese] Tudo bem?</d>'), contains('<Subject 3> is the place in <Picture 3>')));
    });
  });

  group('episódio', () {
    late Directory engines;
    Future<(ProviderContainer, Studio)> start({List<String> models = const ['fast-q6', 'gemma-e2b', 'klein', 'qwen-tts'], Map<String, String> settings = const {'ready': '1'}}) async {
      engines = fakeEngines(answer: written);
      final b = await testBoot(on: device(libDir: engines.path), settings: settings);
      for (final m in models) {
        fakeModel(b, m);
      }
      final c = containerFor(b);
      addTearDown(c.dispose);
      return (c, c.read(studioProvider.notifier));
    }

    List<String> log(String name) => File('${engines.path}/$name').existsSync() ? File('${engines.path}/$name').readAsLinesSync().where((l) => l.isNotEmpty).toList() : const [];

    test('filma com o elenco, as vozes, a legenda e a duração das falas', () async {
      final (c, s) = await start(settings: {'ready': '1', 'mode': 'prompt'});
      await s.send(_script, ready: true);
      final id = c.read(openProjectProvider)!, d = (await s.db.project(id))!.draft, v = await s.generate(id, d);
      expect(v, isNotNull, reason: '${(await s.db.tasks()).first.error} ${(await s.db.messages(id)).last.content}');
      // Três vozes inventadas uma vez, e cada fala dita com a amostra de quem fala
      final voices = log('vozes.txt').map((l) => jsonDecode(l) as Map).toList();
      expect(voices.where((j) => (j['input'] as String).startsWith('<|voice|>')).length, 3);
      expect(voices.where((j) => j['speaker_ref_b64'] != null).map((j) => j['input']), ['Três dias depois, ela voltou.', 'Tem alguém aí?', 'Você veio sozinha? Que coragem.', 'Eu quero a chave.']);
      // Dois rostos, e as imagens das cenas recebem o rosto de quem aparece
      final stills = log('imagens.txt');
      expect(stills.take(2).every((l) => l.contains('-W 768 -H 1024') && !l.contains(' -r ')), isTrue);
      expect(stills.skip(2).every((l) => l.contains('retrato.png')), isTrue);
      expect(log('pedidos.txt').every((l) => l.contains('-i ') && l.contains('-W 1280 -H 704')), isTrue, reason: 'sempre a melhor qualidade, a partir da imagem');
      final sub = File(s.paths.subtitles(v!.id)).readAsStringSync();
      expect(sub, allOf(contains('Tem alguém aí?'), contains('Eu quero a chave.')));
      expect(v.durationMs, greaterThan(10000));
      expect(File('${engines.path}/montagem.txt').readAsStringSync(), contains('vozes.wav'));
      // Um segundo episódio da mesma conversa não inventa outra voz nem outro rosto
      final before = log('imagens.txt').where((l) => l.contains('-W 768 -H 1024')).length;
      await s.generate(id, d.withFields({'seed': 5}));
      expect(log('imagens.txt').where((l) => l.contains('-W 768 -H 1024')).length, before);
      expect(log('vozes.txt').length, voices.length, reason: 'as falas gravadas são reaproveitadas');
      // Trocar a legenda não filma de novo
      final filmed = log('pedidos.txt').length, burned = await s.changeSubtitles(v, Subtitles.burned);
      expect(burned, isNotNull);
      expect(log('pedidos.txt').length, filmed);
      expect(File('${engines.path}/montagem.txt').readAsStringSync(), contains('subtitles=legenda.ass'));
    });

    test('com o H3, imagem e som saem juntos', () async {
      final (c, s) = await start(models: const ['h3', 'gemma-e2b', 'klein', 'qwen-tts'], settings: {'ready': '1', 'model_video': 'h3'});
      await s.send(_script, ready: true);
      final id = c.read(openProjectProvider)!, v = await s.generate(id, (await s.db.project(id))!.draft);
      expect(v, isNotNull, reason: (await s.db.tasks()).first.error);
      expect(v!.model, 'MiniMax H3');
      expect(log('juntos.txt').first, allOf(contains('--ref-audio'), contains('-W 1344 -H 768'), contains('hyperflow-h3-flash-')));
      expect(log('vozes.txt').where((l) => l.contains('speaker_ref_b64')), isEmpty, reason: 'a fala é criada pelo próprio modelo');
      expect(File('${engines.path}/pedidos-juntos.txt').readAsStringSync(), contains('<d>[Portuguese] Tem alguém aí?</d>'));
    });

    test('modo fotográfico não usa o modelo de vídeo', () async {
      final (c, s) = await start(models: const ['gemma-e2b', 'klein', 'qwen-tts']);
      await s.send(_script, ready: true);
      final id = c.read(openProjectProvider)!, v = await s.generate(id, (await s.db.project(id))!.draft.withFields({'motion': 'photo'}));
      expect(v, isNotNull, reason: (await s.db.tasks()).first.error);
      expect((log('pedidos.txt').length, v!.width), (0, 1920));
      expect(File('${engines.path}/montagem.txt').readAsStringSync(), contains('zoompan'));
    });

    test('ensaio prepara tudo e a filmagem aproveita', () async {
      final (c, s) = await start();
      await s.send(_script, ready: true);
      final id = c.read(openProjectProvider)!;
      await s.rehearse(id, (await s.db.project(id))!.draft);
      final d = (await s.db.project(id))!.draft, images = log('imagens.txt').length;
      expect((s.rehearsed(d, 0) != null, s.rehearsed(d, 1) != null, s.recorded(d, d.scenes[0].lines[1]) != null), (true, true, true), reason: (await s.db.messages(id)).last.content);
      expect(images, 4, reason: 'dois rostos e duas cenas');
      final v = await s.generate(id, d);
      expect(v, isNotNull);
      final extra = log('imagens.txt').skip(images).length, shots = log('pedidos.txt').length;
      expect(extra, shots - 2, reason: 'só os planos que o ensaio não mostrou');
    });

    test('sem o modelo de voz, pede para baixar ou gerar sem falas', () async {
      final (c, s) = await start(models: const ['fast-q6', 'gemma-e2b']);
      await s.send(_script, ready: true);
      final id = c.read(openProjectProvider)!;
      expect(await s.generate(id, (await s.db.project(id))!.draft), isNull);
      expect((await s.db.messages(id)).last.content, 'voice');
      await s.editDraft(id, {'speech': false});
      expect(await s.generate(id, (await s.db.project(id))!.draft), isNotNull);
    });

    test('um episódio de 3 minutos é planejado e escrito em blocos', () async {
      final (c, s) = await start(settings: {'ready': '1', 'length': '180'});
      await s.db.saveSeries(const Series(id: 's1', name: 'Entre Rios', about: 'Uma casa com segredos', createdAt: 1));
      await c.read(settingsProvider.notifier).set('series', 's1');
      await s.send('Marina volta à casa e descobre a verdade');
      final id = c.read(openProjectProvider)!, d = (await s.db.project(id))!.draft;
      expect(d.scenes.length, 23, reason: (await s.db.messages(id)).last.content);
      expect((d.title, d.series), ('A Casa do Rio', 's1'));
      expect(d.scenes.every((x) => x.lines.length == 2 && x.prompt.isNotEmpty), isTrue);
      expect(d.totalSeconds, greaterThan(110));
      // O elenco entra na série, e o próximo episódio usa as mesmas pessoas
      final cast = await s.db.characters('s1');
      expect(cast.map((x) => x.name), ['Vantor', 'Marina'], reason: '${d.cast.map((x) => '${x.name} ${x.createdAt}')} ${cast.map((x) => '${x.name} ${x.createdAt}')}');
      c.read(openProjectProvider.notifier).open(null);
      await s.send('O segundo episódio');
      final d2 = (await s.db.project(c.read(openProjectProvider)!))!.draft;
      expect(d2.cast.map((x) => x.id), cast.map((x) => x.id));
      expect(await s.db.characters('s1'), hasLength(2));
      // Mudar uma cena de um roteiro longo mexe só nela
      c.read(openProjectProvider.notifier).open(id);
      await s.send('na cena 12 ela encontra uma carta');
      final now = (await s.db.project(id))!.draft;
      expect(now.scenes.length, 23);
      expect([for (var i = 0; i < 23; i++) if (jsonEncode(now.scenes[i].toJson()) != jsonEncode(d.scenes[i].toJson())) i], anyOf(isEmpty, [11]));
    });
  });
}
