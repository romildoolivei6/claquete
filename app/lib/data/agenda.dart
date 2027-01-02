import 'dart:convert';

import 'models.dart';

enum Repeat {
  none('Não repete'), daily('Todo dia'), weekly('Toda semana'), monthly('Todo mês');
  const Repeat(this.label);
  final String label;
}

/// Um tema marcado no calendário.
class Plan {
  const Plan({required this.id, required this.theme, required this.day, this.minute = 540, this.repeat = Repeat.none, this.ready = false, this.scenes = 3, this.options = const Draft(), required this.createdAt});
  final String id, theme;

  /// Primeiro dia, sem hora.
  final DateTime day;

  /// Minutos depois da meia-noite.
  final int minute;
  final Repeat repeat;

  /// O tema já é a descrição pronta da cena: não passa pelo roteirista.
  final bool ready;
  final int scenes;

  /// Formato, estilo, qualidade e trilha.
  final Draft options;
  final int createdAt;

  String get time => '${'${minute ~/ 60}'.padLeft(2, '0')}:${'${minute % 60}'.padLeft(2, '0')}';
  DateTime at(DateTime d) => DateTime(d.year, d.month, d.day, minute ~/ 60, minute % 60);

  /// O tema cai neste dia?
  bool on(DateTime d) {
    final n = dayNumber(d) - dayNumber(day);
    if (n < 0) return false;
    return switch (repeat) {
      Repeat.none => n == 0, Repeat.daily => true, Repeat.weekly => n % 7 == 0,
      // Dia 31 em mês curto: vale o último dia do mês.
      Repeat.monthly => d.day == day.day || (d.day < day.day && DateTime(d.year, d.month, d.day + 1).month != d.month),
    };
  }

  factory Plan.fromRow(Map<String, Object?> r) => Plan(id: r['id'] as String, theme: r['theme'] as String, day: parseDay(r['day'] as String), minute: r['minute'] as int, repeat: Repeat.values.byName(r['repeat'] as String), ready: r['ready'] == 1,
      scenes: r['scenes'] as int, options: Draft.fromJson(jsonDecode(r['options'] as String) as Map<String, dynamic>), createdAt: r['created_at'] as int);
  Map<String, Object?> toRow() => {'id': id, 'theme': theme, 'day': dayKey(day), 'minute': minute, 'repeat': repeat.name, 'ready': ready ? 1 : 0, 'scenes': scenes, 'options': jsonEncode(options.toJson()), 'created_at': createdAt};
}

/// O que aconteceu com um tema em um dia. [status]: running, retry (vai tentar de novo), completed, failed ou skipped.
class Run {
  const Run({required this.planId, required this.day, required this.status, this.projectId = '', this.videoId = '', this.error = '', this.attempts = 1});
  final String planId, day, status, projectId, videoId, error;

  /// Quantas vezes já começou. Depois de duas quedas, espera a pessoa.
  final int attempts;
  factory Run.fromRow(Map<String, Object?> r) => Run(planId: r['plan_id'] as String, day: r['day'] as String, status: r['status'] as String, projectId: r['project_id'] as String, videoId: r['video_id'] as String, error: r['error'] as String, attempts: r['attempts'] as int? ?? 1);
  Map<String, Object?> toRow() => {'attempts': attempts, 'plan_id': planId, 'day': day, 'status': status, 'project_id': projectId, 'video_id': videoId, 'error': error};
}

int dayNumber(DateTime d) => DateTime.utc(d.year, d.month, d.day).millisecondsSinceEpoch ~/ 86400000;
String dayKey(DateTime d) => '${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}';
DateTime parseDay(String s) => DateTime(int.parse(s.substring(0, 4)), int.parse(s.substring(5, 7)), int.parse(s.substring(8, 10)));

/// Os quadrados de um mês, começando no domingo, com os dias vizinhos que completam as semanas.
List<DateTime> monthGrid(int year, int month) {
  final first = DateTime(year, month), lead = first.weekday % 7, days = DateTime(year, month + 1, 0).day, cells = ((lead + days) / 7).ceil() * 7;
  return [for (var i = 0; i < cells; i++) DateTime(year, month, 1 - lead + i)];
}

/// Vídeos que já deviam ter sido criados. De um tema que repete, só o dia mais recente: voltar de férias não cria dezenas de vídeos.
List<(Plan, DateTime)> due(List<Plan> plans, List<Run> runs, DateTime now) {
  final done = {for (final r in runs) '${r.planId} ${r.day}'}, out = <(Plan, DateTime)>[];
  // Dias que a pessoa mandou tentar de novo, ou que uma queda interrompeu: valem mesmo que não sejam os mais recentes.
  for (final r in runs.where((r) => r.status == 'retry')) {
    for (final p in plans.where((p) => p.id == r.planId)) {
      out.add((p, parseDay(r.day)));
    }
  }
  for (final p in plans) {
    for (var back = 0; back <= (p.repeat == Repeat.none ? 366 : 31); back++) {
      final d = DateTime(now.year, now.month, now.day - back);
      if (dayNumber(d) < dayNumber(p.day)) break;
      if (!p.on(d) || p.at(d).isAfter(now)) continue;
      // Ao marcar um horário que já passou hoje, vale; repetição antiga já resolvida encerra a busca.
      if (!done.contains('${p.id} ${dayKey(d)}')) out.add((p, d));
      break;
    }
  }
  return out..sort((a, b) => a.$1.at(a.$2).compareTo(b.$1.at(b.$2)));
}

/// O próximo horário marcado depois de [now].
DateTime? nextTime(List<Plan> plans, DateTime now) {
  DateTime? best;
  for (final p in plans) {
    final from = dayNumber(now) > dayNumber(p.day) ? DateTime(now.year, now.month, now.day) : p.day;
    for (var i = 0; i <= 62; i++) {
      final d = DateTime(from.year, from.month, from.day + i);
      if (!p.on(d) || !p.at(d).isAfter(now)) continue;
      if (best == null || p.at(d).isBefore(best)) best = p.at(d);
      break;
    }
  }
  return best;
}
