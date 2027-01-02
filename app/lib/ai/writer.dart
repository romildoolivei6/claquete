import 'dart:convert';

import '../core/catalog.dart';
import '../core/util.dart';
import '../data/models.dart';
import 'models.dart';

/// Um episódio de 20 minutos tem perto de 140 cenas.
const maxScenes = 240;

/// Até aqui o roteiro sai de uma vez. Acima disso, o roteirista planeja as cenas antes e escreve em blocos.
const atOnce = 5, blockSize = 4;

/// Duração média de uma cena com falas, para saber quantas cenas pedir.
const typicalScene = 8;

/// O que dá para entender do pedido por regras simples, sem nenhum modelo.
class Request {
  const Request({this.scenes, this.style, this.shape, this.seconds, this.approved = false, this.onlySettings = false, this.totalS});
  final int? scenes, seconds;

  /// Duração pedida para o vídeo inteiro.
  final int? totalS;
  final String? style;
  final Shape? shape;

  /// "Pode gerar", "ficou ótimo".
  final bool approved;

  /// Pede só para trocar formato, estilo ou tamanho, sem mexer na história.
  final bool onlySettings;
  Map<String, dynamic> get fields => {if (style != null) 'style': style, if (shape != null) 'shape': shape!.name, if (seconds != null) 'seconds': seconds};
}

const _approve = ['sim', 'ok', 'okay', 'pode', 'gera', 'gerar', 'gere', 'pronto', 'perfeito', 'perfeita', 'bora', 'manda', 'isso', 'ficou', 'gostei', 'adorei', 'amei', 'aprovado', 'cria', 'criar', 'crie', 'faz', 'faca', 'ta bom', 'esta bom', 'ta otimo', 'esta otimo', 'muito bom', 'beleza', 'certo', 'show', 'maravilha', 'vai', 'fechado', 'combinado', 'lindo', 'legal'];

/// Uma aprovação só tem estas palavras. Qualquer outra ("não", "mas", "mais", "sem") quer dizer que há algo a mudar.
final _approveWords = {...'a o as os e essa esse esta isso ai agora ja entao por favor pfv pra para mim gente video filme roteiro mesmo assim tudo muito demais logo sim ok okay pode gerar gera gere fazer faz faca criar cria crie mandar manda ver bora vamos la ficou ta bom boa otimo otima perfeito perfeita lindo linda show top legal gostei adorei amei aprovado aprovada pronto certo beleza maravilha vai fechado combinado obrigado obrigada valeu'.split(' ')};
const _numbers = {'uma': 1, 'um': 1, 'duas': 2, 'dois': 2, 'tres': 3, 'quatro': 4, 'cinco': 5, 'seis': 6, 'sete': 7, 'oito': 8, 'nove': 9, 'dez': 10};

int scenesFor(int seconds, int each) => (seconds / each).ceil().clamp(1, maxScenes);

Request understand(String text, {bool hasDraft = false, int sceneSeconds = 5}) {
  final plain = fold(text).replaceAll(RegExp(r'[^a-z0-9: ]+'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim(), t = ' $plain ', words = plain.split(' ').length;
  bool has(Iterable<String> w) => w.any((x) => t.contains(' $x '));
  final style = styles.where((s) => has(s.words)).firstOrNull?.name;
  final shape = has(['vertical', 'em pe', '9:16', 'reels', 'reel', 'shorts', 'short', 'tiktok', 'stories', 'story', 'status']) ? Shape.tall : has(['quadrado', '1:1', 'feed']) ? Shape.square : has(['horizontal', 'deitado', '16:9', 'youtube', 'widescreen']) ? Shape.wide : null;
  final count = RegExp(r' (\d{1,3}|uma|duas|tres|quatro|cinco|seis|sete|oito|nove|dez) cenas? ').firstMatch(t)?.group(1);
  var scenes = count == null ? null : int.tryParse(count) ?? _numbers[count];
  final long = RegExp(r' (\d{1,3}) ?(s|seg|segundos?|min|minutos?) ').firstMatch(t);
  final total = long == null ? null : int.parse(long.group(1)!) * (long.group(2)!.startsWith('m') ? 60 : 1);
  if (scenes == null && total != null) scenes = scenesFor(total, sceneSeconds);
  final touches = has(['cena', 'cenas', 'historia', 'personagem', 'tira', 'tire', 'inclui', 'inclua', 'coloca', 'coloque', 'troca', 'troque', 'muda', 'mude', 'mostra', 'mostre', 'sobre', 'final', 'comeco']) && !has(['muda para', 'mude para', 'troca para', 'troque para', 'muda o estilo', 'muda o formato']);
  final some = style != null || shape != null;
  return Request(scenes: scenes?.clamp(1, maxScenes), style: style, shape: shape, totalS: total,
      approved: hasDraft && words <= 7 && !some && scenes == null && plain.split(' ').every(_approveWords.contains) && _approve.any((a) => plain == a || plain.startsWith('$a ')), onlySettings: hasDraft && words <= 10 && !touches && some && scenes == null);
}

final _mark = RegExp(r'^[\W_]*(?:cena|scene)\s*(\d{1,3})[\W_]*?(?:[:.\-–—)]|$)[*\s]*', caseSensitive: false);

/// Divide um prompt pronto em cenas: "Cena 1: ..." ou um parágrafo para cada. Sem divisão, é uma cena só.
List<String> splitPrompt(String text) {
  final lines = text.replaceAll('\r', '').trim().split('\n'), out = <String>[];
  if (lines.where(_mark.hasMatch).isNotEmpty) {
    for (final l in lines) {
      if (_mark.hasMatch(l)) {
        out.add(l.replaceFirst(_mark, '').trim());
      } else if (out.isNotEmpty) {
        out.last = '${out.last} ${l.trim()}'.trim();
      }
    }
    return out.where((s) => s.isNotEmpty).take(maxScenes).toList();
  }
  return text.replaceAll('\r', '').split(RegExp(r'\n\s*\n')).map((p) => p.replaceAll(RegExp(r'\s+'), ' ').trim()).where((p) => p.isNotEmpty).take(maxScenes).toList();
}

/// Título curto tirado do próprio texto.
String titleFrom(String text) {
  final words = text.replaceAll(RegExp(r'[^\p{L}\p{N} \-]', unicode: true), ' ').trim().split(RegExp(r'\s+')).take(6).toList();
  while (words.length > 2 && ['de', 'da', 'do', 'e', 'em', 'um', 'uma', 'com', 'a', 'o', 'que', 'no', 'na'].contains(words.last.toLowerCase())) {
    words.removeLast();
  }
  final t = words.join(' ');
  return t.isEmpty ? 'Meu vídeo' : t[0].toUpperCase() + t.substring(1);
}

/// O texto já está em inglês? Então vai direto para o modelo.
bool looksEnglish(String text) {
  final w = fold(text).split(RegExp(r'[^a-z]+')).where((x) => x.isNotEmpty).toList();
  if (w.isEmpty || RegExp('[ãõçáéíóúâêô]', caseSensitive: false).hasMatch(text)) return false;
  int count(Set<String> s) => w.where(s.contains).length;
  return count({'the', 'of', 'and', 'with', 'in', 'on', 'an', 'is', 'at', 'to', 'through', 'over', 'under', 'from', 'into'}) > count({'o', 'os', 'as', 'um', 'uma', 'de', 'do', 'da', 'com', 'em', 'no', 'na', 'e', 'que', 'por', 'para', 'sobre'});
}

// --- roteirista ---
/// As regras e o formato, iguais em todo pedido. [speech]: com falas.
String _rules(String style, {required bool speech}) => """Regras:
- Estilo visual: $style. Comece cada Prompt por ele, em inglês: ${styleOf(style).lead}.
- Cada cena mostra uma ação simples, em um lugar só, que dá para filmar.
- As cenas contam uma história, com começo, meio e fim.
${speech ? """- Quem fala precisa estar na lista de personagens. Cada fala tem até 25 palavras, soa natural em português do Brasil e não traz descrição nem nome de quem fala dentro dela.
- Use Narrador só quando a história precisa de alguém contando. Cena de ação pode ficar sem fala.
- O Prompt não traz as falas, só diz quem aparece e o que faz, sempre pelo nome.""" : "- O vídeo não tem falas."}
- Se um personagem volta em outra cena, repita no Prompt em inglês a mesma descrição completa dele: idade, cabelo, roupa, cor. O modelo de vídeo não lembra da cena anterior.
- Não peça texto escrito na imagem. Não use pessoas famosas nem personagens de filmes, jogos ou desenhos conhecidos.""";

String _sceneFormat({required bool speech, int first = 1, int count = 2}) => """Cena $first: o que aparece e o que acontece, em português, em uma ou duas frases
Prompt $first: the same scene in English, 50 to 80 words: visual style first, then who or what, appearance, place, one action, camera movement, light${speech ? '\nFala: Nome (jeito de falar): as palavras ditas' : ''}${count > 1 ? '\nCena ${first + 1}: ...' : ''}""";

const _castFormat = 'Personagem: Nome | idade, rosto, cabelo e roupa, em uma frase | como é a voz, em uma frase';

String writerPrompt(int? scenes, String style, {bool speech = true, String bible = ''}) => """Você é o roteirista do Claquete e cria vídeos e episódios de séries${speech ? ', com falas naturais' : ', sem falas'} e sem texto na tela.
${bible.isEmpty ? '' : '\n$bible\n'}
Responda sempre neste formato, sem nenhum comentário, com ${scenes == null ? 'três cenas' : scenes == 1 ? 'uma cena' : '$scenes cenas'}:
Título: nome curto do vídeo
${speech ? '$_castFormat\n' : ''}${_sceneFormat(speech: speech, count: scenes ?? 3)}

${_rules(style, speech: speech)}""";

String formatCharacter(Character c) => 'Personagem: ${c.name} | ${c.look.isEmpty ? '-' : c.look} | ${c.voice.isEmpty ? '-' : c.voice}';
String formatScene(int i, Scene s) => 'Cena ${i + 1}: ${s.text}${s.prompt.isEmpty ? '' : '\nPrompt ${i + 1}: ${s.prompt}'}${[for (final l in s.lines) '\nFala: ${l.who}${l.tone.isEmpty ? '' : ' (${l.tone})'}: ${l.text}'].join()}';
String formatPlan(Draft d) => ['Título: ${d.title}', for (final c in d.cast) formatCharacter(c), for (final (i, s) in d.scenes.indexed) formatScene(i, s)].join('\n');

/// O que o roteirista precisa saber da série para continuar a história.
String seriesBible(Series s, List<Character> cast, List<(String, String)> episodes) => [
      'Este vídeo é o episódio ${episodes.length + 1} da série "${s.name}".', if (s.about.isNotEmpty) 'Sobre a série: ${s.about}',
      if (cast.isNotEmpty) 'Elenco fixo. Use estes nomes, sem mudar a aparência nem a voz:\n${cast.map(formatCharacter).join('\n')}',
      if (episodes.isNotEmpty) 'O que já aconteceu:\n${[for (final (i, e) in episodes.indexed) if (i >= episodes.length - 3) 'Episódio ${i + 1}, ${e.$1}: ${e.$2}'].join('\n')}',
    ].join('\n');

/// Um texto grande já é a história: o roteirista adapta tudo, sem resumir.
bool isSource(String request) => request.length > 700;
String _asked(String request) => isSource(request) ? 'Transforme o texto abaixo em roteiro. Use todos os acontecimentos, na ordem, com os personagens e as falas que estão nele. Não resuma nem invente outro enredo.\n\n$request' : request;

List<Map<String, String>> ideaMessages(String request, {int? scenes, required String style, Draft? current, bool speech = true, String bible = ''}) => [
      {'role': 'system', 'content': writerPrompt(scenes ?? current?.scenes.length, style, speech: speech, bible: bible)},
      if (current != null && current.ready) ...[
        {'role': 'user', 'content': current.title.isEmpty ? 'Crie o vídeo.' : 'Crie o vídeo "${current.title}".'},
        {'role': 'assistant', 'content': formatPlan(current)},
        {'role': 'user', 'content': '$request\n\nMude só o que pedi. Mantenha o personagem principal, o assunto e as cenas que não citei. Responda com o roteiro inteiro, no mesmo formato.'},
      ] else
        {'role': 'user', 'content': _asked(request)},
    ];

// Um roteiro longo sai em três passos: as partes da história, a lista de cenas de cada parte e, por fim, as cenas em blocos.
/// Quantas partes um roteiro deste tamanho tem.
int partsFor(int scenes) => (scenes / 16).ceil();

List<Map<String, String>> outlineMessages(String request, {required int parts, required int scenes, required String style, bool speech = true, String bible = ''}) => [
      {'role': 'system', 'content': """Você é o roteirista-chefe do Claquete e planeja episódios de séries e vídeos longos${speech ? ', com falas' : ', sem falas'}. Ainda não escreva as cenas: só o plano.
${bible.isEmpty ? '' : '\n$bible\n'}
Responda sempre neste formato, sem nenhum comentário:
Título: nome curto do episódio
${speech ? _castFormat : 'Personagem: Nome | idade, rosto, cabelo e roupa, em uma frase | -'}
${[for (var i = 1; i <= parts; i++) 'Parte $i: o que acontece, em três ou quatro frases'].join('\n')}

Regras:
- Até seis personagens, só os que a história precisa. Cada um com aparência e voz bem diferentes.
- ${parts == 1 ? 'A parte conta a história inteira, com começo, conflito e desfecho.' : 'As $parts partes contam a história inteira, com começo, conflito crescente, virada e desfecho. Nada se repete de uma parte para outra.'}
- Não use pessoas famosas nem personagens de filmes, jogos ou desenhos conhecidos."""},
      {'role': 'user', 'content': '${_asked(request)}\n\nO episódio terá $scenes cenas no total.'},
    ];

List<Map<String, String>> stepsMessages(String plan, int part, int count, {List<String> before = const []}) => [
      {'role': 'system', 'content': 'Você divide uma parte de um episódio em cenas curtas. Responda só com uma lista numerada de $count cenas, uma por linha, cada uma com até 25 palavras: onde é, quem está e o que acontece. As cenas seguem a ordem da história e nenhuma repete outra.'},
      {'role': 'user', 'content': 'Plano do episódio:\n$plan\n${before.isEmpty ? '' : '\nA última cena da parte anterior foi: ${before.last}\n'}\nDivida a Parte $part em $count cenas.'},
    ];

List<Map<String, String>> blockMessages(String plan, List<String> steps, int first, int count, {required String style, String last = '', bool speech = true}) => [
      {'role': 'system', 'content': """Você é o roteirista do Claquete e escreve as cenas de um episódio já planejado${speech ? ', com falas naturais' : ', sem falas'} e sem texto na tela.

Responda sempre neste formato, sem nenhum comentário:
${_sceneFormat(speech: speech, first: first + 1, count: count)}

${_rules(style, speech: speech)}"""},
      {'role': 'user', 'content': 'Plano do episódio:\n$plan\n${last.isEmpty ? '' : '\nA cena anterior, já escrita:\n$last\n'}\nEscreva ${count == 1 ? 'a cena ${first + 1}' : 'as cenas ${first + 1} a ${first + count}'}:\n${[for (var i = first; i < first + count; i++) '${i + 1}. ${steps[i]}'].join('\n')}'},
    ];

List<String> parseSteps(String text) => [
      for (final l in text.split('\n')) if (RegExp(r'^\W*(cena\s*)?\d{1,3}\s*[.)\-:]', caseSensitive: false).hasMatch(l.trim())) _clean(l.trim().replaceFirst(RegExp(r'^\W*(cena\s*)?\d{1,3}\s*[.)\-:]+', caseSensitive: false), '')),
    ].where((t) => t.length > 5).toList();

/// O plano de um episódio: título, elenco e as partes.
({String title, List<Character> cast, List<String> parts})? parseOutline(String text) {
  final read = _read(text);
  return read.parts.isEmpty ? null : (title: read.title, cast: read.cast, parts: read.parts);
}

/// Cenas citadas pelo número: "troca a cena 2 por uma praia". Vazio se o pedido vale para o roteiro todo.
Set<int> scenesCited(String request) {
  final t = ' ${fold(request).replaceAll(RegExp(r'[^a-z0-9 ]+'), ' ').replaceAll(RegExp(r'\s+'), ' ')} ';
  // "depois da cena 2" e "igual à cena 1" falam de outra cena, e não do que mudar.
  if (RegExp(r'\b(depois|antes|entre|igual|junta|junte|inverte|inverta|ordem|todas?|resto|outras?|final)\b').hasMatch(t)) return const {};
  return {for (final m in RegExp(r' cenas? (\d{1,3})(?: e (\d{1,3}))?(?= )').allMatches(t)) for (final g in [m.group(1), m.group(2)]) if (g != null) int.parse(g) - 1};
}

/// Se a pessoa citou uma cena, as outras ficam como estavam, mesmo que o roteirista tenha mexido nelas.
Draft keepOthers(Draft old, Draft now, String request) {
  final cited = scenesCited(request);
  if (cited.isEmpty || cited.any((i) => i >= old.scenes.length) || old.scenes.length != now.scenes.length) return now;
  return now.withScenes([for (var i = 0; i < old.scenes.length; i++) cited.contains(i) ? now.scenes[i] : old.scenes[i]]).withFields({'title': old.title});
}

String _clean(String s) => s.replaceAll(RegExp(r'^[*_#"“\s]+|[*_"”\s]+$'), '').replaceAll(RegExp(r'\s+'), ' ').trim();

final _label = RegExp(r'^[\W_]*(t[íi]tulo|personage(?:m|ns)|parte|cena|prompt|falas?|narra[çc][ãa]o|narrador[a]?)\s*(\d{1,3})?\b[\W_]*?[:\-–|][*\s]*(.*)$', caseSensitive: false);

/// "Vantor (sério): Feche a porta." Nulo quando a linha não é uma fala.
Line? parseLine(String s) {
  final m = RegExp(r'^[\s\-–—*"“]*([^:(\n]{1,40}?)\s*(?:\(([^)]{1,80})\))?[*\s]*:[*\s]*(.+)$').firstMatch(s.trim());
  if (m == null) return null;
  var words = m.group(3)!.trim(), tone = m.group(2)?.trim() ?? '';
  // Às vezes o jeito de falar vem depois dos dois-pontos.
  final late = RegExp(r'^\(([^)]{1,80})\)\s*').firstMatch(words);
  if (late != null) {
    if (tone.isEmpty) tone = late.group(1)!;
    words = words.substring(late.end);
  }
  words = speakable(words);
  final who = _clean(m.group(1)!);
  return who.isEmpty || words.isEmpty ? null : Line(who, words, tone);
}

/// Só o que é para ser dito: sem aspas, rubricas e marcações.
String speakable(String s) => s.replaceAll(RegExp(r'\([^)]*\)|\[[^\]]*\]|<[^>]*>'), ' ').replaceAll(RegExp(r'["“”*_]'), '').replaceAll(RegExp(r'\s+([,.!?…])'), r'$1').replaceAll(RegExp(r'\s+'), ' ').trim().replaceAllMapped(RegExp(r'\s+([,.!?…])'), (m) => m.group(1)!);

({String title, List<Character> cast, List<String> parts, List<Scene> scenes}) _read(String text) {
  final scene = <int, String>{}, prompt = <int, String>{}, lines = <int, List<Line>>{}, cast = <Character>[], parts = <String>[];
  var title = '', last = ('', 0);
  for (final raw in text.replaceAll('```', '').split('\n')) {
    final line = raw.trim(), m = _label.firstMatch(line);
    if (m == null) {
      // Continuação da linha de cima.
      if (line.isEmpty) continue;
      if (last.$1 == 'cena') scene[last.$2] = '${scene[last.$2]} $line';
      if (last.$1 == 'prompt') prompt[last.$2] = '${prompt[last.$2]} $line';
      if (last.$1 == 'parte') parts.last = '${parts.last} $line';
      if (last.$1 == 'fala') {
        final l = parseLine(line), own = lines[last.$2]!;
        if (l != null) {
          own.add(l);
        } else if (own.isNotEmpty) {
          own.last = Line(own.last.who, speakable('${own.last.text} $line'), own.last.tone);
        }
      }
      continue;
    }
    final kind = fold(m.group(1)!), body = m.group(3)!;
    if (kind == 'titulo') {
      if (title.isEmpty) title = _clean(body).replaceAll(RegExp(r'\.$'), '');
      last = ('titulo', 0);
    } else if (kind.startsWith('personage')) {
      final p = [for (final x in body.split('|')) _clean(x)];
      String at(int i) => i < p.length && p[i] != '-' ? p[i] : '';
      if (at(0).isNotEmpty && at(0).length < 50 && !cast.any((c) => c.key == nameKey(at(0)))) cast.add(Character(name: at(0), look: isNarrator(at(0)) ? '' : at(1), voice: at(2)));
      last = ('personagem', 0);
    } else if (kind == 'parte') {
      parts.add(_clean(body));
      last = ('parte', 0);
    } else if (kind.startsWith('fala') || kind.startsWith('narra')) {
      final n = scene.isEmpty ? 1 : scene.keys.last, own = lines.putIfAbsent(n, () => []);
      final l = kind.startsWith('narra') ? Line('Narrador', speakable(body)) : parseLine(body);
      if (l != null && l.text.isNotEmpty) own.add(l);
      last = ('fala', n);
    } else {
      final n = int.tryParse(m.group(2) ?? '') ?? (kind == 'cena' ? scene.length + 1 : scene.length);
      (kind == 'cena' ? scene : prompt)[n] = body;
      last = (kind, n);
    }
  }
  return (title: title, cast: cast, parts: parts, scenes: [for (final n in scene.keys.toList()..sort()) if (_clean(scene[n]!).length > 3) Scene(_clean(scene[n]!), _clean(prompt[n] ?? ''), lines[n] ?? const [])]);
}

List<Scene> parseScenes(String text) => _read(text).scenes;

/// Junta ao elenco quem fala e não foi apresentado.
List<Character> fullCast(List<Character> cast, List<Scene> scenes) => [
      ...cast,
      for (final who in {for (final s in scenes) for (final l in s.lines) nameKey(l.who): l.who}.entries) if (!cast.any((c) => c.key == who.key)) Character(name: isNarrator(who.value) ? 'Narrador' : who.value),
    ];

/// Lê a resposta do roteirista. Nulo quando não veio um roteiro utilizável.
Draft? parsePlan(String text, Draft base) {
  final r = _read(text), list = r.scenes.take(maxScenes).toList();
  if (list.isEmpty) return null;
  final name = r.title.isEmpty ? (base.title.isEmpty ? titleFrom(list.first.text) : base.title) : r.title.length > 70 ? r.title.substring(0, 70).trim() : r.title;
  // Quem já estava no elenco mantém a aparência, a voz e o rosto criados.
  final cast = [for (final c in r.cast) base.member(c.name) ?? c];
  return base.withFields({'title': name}).withScenes(list).withCast(fullCast(cast.isEmpty ? base.cast : cast, list));
}

final _speaker = RegExp(r'^[\-–—*\s]*([\p{Lu}][\p{L}.\- ]{1,30}?)\s*(\([^)]{1,80}\))?[*\s]*:[*\s]*["“]?(.{2,})$', unicode: true);
const _notNames = {'titulo', 'estilo', 'formato', 'duracao', 'camera', 'som', 'trilha', 'musica', 'audio', 'local', 'cenario', 'lugar', 'hora', 'tempo', 'luz', 'iluminacao', 'acao', 'obs', 'observacao', 'nota', 'plano', 'visual', 'imagem', 'descricao', 'prompt', 'genero', 'tom', 'clima', 'objetivo', 'sinopse', 'resumo', 'episodio', 'serie', 'voz', 'aparencia', 'personagem', 'personagens', 'elenco', 'legenda', 'texto', 'efeitos', 'efeitos sonoros', 'ambiente', 'movimento', 'enquadramento', 'style', 'camera movement', 'lighting', 'scene', 'sound', 'music'};

/// Lê um roteiro pronto, com título, personagens, cenas e falas do jeito que as pessoas escrevem. Sem nada disso, cada parágrafo é uma cena.
Draft readScript(String text, Draft base) {
  text = text.replaceAll('\r', '').trim();
  final cast = <Character>[], body = <String>[];
  var title = '', inCast = false, n = 0;
  final scenes = <int, (StringBuffer, StringBuffer, List<Line>)>{};
  final marked = text.split('\n').any(_mark.hasMatch);
  for (final raw in text.split('\n')) {
    final line = raw.trim(), plain = fold(line).replaceAll(RegExp(r'^[\W_]+|[\W_]+$'), '');
    if (line.isEmpty) {
      if (!marked) body.add('');
      continue;
    }
    final name = RegExp(r'^[\W_]*t[íi]tulo[\W_]*[:\-–][*\s]*(.+)$', caseSensitive: false).firstMatch(line);
    if (name != null) {
      title = _clean(name.group(1)!);
      continue;
    }
    if (RegExp(r'^(personagens?|elenco)( principais)?$').hasMatch(plain)) {
      inCast = true;
      continue;
    }
    final one = RegExp(r'^[\W_]*personagem\s*\d*[\W_]*[:\-–][*\s]*(.+)$', caseSensitive: false).firstMatch(line);
    if (_mark.hasMatch(line)) {
      inCast = false;
      scenes[++n] = (StringBuffer(line.replaceFirst(_mark, '').trim()), StringBuffer(), []);
      continue;
    }
    if (one != null || inCast && n == 0) {
      final c = _castLine(one?.group(1) ?? line.replaceFirst(RegExp(r'^[\s\-–—*•\d.)]+'), ''));
      if (c != null && !cast.any((x) => x.key == c.key)) cast.add(c);
      if (c != null || one != null) continue;
      inCast = false;
    }
    final english = RegExp(r'^[\W_]*prompt\s*\d*[\W_]*[:\-–][*\s]*(.+)$', caseSensitive: false).firstMatch(line);
    if (english != null && n > 0) {
      scenes[n]!.$2.write(english.group(1));
      continue;
    }
    final told = RegExp(r'^[\W_]*(?:fala|di[áa]logo)\s*\d*[\W_]*[:\-–][*\s]*(.+)$', caseSensitive: false).firstMatch(line), say = told == null ? _speaker.firstMatch(line) : null;
    final l = told != null ? parseLine(told.group(1)!) ?? (cast.isEmpty ? null : Line(cast.first.name, speakable(told.group(1)!))) : say == null || _notNames.contains(fold(say.group(1)!.trim())) ? null : parseLine(line);
    if (l != null && (marked ? n > 0 : true)) {
      if (marked) {
        scenes[n]!.$3.add(l);
      } else {
        body.add('\u0000${body.isEmpty ? 0 : 1}${jsonEncode(l.toJson())}');
      }
      continue;
    }
    if (!marked) {
      body.add(line);
    } else if (n > 0) {
      scenes[n]!.$1.write(' $line');
    }
  }
  final list = <Scene>[];
  if (marked) {
    for (final s in scenes.values) {
      final words = s.$1.toString().trim();
      if (words.isEmpty && s.$3.isEmpty) continue;
      list.add(Scene(words.isEmpty ? 'Os personagens conversam' : words, s.$2.isNotEmpty ? s.$2.toString().trim() : looksEnglish(words) ? words : '', s.$3));
    }
  } else {
    final now = StringBuffer(), said = <Line>[];
    void close() {
      final words = now.toString().trim();
      if (words.isNotEmpty || said.isNotEmpty) list.add(Scene(words.isEmpty ? 'Os personagens conversam' : words, looksEnglish(words) ? words : '', [...said]));
      now.clear();
      said.clear();
    }
    for (final b in body) {
      if (b.isEmpty) {
        // Falas em linhas separadas continuam na mesma cena.
        if (now.isNotEmpty) close();
      } else if (b.startsWith('\u0000')) {
        final l = Line.fromJson(jsonDecode(b.substring(2)) as Map<String, dynamic>);
        if (now.isEmpty && said.isEmpty && list.isNotEmpty) {
          final s = list.removeLast();
          now.write(s.text);
          said.addAll(s.lines);
        }
        said.add(l);
      } else {
        now.write('${now.isEmpty ? '' : ' '}$b');
      }
    }
    close();
  }
  final some = list.take(maxScenes).toList();
  return base.withFields({'title': title.isNotEmpty ? (title.length > 70 ? title.substring(0, 70).trim() : title) : base.title.isNotEmpty ? base.title : titleFrom(some.isEmpty ? text : some.first.text)}).withScenes(some).withCast(fullCast([for (final c in cast) base.member(c.name) ?? c], some));
}

/// "Vantor: 45 anos, barba grisalha. Voz grave e calma." A parte que fala da voz vai para a voz.
Character? _castLine(String s) {
  final m = RegExp(r'^([^:|–—(]{2,40}?)\s*[:|–—(]\s*(.+)$').firstMatch(s.trim());
  if (m == null) return null;
  final name = _clean(m.group(1)!), rest = m.group(2)!.replaceAll(RegExp(r'\)$'), ''), pieces = rest.split(RegExp(r'\s*\|\s*|(?<=[.;])\s+')).where((x) => x.trim().isNotEmpty).toList();
  if (name.isEmpty || name.split(' ').length > 5) return null;
  final voice = pieces.where((x) => RegExp(r'\b(voz|fala|sotaque|tom de voz)\b').hasMatch(fold(x))).toList();
  return Character(name: name, look: isNarrator(name) ? '' : _clean(pieces.where((x) => !voice.contains(x)).join(' ')), voice: _clean((voice.isEmpty && isNarrator(name) ? pieces : voice).join(' ')));
}

/// Passa uma cena para o inglês, com os detalhes que o modelo de vídeo precisa.
/// [before]: cenas já traduzidas, para um personagem que volta manter a mesma aparência.
List<Map<String, String>> translateMessages(String scene, String style, {String story = '', List<String> before = const []}) => [
      {'role': 'system', 'content': 'You turn scene descriptions written in Brazilian Portuguese into prompts for a video model. Answer with one English paragraph of 50 to 80 words and nothing else. Keep every detail given, and add appearance, place, one simple action, camera movement and light. Visual style: $style. Never add on-screen text or dialogue.${before.isEmpty ? '' : ' If a character, object or place already appears in the earlier prompts, repeat its description word for word: age, hair, clothes, colors.'}'},
      {'role': 'user', 'content': '${before.isEmpty ? '' : 'Earlier prompts:\n${before.join('\n')}\n\n'}${story.isEmpty ? scene : 'Whole video, for context only:\n$story\n\nWrite the prompt only for this scene:\n$scene'}'},
    ];

/// O personagem em inglês: a aparência para o modelo de imagem e a voz para o de voz.
List<Map<String, String>> characterMessages(Character c) => [
      {'role': 'system', 'content': '''You describe a fictional character in English for an image model and a voice model. Keep every detail given and fill what is missing with plausible, specific choices. Answer with exactly two lines and nothing else:
Look: age, origin, face, hair, eyes, one distinctive mark, clothes with colors, in 30 to 50 words
Voice: gender, age, pitch, timbre, pace and personality, in 15 to 30 words'''},
      {'role': 'user', 'content': 'Name: ${c.name}\nLook: ${c.look.isEmpty ? '-' : c.look}\nVoice: ${c.voice.isEmpty ? '-' : c.voice}'},
    ];

(String look, String voice) parseCharacter(String text) {
  String at(String k) => _clean(RegExp('^[\\W_]*$k[\\W_]*:(.+)\$', multiLine: true, caseSensitive: false).firstMatch(text)?.group(1) ?? '');
  return (at('look'), at('voice'));
}

/// A descrição completa para criar a voz.
String voicePrompt(Character c) {
  final own = c.voicePrompt.isNotEmpty ? c.voicePrompt : c.voice.isNotEmpty ? c.voice : c.narrator ? 'A 50-year-old male documentary narrator with a warm baritone voice, slow and captivating storytelling' : 'An adult with a natural, clear and expressive voice';
  return '${own.endsWith('.') ? own : '$own.'} Native Brazilian Portuguese accent, natural film acting, clean studio recording.';
}

const _units = ['zero', 'um', 'dois', 'três', 'quatro', 'cinco', 'seis', 'sete', 'oito', 'nove', 'dez', 'onze', 'doze', 'treze', 'quatorze', 'quinze', 'dezesseis', 'dezessete', 'dezoito', 'dezenove'];
const _tens = ['', '', 'vinte', 'trinta', 'quarenta', 'cinquenta', 'sessenta', 'setenta', 'oitenta', 'noventa'], _hundreds = ['', 'cento', 'duzentos', 'trezentos', 'quatrocentos', 'quinhentos', 'seiscentos', 'setecentos', 'oitocentos', 'novecentos'];

/// Um número por extenso, até 999.999.
String numberWords(int n) {
  if (n < 20) return _units[n];
  if (n < 100) return n % 10 == 0 ? _tens[n ~/ 10] : '${_tens[n ~/ 10]} e ${_units[n % 10]}';
  if (n == 100) return 'cem';
  if (n < 1000) return n % 100 == 0 ? _hundreds[n ~/ 100] : '${_hundreds[n ~/ 100]} e ${numberWords(n % 100)}';
  final k = n ~/ 1000, r = n % 1000, head = k == 1 ? 'mil' : '${numberWords(k)} mil';
  return r == 0 ? head : '$head${r < 100 || r % 100 == 0 ? ' e' : ''} ${numberWords(r)}';
}

/// O texto do jeito que se fala: números, horas, dinheiro e abreviações por extenso.
String spoken(String s) {
  String feminine(int n) => numberWords(n).replaceAll(RegExp(r'\bum\b'), 'uma').replaceAll(RegExp(r'\bdois\b'), 'duas').replaceAllMapped(RegExp(r'(\w+)entos\b'), (m) => '${m[1]}entas');
  for (final (a, b) in const [('Dr.', 'Doutor'), ('Dra.', 'Doutora'), ('Sr.', 'Senhor'), ('Sra.', 'Senhora'), ('nº', 'número'), ('etc.', 'etcétera'), ('km/h', 'quilômetros por hora')]) {
    s = s.replaceAll(RegExp('(?<![\\p{L}])${RegExp.escape(a)}', unicode: true), b);
  }
  s = s.replaceAllMapped(RegExp(r'\b(\d{1,2})(?:h|:)(\d{2})\b'), (m) => '${feminine(int.parse(m[1]!))}${m[2] == '00' ? ' ${int.parse(m[1]!) == 1 ? 'hora' : 'horas'}' : ' e ${numberWords(int.parse(m[2]!))}'}')
      .replaceAllMapped(RegExp(r'\b(\d{1,2})h\b'), (m) => '${feminine(int.parse(m[1]!))} ${int.parse(m[1]!) == 1 ? 'hora' : 'horas'}')
      .replaceAllMapped(RegExp(r'R\$\s?(\d{1,3}(?:\.\d{3})*|\d+)(?:,(\d{2}))?'), (m) => '${numberWords(int.parse(m[1]!.replaceAll('.', '')) % 1000000)} ${m[1] == '1' ? 'real' : 'reais'}${m[2] == null || m[2] == '00' ? '' : ' e ${numberWords(int.parse(m[2]!))} centavos'}')
      .replaceAllMapped(RegExp(r'\b(\d{1,6})(?= (?:horas?|vez(?:es)?|pessoas?|semanas?|noites?|manhãs?|tardes?|meninas?|mulheres?|crianças?|casas?|cartas?|portas?|chaves?|ruas?|cidades?|palavras?|mortes?|vidas?|filhas?|irmãs?|amigas?|balas?|perguntas?|partes?|fotos?|pistas?|salas?)\b)'), (m) => feminine(int.parse(m[1]!)))
      .replaceAllMapped(RegExp(r'\b(\d+),(\d+)'), (m) => '${numberWords(int.parse(m[1]!) % 1000000)} vírgula ${numberWords(int.parse(m[2]!) % 1000000)}')
      .replaceAllMapped(RegExp(r'\b\d{1,3}(?:\.\d{3})+\b|\b\d{1,6}\b'), (m) => numberWords(int.parse(m[0]!.replaceAll('.', '')) % 1000000));
  return s.replaceAll('%', ' por cento').replaceAll('&', ' e ').replaceAll(RegExp(r'\s+'), ' ').trim();
}

List<Map<String, String>> themesMessages(String subject, int count) => [
      {'role': 'system', 'content': 'Você sugere temas de vídeos curtos, sem falas, em português do Brasil. Responda só com uma lista numerada de $count temas diferentes, um por linha, cada um com até 15 palavras, concretos e fáceis de mostrar em imagens.'},
      {'role': 'user', 'content': subject.isEmpty ? 'Sugira temas variados.' : 'Assunto do canal: $subject'},
    ];

List<String> parseThemes(String text, int count) => [
      for (final l in text.split('\n')) if (RegExp(r'^\W*\d{1,2}[.)\-:]').hasMatch(l.trim())) _clean(l.trim().replaceFirst(RegExp(r'^\W*\d{1,2}[.)\-:]+'), '')).replaceAll(RegExp(r'\.$'), ''),
    ].where((t) => t.length > 3).take(count).toList();

/// O texto final que vai para o modelo de vídeo. O estilo vem no começo e no fim: só no fim, o modelo tende a ignorar.
String enginePrompt(Scene s, String style) {
  final text = (s.prompt.isEmpty ? s.text : s.prompt).trim(), look = styleOf(style);
  return '${look.lead}. ${text.endsWith('.') ? text : '$text.'} ${look.tags}.';
}

/// Pedidos com nudez ou sexo. O aplicativo não cria esse tipo de vídeo.
bool refuses(String text) {
  // "Sexo masculino" descreve um bebê, e "pelada" também é jogo de futebol.
  final t = fold(text).replaceAll(RegExp(r'\bsexos? (masculino|feminino|do bebe|dos bebes|oposto)\b'), ''), game = RegExp(r'\b(futebol|bola|jog\w+|time|campo|campinho|gol|craque|varzea|quadra)\b').hasMatch(t);
  return RegExp(r'\b((?<!olho )nu|nuas?|nudez|sexo|sexual|porno\w*|erotic[ao]s?|nude (wom[ae]n|m[ae]n|girls?|body|person)|naked|nsfw|hentai|striptease)\b').hasMatch(t) || !game && RegExp(r'\bpelad[ao]s?\b').hasMatch(t);
}
