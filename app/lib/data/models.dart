import 'dart:convert';
import 'dart:math';

import '../ai/models.dart';
import '../core/catalog.dart';
import '../core/util.dart';

String _s(Object? v) => v is String ? v : '';
int? _i(Object? v) => v is num ? v.toInt() : null;

/// Uma fala: quem diz, de que jeito e as palavras.
class Line {
  const Line(this.who, this.text, [this.tone = '']);
  final String who, text, tone;
  factory Line.fromJson(Map<String, dynamic> j) => Line(_s(j['who']), _s(j['text']), _s(j['tone']));
  Map<String, dynamic> toJson() => {'who': who, 'text': text, if (tone.isNotEmpty) 'tone': tone};

  /// O narrador fala fora da imagem.
  bool get narrated => isNarrator(who);
}

bool isNarrator(String name) => RegExp(r'^(o |a )?(narrador|narradora|narracao|narrativa|locutor|locutora|voz off|voz em off|off)\b').hasMatch(fold(name));

/// Nomes iguais escritos de jeitos diferentes: "VANTOR", "Vantor ".
String nameKey(String name) => isNarrator(name) ? 'narrador' : fold(name).replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();

/// Alguém do elenco. A aparência e a voz ficam guardadas para serem as mesmas em todas as cenas e episódios.
/// [look] e [voice] são o que a pessoa lê; [lookPrompt] e [voicePrompt], o mesmo em inglês, para os modelos.
class Character {
  const Character({this.id = '', required this.name, this.look = '', this.lookPrompt = '', this.voice = '', this.voicePrompt = '', this.owner = '', this.seed = 1, this.createdAt = 0});
  final String id, name, look, lookPrompt, voice, voicePrompt;

  /// A série, ou a conversa quando o vídeo não é de uma série.
  final String owner;

  /// Muda quando a pessoa pede outro rosto ou outra voz.
  final int seed, createdAt;
  bool get narrator => isNarrator(name);
  String get key => nameKey(name);
  factory Character.fromJson(Map<String, dynamic> j) => Character(id: _s(j['id']), name: _s(j['name']), look: _s(j['look']), lookPrompt: _s(j['look_prompt']), voice: _s(j['voice']), voicePrompt: _s(j['voice_prompt']), owner: _s(j['owner']), seed: _i(j['seed']) ?? 1, createdAt: _i(j['created_at']) ?? 0);
  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'look': look, 'look_prompt': lookPrompt, 'voice': voice, 'voice_prompt': voicePrompt, 'owner': owner, 'seed': seed, 'created_at': createdAt};
  Character withFields(Map<String, dynamic> changes) => Character.fromJson({...toJson(), ...changes});
}

/// Uma série: o que vale para todos os episódios.
class Series {
  const Series({required this.id, required this.name, this.about = '', this.style = 'Cinema', this.shape = Shape.wide, this.createdAt = 0});
  final String id, name, about, style;
  final Shape shape;
  final int createdAt;
  factory Series.fromRow(Map<String, Object?> r) => Series(id: _s(r['id']), name: _s(r['name']), about: _s(r['about']), style: styleOf(_s(r['style'])).name, shape: Shape.of(_s(r['shape'])), createdAt: _i(r['created_at']) ?? 0);
  Map<String, Object?> toRow() => {'id': id, 'name': name, 'about': about, 'style': style, 'shape': shape.name, 'created_at': createdAt};
}

/// Uma cena: o que a pessoa lê, em português, o que vai para o modelo, em inglês, e as falas.
class Scene {
  const Scene(this.text, [this.prompt = '', this.lines = const [], this.take = 0]);
  final String text, prompt;
  final List<Line> lines;

  /// Quantas vezes a pessoa pediu outra versão: muda o resultado sem mudar a descrição.
  final int take;
  factory Scene.fromJson(Map<String, dynamic> j) => Scene(_s(j['text']), _s(j['prompt']), [for (final l in j['lines'] as List? ?? const []) Line.fromJson((l as Map).cast<String, dynamic>())], _i(j['take']) ?? 0);
  Map<String, dynamic> toJson() => {'text': text, 'prompt': prompt, if (lines.isNotEmpty) 'lines': [for (final l in lines) l.toJson()], if (take > 0) 'take': take};
  Scene again() => Scene(text, prompt, lines, take + 1);
}

/// Quanto dura uma fala, antes de a voz ser criada: cerca de 14 letras por segundo, com a respiração.
double speechSeconds(String text) => max(0.9, text.trim().length / 14) + 0.35;

/// Como a imagem se mexe.
enum Motion {
  film('Filmado', 'A IA anima as pessoas e o lugar'), photo('Fotográfico', 'Imagens paradas em alta qualidade, com a câmera em movimento. Muito mais rápido');
  const Motion(this.label, this.about);
  final String label, about;
  static Motion of(String? s) => values.where((x) => x.name == s).firstOrNull ?? film;
}

enum Subtitles {
  none('Sem legenda', ''), file('Arquivo separado', 'Um .srt ao lado do vídeo, para o YouTube'), burned('Na imagem', 'Fica gravada no vídeo');
  const Subtitles(this.label, this.about);
  final String label, about;
  static Subtitles of(String? s) => values.where((x) => x.name == s).firstOrNull ?? file;
}

/// Um vídeo pronto para gerar.
class Draft {
  const Draft({this.title = '', this.scenes = const [], this.cast = const [], this.series = '', this.style = 'Cinema', this.shape = Shape.wide, this.grade, this.seconds = 5, this.linked = false, this.speech = true, this.subtitles = Subtitles.file, this.motion = Motion.film, this.image = '', this.music = '', this.seed, this.redo, this.notes = const []});
  final String title, style;

  /// Avisos da conferência do vídeo pronto, como "Cena 2: as cores piscam".
  final List<String> notes;
  final List<Scene> scenes;

  /// Quem aparece ou fala neste vídeo.
  final List<Character> cast;

  /// Série de que este vídeo é um episódio. Vazio: vídeo avulso.
  final String series;
  final Shape shape;

  /// Nulo: a melhor qualidade. O computador só muda o tempo.
  final Grade? grade;

  /// Segundos de uma cena sem falas. Com falas, a cena dura o tempo delas.
  final int seconds;

  /// Cada cena começa no último quadro da anterior.
  final bool linked;

  /// Criar as vozes das falas.
  final bool speech;
  final Subtitles subtitles;
  final Motion motion;

  /// Caminhos da foto que abre o vídeo e da trilha sonora. Vazios: sem foto, sem som.
  final String image, music;
  final int? seed;

  /// Aproveita cenas de outra criação: {video: id, map: {cena nova: cena de lá}}. As que não estão no mapa são criadas.
  /// A versão 1.0 guardava {video: id, scene: a única a criar, ou -1}.
  final Map<String, dynamic>? redo;

  /// Cenas que já existem em outra pasta: número aqui e número lá.
  Map<int, int> get kept {
    final r = redo;
    if (r == null) return const {};
    if (r['map'] case final Map m) return {for (final e in m.entries) int.parse('${e.key}'): (e.value as num).toInt()};
    final only = _i(r['scene']);
    return {for (var i = 0; i < scenes.length; i++) if (i != only) i: i};
  }

  bool get ready => scenes.isNotEmpty;
  bool get speaks => speech && scenes.any((s) => s.lines.isNotEmpty);

  /// Duração prevista de uma cena: o tempo das falas ou o escolhido, o que for maior.
  double sceneSeconds(int i) => max(seconds.toDouble(), !speech || scenes[i].lines.isEmpty ? 0 : scenes[i].lines.fold(0.8, (n, l) => n + speechSeconds(l.text)));
  int get totalSeconds => [for (var i = 0; i < scenes.length; i++) sceneSeconds(i)].fold(0.0, (a, b) => a + b).round();
  Character? member(String name) => cast.where((c) => c.key == nameKey(name)).firstOrNull;

  /// Quem aparece na imagem de uma cena: quem fala e quem é citado no texto.
  List<Character> visible(int i) {
    final text = ' ${fold('${scenes[i].text} ${scenes[i].prompt}').replaceAll(RegExp(r'[^a-z0-9]+'), ' ')} ';
    return [for (final c in cast) if (!c.narrator && (text.contains(' ${c.key} ') || scenes[i].lines.any((l) => nameKey(l.who) == c.key))) c];
  }

  factory Draft.fromJson(Map<String, dynamic> j) => Draft(title: _s(j['title']), scenes: [for (final s in j['scenes'] as List? ?? const []) Scene.fromJson((s as Map).cast<String, dynamic>())], cast: [for (final c in j['cast'] as List? ?? const []) Character.fromJson((c as Map).cast<String, dynamic>())], series: _s(j['series']), style: styleOf(_s(j['style'])).name,
      shape: Shape.of(_s(j['shape'])), grade: Grade.of(_s(j['grade'])), seconds: (_i(j['seconds']) ?? 5).clamp(2, 15), linked: j['linked'] == true, speech: j['speech'] != false, subtitles: Subtitles.of(_s(j['subtitles'])), motion: Motion.of(_s(j['motion'])), image: _s(j['image']), music: _s(j['music']), seed: _i(j['seed']), redo: (j['redo'] as Map?)?.cast<String, dynamic>(), notes: [for (final n in j['notes'] as List? ?? const []) '$n']);

  Map<String, dynamic> toJson() => {'title': title, 'scenes': [for (final s in scenes) s.toJson()], 'cast': [for (final c in cast) c.toJson()], 'series': series, 'style': style, 'shape': shape.name, 'grade': grade?.name, 'seconds': seconds, 'linked': linked, 'speech': speech, 'subtitles': subtitles.name, 'motion': motion.name, 'image': image, 'music': music, 'seed': seed, 'redo': redo, 'notes': notes};
  Draft withFields(Map<String, dynamic> changes) => Draft.fromJson({...toJson(), ...changes});
  Draft withScenes(List<Scene> list) => withFields({'scenes': [for (final s in list) s.toJson()]});
  Draft withCast(List<Character> list) => withFields({'cast': [for (final c in list) c.toJson()]});
}

/// Uma conversa, com o vídeo que está sendo feito nela.
class Project {
  const Project({required this.id, required this.title, required this.draft, required this.updatedAt});
  final String id, title;
  final Draft draft;
  final int updatedAt;
  factory Project.fromRow(Map<String, Object?> r) => Project(id: r['id'] as String, title: r['title'] as String, updatedAt: r['updated_at'] as int, draft: Draft.fromJson(jsonDecode(r['draft'] as String) as Map<String, dynamic>));
}

/// [role]: user, assistant, task (geração), model (falta baixar um modelo) ou error.
class ChatMessage {
  const ChatMessage({required this.id, required this.role, required this.content, this.draft, this.taskId, required this.createdAt});
  final String id, role, content;
  final Draft? draft;
  final String? taskId;
  final int createdAt;
  factory ChatMessage.fromRow(Map<String, Object?> r) => ChatMessage(id: r['id'] as String, role: r['role'] as String, content: r['content'] as String, taskId: r['task_id'] as String?,
      draft: r['draft'] == null ? null : Draft.fromJson(jsonDecode(r['draft'] as String) as Map<String, dynamic>), createdAt: r['created_at'] as int);
}

class Film {
  const Film({required this.id, required this.title, this.projectId = '', this.durationMs = 0, this.width = 0, this.height = 0, this.model = '', this.params = const Draft(), this.size = 0, this.tookS = 0, required this.createdAt});
  final String id, title, projectId, model;
  final int durationMs, width, height, size, tookS, createdAt;
  final Draft params;
  factory Film.fromRow(Map<String, Object?> r) => Film(id: r['id'] as String, title: r['title'] as String, projectId: r['project_id'] as String, durationMs: r['duration_ms'] as int, width: r['width'] as int, height: r['height'] as int,
      model: r['model'] as String, params: Draft.fromJson(jsonDecode(r['params'] as String) as Map<String, dynamic>), size: r['size'] as int, tookS: r['took_s'] as int, createdAt: r['created_at'] as int);
  Map<String, Object?> toRow() => {'id': id, 'title': title, 'project_id': projectId, 'duration_ms': durationMs, 'width': width, 'height': height, 'model': model, 'params': jsonEncode(params.toJson()), 'size': size, 'took_s': tookS, 'created_at': createdAt};
}

class GenTask {
  const GenTask({required this.id, required this.projectId, required this.status, this.error = '', required this.request, required this.createdAt});
  final String id, projectId, status, error;
  final Draft request;
  final int createdAt;
  factory GenTask.fromRow(Map<String, Object?> r) => GenTask(id: r['id'] as String, projectId: r['project_id'] as String, status: r['status'] as String, error: r['error'] as String, createdAt: r['created_at'] as int,
      request: Draft.fromJson(jsonDecode(r['request'] as String) as Map<String, dynamic>));
  Map<String, Object?> toRow() => {'id': id, 'project_id': projectId, 'status': status, 'error': error, 'request': jsonEncode(request.toJson()), 'created_at': createdAt};
}
