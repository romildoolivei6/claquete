import '../core/catalog.dart';
import '../core/util.dart';
import '../data/models.dart';
import 'models.dart';

const maxScenes = 12;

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
  final count = RegExp(r' (\d{1,2}|uma|duas|tres|quatro|cinco|seis|sete|oito|nove|dez) cenas? ').firstMatch(t)?.group(1);
  var scenes = count == null ? null : int.tryParse(count) ?? _numbers[count];
  final long = RegExp(r' (\d{1,3}) ?(s|seg|segundos?|min|minutos?) ').firstMatch(t);
  final total = long == null ? null : int.parse(long.group(1)!) * (long.group(2)!.startsWith('m') ? 60 : 1);
  if (scenes == null && total != null) scenes = scenesFor(total, sceneSeconds);
  final touches = has(['cena', 'cenas', 'historia', 'personagem', 'tira', 'tire', 'inclui', 'inclua', 'coloca', 'coloque', 'troca', 'troque', 'muda', 'mude', 'mostra', 'mostre', 'sobre', 'final', 'comeco']) && !has(['muda para', 'mude para', 'troca para', 'troque para', 'muda o estilo', 'muda o formato']);
  final some = style != null || shape != null;
  return Request(scenes: scenes?.clamp(1, maxScenes), style: style, shape: shape, totalS: total,
      approved: hasDraft && words <= 7 && !some && scenes == null && plain.split(' ').every(_approveWords.contains) && _approve.any((a) => plain == a || plain.startsWith('$a ')), onlySettings: hasDraft && words <= 10 && !touches && some && scenes == null);
}

final _mark = RegExp(r'^[\W_]*(?:cena|scene)\s*(\d{1,2})[\W_]*?(?:[:.\-–—)]|$)[*\s]*', caseSensitive: false);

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
String writerPrompt(int? scenes, String style) => '''Você é o roteirista do Claquete e cria ideias originais de vídeos curtos, sem falas e sem texto na tela. Cada cena dura poucos segundos e mostra uma única ação simples, que dá para filmar.

Responda sempre neste formato, sem nenhum comentário, com ${scenes == null ? 'três cenas' : scenes == 1 ? 'uma cena' : '$scenes cenas'}:
Título: nome curto do vídeo
Cena 1: o que aparece e o que acontece, em português, em uma ou duas frases
Prompt 1: the same scene in English, 50 to 80 words: visual style first, then who or what, appearance, place, one action, camera movement, light
${scenes == 1 ? '' : 'Cena 2: ...\nPrompt 2: ...\n'}
Regras:
- Estilo visual: $style. Comece cada Prompt por ele, em inglês: ${styleOf(style).lead}.
- As cenas contam uma história, com começo, meio e fim.
- Se um personagem volta em outra cena, repita no Prompt em inglês a mesma descrição completa dele: idade, cabelo, roupa, cor. O modelo de vídeo não lembra da cena anterior.
- Não use pessoas famosas nem personagens de filmes, jogos ou desenhos conhecidos.''';

String formatPlan(Draft d) => 'Título: ${d.title}\n${[for (final (i, s) in d.scenes.indexed) 'Cena ${i + 1}: ${s.text}${s.prompt.isEmpty ? '' : '\nPrompt ${i + 1}: ${s.prompt}'}'].join('\n')}';

List<Map<String, String>> ideaMessages(String request, {int? scenes, required String style, Draft? current}) => [
      {'role': 'system', 'content': writerPrompt(scenes ?? current?.scenes.length, style)},
      if (current != null && current.ready) ...[
        {'role': 'user', 'content': current.title.isEmpty ? 'Crie o vídeo.' : 'Crie o vídeo "${current.title}".'},
        {'role': 'assistant', 'content': formatPlan(current)},
        {'role': 'user', 'content': '$request\n\nMude só o que pedi. Mantenha o personagem principal, o assunto e as cenas que não citei. Responda com o roteiro inteiro, no mesmo formato.'},
      ] else
        {'role': 'user', 'content': request},
    ];

/// Cenas citadas pelo número: "troca a cena 2 por uma praia". Vazio se o pedido vale para o roteiro todo.
Set<int> scenesCited(String request) {
  final t = ' ${fold(request).replaceAll(RegExp(r'[^a-z0-9 ]+'), ' ').replaceAll(RegExp(r'\s+'), ' ')} ';
  // "depois da cena 2" e "igual à cena 1" falam de outra cena, e não do que mudar.
  if (RegExp(r'\b(depois|antes|entre|igual|junta|junte|inverte|inverta|ordem|todas?|resto|outras?|final)\b').hasMatch(t)) return const {};
  return {for (final m in RegExp(r' cenas? (\d{1,2})(?: e (\d{1,2}))?(?= )').allMatches(t)) for (final g in [m.group(1), m.group(2)]) if (g != null) int.parse(g) - 1};
}

/// Se a pessoa citou uma cena, as outras ficam como estavam, mesmo que o roteirista tenha mexido nelas.
Draft keepOthers(Draft old, Draft now, String request) {
  final cited = scenesCited(request);
  if (cited.isEmpty || cited.any((i) => i >= old.scenes.length) || old.scenes.length != now.scenes.length) return now;
  return now.withScenes([for (var i = 0; i < old.scenes.length; i++) cited.contains(i) ? now.scenes[i] : old.scenes[i]]).withFields({'title': old.title});
}

String _clean(String s) => s.replaceAll(RegExp(r'^[*_#"“\s]+|[*_"”\s]+$'), '').replaceAll(RegExp(r'\s+'), ' ').trim();

/// Lê a resposta do roteirista. Nulo quando não veio um roteiro utilizável.
Draft? parsePlan(String text, Draft base) {
  final label = RegExp(r'^[\W_]*(t[íi]tulo|cena|prompt)\s*(\d{1,2})?[\W_]*?[:\-–][*\s]*(.*)$', caseSensitive: false);
  final scene = <int, String>{}, prompt = <int, String>{};
  var title = '', last = ('', 0);
  for (final line in text.replaceAll('```', '').split('\n')) {
    final m = label.firstMatch(line.trim());
    if (m == null) {
      // Continuação da linha de cima.
      if (line.trim().isEmpty) continue;
      if (last.$1 == 'cena') scene[last.$2] = '${scene[last.$2]} ${line.trim()}';
      if (last.$1 == 'prompt') prompt[last.$2] = '${prompt[last.$2]} ${line.trim()}';
      continue;
    }
    final kind = fold(m.group(1)!), body = m.group(3)!;
    if (kind == 'titulo') {
      if (title.isEmpty) title = _clean(body).replaceAll(RegExp(r'\.$'), '');
      last = ('titulo', 0);
      continue;
    }
    final n = int.tryParse(m.group(2) ?? '') ?? (kind == 'cena' ? scene.length + 1 : scene.length);
    (kind == 'cena' ? scene : prompt)[n] = body;
    last = (kind, n);
  }
  final list = [for (final n in scene.keys.toList()..sort()) if (_clean(scene[n]!).length > 3) Scene(_clean(scene[n]!), _clean(prompt[n] ?? ''))];
  if (list.isEmpty) return null;
  final name = title.isEmpty ? (base.title.isEmpty ? titleFrom(list.first.text) : base.title) : title.length > 70 ? title.substring(0, 70).trim() : title;
  return base.withFields({'title': name}).withScenes(list.take(maxScenes).toList());
}

/// Passa uma cena para o inglês, com os detalhes que o modelo de vídeo precisa.
/// [before]: cenas já traduzidas, para um personagem que volta manter a mesma aparência.
List<Map<String, String>> translateMessages(String scene, String style, {String story = '', List<String> before = const []}) => [
      {'role': 'system', 'content': 'You turn scene descriptions written in Brazilian Portuguese into prompts for a video model. Answer with one English paragraph of 50 to 80 words and nothing else. Keep every detail given, and add appearance, place, one simple action, camera movement and light. Visual style: $style. Never add on-screen text or dialogue.${before.isEmpty ? '' : ' If a character, object or place already appears in the earlier prompts, repeat its description word for word: age, hair, clothes, colors.'}'},
      {'role': 'user', 'content': '${before.isEmpty ? '' : 'Earlier prompts:\n${before.join('\n')}\n\n'}${story.isEmpty ? scene : 'Whole video, for context only:\n$story\n\nWrite the prompt only for this scene:\n$scene'}'},
    ];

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
