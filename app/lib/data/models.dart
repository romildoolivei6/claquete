import 'dart:convert';

import '../ai/models.dart';
import '../core/catalog.dart';

String _s(Object? v) => v is String ? v : '';
int? _i(Object? v) => v is num ? v.toInt() : null;

/// Uma cena: o que a pessoa lê, em português, e o que vai para o modelo, em inglês.
class Scene {
  const Scene(this.text, [this.prompt = '']);
  final String text, prompt;
  factory Scene.fromJson(Map<String, dynamic> j) => Scene(_s(j['text']), _s(j['prompt']));
  Map<String, dynamic> toJson() => {'text': text, 'prompt': prompt};
}

/// Um vídeo pronto para gerar.
class Draft {
  const Draft({this.title = '', this.scenes = const [], this.style = 'Cinema', this.shape = Shape.wide, this.grade, this.seconds = 5, this.linked = false, this.image = '', this.music = '', this.seed, this.redo, this.notes = const []});
  final String title, style;

  /// Avisos da conferência do vídeo pronto, como "Cena 2: as cores piscam".
  final List<String> notes;
  final List<Scene> scenes;
  final Shape shape;

  /// Nulo: o aplicativo escolhe pelo computador.
  final Grade? grade;

  /// Segundos de cada cena.
  final int seconds;

  /// Cada cena começa no último quadro da anterior.
  final bool linked;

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
  int get totalSeconds => scenes.length * seconds;

  factory Draft.fromJson(Map<String, dynamic> j) => Draft(title: _s(j['title']), scenes: [for (final s in j['scenes'] as List? ?? const []) Scene.fromJson((s as Map).cast<String, dynamic>())], style: styleOf(_s(j['style'])).name,
      shape: Shape.of(_s(j['shape'])), grade: Grade.of(_s(j['grade'])), seconds: (_i(j['seconds']) ?? 5).clamp(2, 5), linked: j['linked'] == true, image: _s(j['image']), music: _s(j['music']), seed: _i(j['seed']), redo: (j['redo'] as Map?)?.cast<String, dynamic>(), notes: [for (final n in j['notes'] as List? ?? const []) '$n']);

  Map<String, dynamic> toJson() => {'title': title, 'scenes': [for (final s in scenes) s.toJson()], 'style': style, 'shape': shape.name, 'grade': grade?.name, 'seconds': seconds, 'linked': linked, 'image': image, 'music': music, 'seed': seed, 'redo': redo, 'notes': notes};
  Draft withFields(Map<String, dynamic> changes) => Draft.fromJson({...toJson(), ...changes});
  Draft withScenes(List<Scene> list) => withFields({'scenes': [for (final s in list) s.toJson()]});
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
