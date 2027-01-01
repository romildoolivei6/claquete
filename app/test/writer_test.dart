import 'package:claquete/ai/writer.dart';
import 'package:claquete/ai/models.dart';
import 'package:claquete/data/agenda.dart';
import 'package:claquete/data/models.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

void main() {
  group('entender o pedido', () {
    test('formato, estilo, cenas e duração', () {
      final r = understand('Um cachorro caramelo super-herói, vertical, em anime, com 4 cenas');
      expect((r.shape, r.style, r.scenes), (Shape.tall, 'Anime', 4));
      expect(understand('um vídeo de 30 segundos sobre o mar').scenes, 6);
      expect(understand('um vídeo de 1 minuto sobre o mar').scenes, 12);
      expect(understand('três cenas de um robô em massinha').scenes, 3);
      expect(understand('três cenas de um robô em massinha').style, 'Massinha');
      expect(understand('a história de uma semente').shape, isNull);
    });
    test('aprovação e ajustes só com roteiro na conversa', () {
      expect(understand('pode gerar', hasDraft: true).approved, isTrue);
      expect(understand('pode gerar').approved, isFalse);
      expect(understand('gostei, mas muda o final', hasDraft: true).approved, isFalse);
      expect(understand('muda para vertical', hasDraft: true).onlySettings, isTrue);
      expect(understand('troca a cena 2 por uma praia em aquarela', hasDraft: true).onlySettings, isFalse);
    });
    test('recusa nudez sem bloquear palavras comuns', () {
      expect(refuses('uma mulher nua na praia'), isTrue);
      expect(refuses('a naked man'), isTrue);
      expect(refuses('um eclipse visto a olho nu'), isFalse);
      expect(refuses('zebras with black stripes'), isFalse);
      expect(refuses('O navio continua no mar'), isFalse);
    });
  });

  group('prompt pronto', () {
    test('divide em cenas', () {
      expect(splitPrompt('Cena 1: um barco sai\nao amanhecer\nCena 2 - golfinhos\n**Cena 3:** fim'), ['um barco sai ao amanhecer', 'golfinhos', 'fim']);
      expect(splitPrompt('Scene 1: a boat leaves\nScene 2: dolphins'), ['a boat leaves', 'dolphins']);
      expect(splitPrompt('um café\nna mesa\n\nchuva na janela'), ['um café na mesa', 'chuva na janela']);
      expect(splitPrompt('uma cena de chuva na cidade'), ['uma cena de chuva na cidade']);
    });
    test('reconhece inglês', () {
      expect(looksEnglish('A cat walks in the rain with an umbrella'), isTrue);
      expect(looksEnglish('Um gato anda na chuva com um guarda-chuva'), isFalse);
    });
    test('título sem terminar em preposição', () => expect(titleFrom('um robô aprendendo a fazer pão de queijo'), 'Um robô aprendendo a fazer pão'));
  });

  group('resposta do roteirista', () {
    test('lê título, cenas e inglês', () {
      final d = parsePlan(written, const Draft(shape: Shape.tall))!;
      expect(d.title, 'O Caramelo Voador');
      expect(d.scenes.length, 3);
      expect(d.scenes[1].text, 'Ele corre pela rua e salva um gatinho.');
      expect(d.scenes[1].prompt, startsWith('The same caramel-colored'));
      expect(d.shape, Shape.tall);
    });
    test('aceita Markdown, linhas quebradas e falta de inglês', () {
      final d = parsePlan('**Título:** "Mar"\n\n**Cena 1:** Ondas batem\nnas pedras.\n**Prompt 1:** Waves hit\nthe rocks.\n**Cena 2:** Uma gaivota pousa.', const Draft())!;
      expect(d.title, 'Mar');
      expect(d.scenes.first.text, 'Ondas batem nas pedras.');
      expect(d.scenes.first.prompt, 'Waves hit the rocks.');
      expect(d.scenes.last.prompt, '');
      expect(parsePlan('Desculpe, não posso.', const Draft()), isNull);
    });
    test('lista de temas', () => expect(parseThemes('Aqui vão:\n1. **A vida das abelhas.**\n2) O fundo do mar\n- solto', 5), ['A vida das abelhas', 'O fundo do mar']));
  });

  group('calendário', () {
    Plan p(DateTime day, {int minute = 540, Repeat repeat = Repeat.none, String id = 'a'}) => Plan(id: id, theme: 't', day: day, minute: minute, repeat: repeat, createdAt: 0);
    test('mês completo, começando no domingo', () {
      final g = monthGrid(2027, 1);
      expect(g.length, 42);
      expect(g.first, DateTime(2026, 12, 27));
      expect(g.last, DateTime(2027, 2, 6));
      expect(monthGrid(2026, 2).length, 28);
    });
    test('repetições', () {
      expect(p(DateTime(2027, 1, 10)).on(DateTime(2027, 1, 11)), isFalse);
      expect(p(DateTime(2027, 1, 10), repeat: Repeat.daily).on(DateTime(2027, 3, 1)), isTrue);
      expect(p(DateTime(2027, 1, 10), repeat: Repeat.daily).on(DateTime(2027, 1, 9)), isFalse);
      expect(p(DateTime(2027, 1, 10), repeat: Repeat.weekly).on(DateTime(2027, 1, 24)), isTrue);
      expect(p(DateTime(2027, 1, 31), repeat: Repeat.monthly).on(DateTime(2027, 2, 28)), isTrue);
      expect(p(DateTime(2027, 1, 31), repeat: Repeat.monthly).on(DateTime(2027, 3, 30)), isFalse);
    });
    test('o que está na hora', () {
      final now = DateTime(2027, 1, 10, 9, 5);
      expect(due([p(DateTime(2027, 1, 10))], const [], now).single.$2, DateTime(2027, 1, 10));
      expect(due([p(DateTime(2027, 1, 10), minute: 600)], const [], now), isEmpty);
      expect(due([p(DateTime(2027, 1, 7))], const [], now).single.$2, DateTime(2027, 1, 7), reason: 'o computador estava desligado');
      expect(due([p(DateTime(2027, 1, 10))], const [Run(planId: 'a', day: '2027-01-10', status: 'failed')], now), isEmpty);
      final daily = p(DateTime(2027, 1, 1), repeat: Repeat.daily);
      expect(due([daily], const [], now).single.$2, DateTime(2027, 1, 10), reason: 'só o dia mais recente');
      expect(due([daily], const [Run(planId: 'a', day: '2027-01-10', status: 'completed')], now), isEmpty);
      expect(due([p(DateTime(2027, 1, 10), id: 'b'), p(DateTime(2027, 1, 9), id: 'c')], const [], now).map((x) => x.$1.id), ['c', 'b']);
    });
    test('próximo horário', () {
      final now = DateTime(2027, 1, 10, 9, 5);
      expect(nextTime([p(DateTime(2027, 1, 10)), p(DateTime(2027, 2, 3), minute: 615)], now), DateTime(2027, 2, 3, 10, 15));
      expect(nextTime([p(DateTime(2027, 1, 1), repeat: Repeat.weekly)], now), DateTime(2027, 1, 15, 9));
      expect(nextTime([p(DateTime(2027, 1, 3))], now), isNull);
    });
  });
}
