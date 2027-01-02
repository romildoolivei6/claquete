import 'dart:math';

import '../core/catalog.dart';
import '../data/models.dart';
import 'models.dart';
import 'sound.dart';

/// Um plano: o pedaço de uma cena filmado de uma vez, sem corte.
class Shot {
  const Shot({required this.start, required this.frames, this.lines = const [], this.close = ''});

  /// Primeiro quadro, dentro da cena, e quantos quadros tem.
  final int start, frames;

  /// Falas que acontecem neste plano.
  final List<int> lines;

  /// Quem ocupa a imagem, em um plano de perto. Vazio: o plano mostra o lugar e todo mundo.
  final String close;
  double get at => start / fps;
  double get seconds => frames / fps;
  double get end => at + seconds;
}

/// Divide uma cena em planos de até [most] segundos. Os cortes caem entre as falas sempre que dá, como em um filme.
List<Shot> planShots(double seconds, List<Cue> cues, {required double most, List<String> visible = const [], bool perSpeaker = true}) {
  const least = 1.6;
  final cuts = <double>[0];
  while (seconds - cuts.last > most + 0.01) {
    final from = cuts.last, left = seconds - from;
    final good = [for (var i = 0; i + 1 < cues.length; i++) (cues[i].end + cues[i + 1].at) / 2].where((c) => c - from >= least && c - from <= most && seconds - c >= least).toList();
    cuts.add(good.isNotEmpty ? good.last : from + (left < most + least ? left / 2 : min(most, left / (left / most).ceil())));
  }
  // Com duas pessoas conversando, a câmera muda quando muda quem fala.
  if (perSpeaker) {
    for (var i = 0; i + 1 < cues.length; i++) {
      final c = (cues[i].end + cues[i + 1].at) / 2;
      if (nameKey(cues[i].who) != nameKey(cues[i + 1].who) && cuts.every((x) => (x - c).abs() >= least) && seconds - c >= least) cuts.add(c);
    }
    cuts.sort();
  }
  final ends = [for (final c in cuts.skip(1)) (c * fps).round(), (seconds * fps).round()], out = <Shot>[];
  var start = 0;
  for (final (i, end) in ends.indexed) {
    final a = start / fps, b = end / fps, said = [for (final (k, c) in cues.indexed) if (c.at < b - 0.05 && c.end > a + 0.05) k];
    final who = {for (final k in said) if (!isNarrator(cues[k].who)) nameKey(cues[k].who)};
    // O primeiro plano apresenta o lugar quando há mais de uma pessoa; depois, perto de quem fala.
    final near = who.length == 1 && visible.contains(who.first) && (visible.length == 1 || i > 0 || ends.length == 1 && said.length == 1 && visible.length < 3) ? who.first : '';
    out.add(Shot(start: start, frames: end - start, lines: said, close: near));
    start = end;
  }
  return out;
}

String _end(String s) => s.isEmpty || RegExp(r'[.!?]$').hasMatch(s) ? s : '$s.';

/// O que o modelo de imagem precisa para o primeiro quadro de um plano. As imagens de referência vão na ordem: elenco e, por último, o lugar.
String stillPrompt(Scene s, Shot shot, String style, {List<Character> cast = const [], bool place = false}) {
  final look = styleOf(style), near = cast.where((c) => c.key == shot.close).firstOrNull;
  final people = [for (final (i, c) in cast.indexed) '${c.name} is the person from image ${i + 1}${c.lookPrompt.isEmpty ? '' : ': ${c.lookPrompt.replaceAll(RegExp(r'[.\s]+$'), '')}'}.'];
  return [
    '${look.lead}, a single still frame.',
    near != null ? 'Medium close-up of ${near.name}, face clearly visible at eye level, natural expression in the middle of a conversation.' : cast.length > 1 ? 'Medium wide shot with everyone in frame.' : '',
    _end(s.prompt.isEmpty ? s.text : s.prompt), ...people,
    if (cast.isNotEmpty) 'Keep each face, hair and outfit exactly as in the reference images. Each person appears only once.',
    if (place) 'The place, light and colors are the same as in image ${cast.length + 1}, seen from a new camera angle.',
    '${look.tags}. No text, no captions, no watermark.',
  ].where((x) => x.isNotEmpty).join(' ');
}

/// O retrato que apresenta um personagem ao modelo de imagem.
String portraitPrompt(Character c, String style) => '${styleOf(style).lead}. Character portrait of ${_end(c.lookPrompt.isEmpty ? (c.look.isEmpty ? c.name : c.look) : c.lookPrompt)} Medium shot from the waist up, facing the camera, neutral expression, both eyes visible, plain soft grey background, soft studio light. Only one person. ${styleOf(style).tags}. No text.';

/// O texto do plano para o modelo de vídeo que começa de uma imagem.
String motionPrompt(Scene s, Shot shot, String style, List<Cue> cues, {List<Character> cast = const []}) {
  final look = styleOf(style), who = {for (final k in shot.lines) if (!isNarrator(cues[k].who)) nameKey(cues[k].who)}, names = [for (final c in cast) if (who.contains(c.key)) c.name];
  return [
    '${look.lead}.', _end(s.prompt.isEmpty ? s.text : s.prompt),
    if (names.isNotEmpty) '${names.join(' and ')} ${names.length == 1 ? 'speaks' : 'speak'}, lips moving naturally with clear articulation, subtle head movement and blinking.',
    if (shot.close.isNotEmpty) 'Steady medium close-up, very slow push in.', '${look.tags}.',
  ].join(' ');
}

/// O pedido para o MiniMax H3, que cria a imagem e o som juntos. [people] são as imagens de referência, na ordem; [voices], as amostras de voz.
String jointPrompt(Scene s, Shot shot, String style, List<Cue> cues, {List<Character> people = const [], List<Character> voices = const [], bool place = false, String language = 'Portuguese'}) {
  final look = styleOf(style), ids = <String, String>{}, said = [for (final k in shot.lines) cues[k]];
  for (final c in said) {
    ids.putIfAbsent(nameKey(c.who), () => 'S${ids.length + 1}');
  }
  String subject(Character c) => '<Subject ${people.indexOf(c) + 1}>';
  Character? of(String who) => [...people, ...voices].where((c) => c.key == nameKey(who)).firstOrNull;
  String speaker(Cue c) {
    final p = of(c.who), id = ids[nameKey(c.who)]!, v = voices.indexWhere((x) => x.key == nameKey(c.who)), voice = v < 0 ? '' : ', in the voice timbre referenced from <Audio ${v + 1}>';
    if (p != null && people.contains(p)) return '${subject(p)} ($id)$voice, says';
    return isNarrator(c.who) || p == null || !people.contains(p) ? 'An off-screen narrator ($id)$voice says in voiceover' : 'A person ($id)$voice says';
  }

  var text = s.prompt.isEmpty ? s.text : s.prompt;
  for (final c in people) {
    text = text.replaceAll(RegExp('\\b${RegExp.escape(c.name)}\\b', caseSensitive: false), subject(c));
  }
  final near = people.where((c) => c.key == shot.close).firstOrNull;
  return [
    'subject_definitions:',
    for (final (i, c) in people.indexed) '<Subject ${i + 1}> is the person in <Picture ${i + 1}>${c.lookPrompt.isEmpty ? '' : ', ${_end(c.lookPrompt)}'}',
    if (place) '<Subject ${people.length + 1}> is the place in <Picture ${people.length + 1}>, with its light and colors.',
    for (final (i, c) in voices.indexed) '<Audio ${i + 1}> is the voice-timbre reference for ${people.contains(c) ? subject(c) : 'the off-screen narrator'}${ids[c.key] == null ? '' : ' (${ids[c.key]})'}.',
    '', 'summary:', '[reference generation${voices.isEmpty ? '' : ' + audio reference'}] One continuous shot of ${people.isEmpty ? 'the scene' : people.map(subject).join(' and ')}.',
    '', 'retention_analysis:',
    for (final (i, _) in people.indexed) '<Subject ${i + 1}> (appears in [Shot 1]): fully_preserved - same face, hair and clothes as the reference.',
    for (final (i, _) in voices.indexed) '<Audio ${i + 1}>: reference - only the timbre, never the words.',
    '', 'detailed_description:', '${look.lead}. ${look.tags}.',
    '[Shot 1] ${near != null ? 'Medium close-up at eye level on ${subject(near)}. ' : people.length > 1 ? 'Medium wide shot with everyone in frame. ' : ''}${_end(text)}${place ? ' The place is <Subject ${people.length + 1}>.' : ''}',
    for (final c in said) '${speaker(c)}: <d>[$language] ${_end(c.text)}</d>',
    if (said.isEmpty) 'Nobody speaks.' else if (said.every((c) => !isNarrator(c.who))) 'Lips move in sync with the words. Nobody else speaks.' else if (people.isNotEmpty && said.every((c) => isNarrator(c.who))) 'Everyone on screen keeps their lips closed.',
    '', 'overall_soundscape:', 'Natural ambience and physical sounds of this place, quiet under the voices.', '', 'non_diegetic_music:', 'N/A',
  ].join('\n');
}
