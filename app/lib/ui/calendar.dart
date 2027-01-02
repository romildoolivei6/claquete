import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../ai/models.dart';
import '../core/util.dart';
import '../data/agenda.dart';
import '../data/models.dart';
import '../data/state.dart';
import '../services/native.dart';
import 'cards.dart';
import 'player.dart';
import 'theme.dart';
import 'widgets.dart';

const months = ['Janeiro', 'Fevereiro', 'Março', 'Abril', 'Maio', 'Junho', 'Julho', 'Agosto', 'Setembro', 'Outubro', 'Novembro', 'Dezembro'];
const _week = ['domingo', 'segunda', 'terça', 'quarta', 'quinta', 'sexta', 'sábado'];
String dayName(DateTime d) => '${_week[d.weekday % 7]}, ${d.day} de ${months[d.month - 1].toLowerCase()}';

/// O mês inteiro, com os temas de cada dia. À direita, o dia escolhido.
class CalendarView extends ConsumerStatefulWidget {
  const CalendarView({super.key, this.now});

  /// Dia de hoje, para os testes.
  final DateTime? now;
  @override
  ConsumerState<CalendarView> createState() => _CalendarViewState();
}

class _CalendarViewState extends ConsumerState<CalendarView> {
  DateTime get _today {
    final n = widget.now ?? DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  late var _month = DateTime(_today.year, _today.month);
  late var _days = {_today};
  var _many = false, _writing = false;
  Plan? _editing;

  /// Em janela estreita: o dia escolhido está aberto por cima do calendário.
  var _open = false;

  /// Temas que a pessoa começou a escrever e ainda não agendou.
  final _drafts = <String, String>{};

  void _go(int year, int month) => setState(() => _month = DateTime(year, month));

  void _pick(DateTime d) => setState(() {
        _open = !_many;
        if (_many || HardwareKeyboard.instance.isControlPressed) {
          if (dayNumber(d) < dayNumber(_today)) return;
          _many = true;
          _days.contains(d) ? _days.remove(d) : _days.add(d);
          _open = false;
          if (_writing && _editing != null) _writing = false;
        } else {
          _days = {d};
          _writing = false;
        }
        _editing = null;
        if (d.month != _month.month) _month = DateTime(d.year, d.month);
      });

  void _close() => setState(() {
        _writing = false;
        _editing = null;
        if (_many) {
          _open = false;
          _many = false;
          _days = {_days.isEmpty ? _today : (_days.toList()..sort()).first};
        }
      });

  @override
  Widget build(BuildContext context) {
    final plans = ref.watch(plansProvider).value ?? const <Plan>[], runs = {for (final r in ref.watch(runsProvider).value ?? const <Run>[]) '${r.planId} ${r.day}': r}, cells = monthGrid(_month.year, _month.month), line = BorderSide(color: context.colors.outlineVariant);
    return LayoutBuilder(builder: (context, room) {
    // Em janela estreita, o dia abre por cima do calendário, para os quadrados não ficarem apertados.
    final narrow = room.maxWidth < 1120, panel = SizedBox(width: 372, child: Material(elevation: narrow ? 8 : 0, color: context.colors.surfaceContainerLow, shape: Border(left: line), child: _writing && _days.isNotEmpty
          ? PlanForm(key: ValueKey('${_editing?.id}'), days: _days.toList()..sort(), plan: _editing, drafts: _drafts, onDone: _close)
          : _many ? _many0(context) : _day(context, _days.first, plans, runs, narrow)));
    final month = Padding(padding: EdgeInsets.fromLTRB(narrow ? 18 : 28, 22, narrow ? 14 : 20, 20), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Wrap(spacing: 6, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton(key: const Key('mes_antes'), tooltip: 'Mês anterior', icon: const Icon(Icons.chevron_left), onPressed: () => _go(_month.year, _month.month - 1)),
            Flexible(child: Text('${months[_month.month - 1]} de ${_month.year}', key: const Key('mes'), maxLines: 1, overflow: TextOverflow.ellipsis, style: display(context, 26))),
            IconButton(key: const Key('mes_depois'), tooltip: 'Próximo mês', icon: const Icon(Icons.chevron_right), onPressed: () => _go(_month.year, _month.month + 1)),
          ]),
          const SizedBox(width: 8),
          Choice<int>(label: 'Mês', value: _month.month, options: {for (var i = 1; i <= 12; i++) i: months[i - 1]}, onChanged: (v) => _go(_month.year, v)),
          Choice<int>(label: 'Ano', value: _month.year, options: {for (var y = _today.year - 1; y <= _today.year + 5; y++) y: '$y', _month.year: '${_month.year}'}, onChanged: (v) => _go(v, _month.month)),
          TextButton(onPressed: () => setState(() {
            _month = DateTime(_today.year, _today.month);
            if (!_many) _days = {_today};
          }), child: const Text('Hoje')),
          FilterChip(key: const Key('varios'), avatar: const Icon(Icons.checklist, size: 18), label: const Text('Marcar vários dias'), selected: _many, onSelected: (v) => setState(() {
            _many = v;
            _writing = false;
            _editing = null;
            _open = false;
            _days = v ? {} : {_today};
          })),
        ]), const SizedBox(height: 14),
        Row(children: [for (final d in _week) Expanded(child: Center(child: Text(d[0].toUpperCase() + d.substring(1, 3), style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: context.colors.onSurfaceVariant))))]), const SizedBox(height: 6),
        Expanded(child: DecoratedBox(decoration: BoxDecoration(border: Border(top: line, left: line)), child: Column(children: [
          for (var r = 0; r < cells.length ~/ 7; r++) Expanded(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final d in cells.sublist(r * 7, r * 7 + 7)) Expanded(child: _Cell(d, key: Key('dia_${dayKey(d)}'), faded: d.month != _month.month, past: dayNumber(d) < dayNumber(_today), today: d == _today, selected: _days.contains(d), plans: [for (final p in plans) if (p.on(d)) p], runs: runs, onTap: () => _pick(d)))])),
        ]))),
      ]));
    if (!narrow) return Row(children: [Expanded(child: month), panel]);
    return Stack(children: [Positioned.fill(bottom: _many && !_writing ? 72 : 0, child: month), if (_many && !_writing) Positioned(left: 0, right: 0, bottom: 0, height: 72, child: Material(color: context.colors.surfaceContainerLow, shape: Border(top: line), child: Padding(padding: const EdgeInsets.symmetric(horizontal: 18), child: Row(children: [
      Expanded(child: Text(_days.isEmpty ? 'Toque nos dias que quiser' : plural(_days.length, 'dia marcado', 'dias marcados'), style: const TextStyle(fontWeight: FontWeight.w600))),
      TextButton(onPressed: _close, child: const Text('Cancelar')), const SizedBox(width: 8),
      FilledButton(key: const Key('dar_temas'), onPressed: _days.isEmpty ? null : () => setState(() => _writing = _open = true), child: const Text('Dar os temas')),
    ])))), if (_open) ...[
      Positioned.fill(child: GestureDetector(key: const Key('fechar_dia'), behavior: HitTestBehavior.opaque, onTap: () => setState(() => _open = false), child: const ColoredBox(color: Colors.black26))),
      Positioned(top: 0, bottom: 0, right: 0, child: panel),
    ]]);
    });
  }

  Widget _many0(BuildContext context) => Padding(padding: const EdgeInsets.all(22), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(_days.isEmpty ? 'Toque nos dias' : plural(_days.length, 'dia marcado', 'dias marcados'), style: display(context, 21)), const SizedBox(height: 8),
        Text(_days.isEmpty ? 'Marque quantos quiser, em qualquer mês. Depois você dá um tema para cada um.' : (_days.toList()..sort()).map((d) => '${d.day}/${d.month}').join(', '), style: TextStyle(color: context.colors.onSurfaceVariant, height: 1.5)), const SizedBox(height: 18),
        FilledButton.icon(key: const Key('dar_temas'), icon: const Icon(Icons.edit_calendar_outlined, size: 20), label: const Text('Dar os temas'), onPressed: _days.isEmpty ? null : () => setState(() => _writing = true)),
        TextButton(onPressed: _close, child: const Text('Cancelar')),
      ]));

  Widget _day(BuildContext context, DateTime d, List<Plan> plans, Map<String, Run> runs, bool narrow) {
    final list = [for (final p in plans) if (p.on(d)) p]..sort((a, b) => a.minute - b.minute), past = dayNumber(d) < dayNumber(_today), muted = TextStyle(color: context.colors.onSurfaceVariant, height: 1.45);
    return ListView(padding: const EdgeInsets.fromLTRB(20, 24, 20, 20), children: [
      Row(children: [Expanded(child: Text(dayName(d)[0].toUpperCase() + dayName(d).substring(1), style: display(context, 21))), if (narrow) IconButton(tooltip: 'Fechar', icon: const Icon(Icons.close, size: 20), onPressed: () => setState(() => _open = false))]), const SizedBox(height: 14),
      for (final p in list) Padding(padding: const EdgeInsets.only(bottom: 12), child: _PlanTile(p, d, runs['${p.id} ${dayKey(d)}'], past: past, onEdit: () => setState(() {
            _editing = p;
            _writing = true;
          }))),
      if (list.isEmpty) Padding(padding: const EdgeInsets.only(bottom: 14), child: Text(past ? 'Nada foi marcado neste dia.' : 'Escolha um tema e o Claquete cria o vídeo neste dia, na hora que você marcar.', style: muted)),
      if (!past) FilledButton.icon(key: const Key('agendar'), icon: const Icon(Icons.add, size: 20), label: Text(list.isEmpty ? 'Agendar um tema' : 'Mais um tema neste dia'), onPressed: () => setState(() => _writing = true)),
      const SizedBox(height: 22), const _Needs(),
    ]);
  }
}

(IconData, Color) _look(BuildContext c, Run? r, bool late) => switch (r?.status) {
      'completed' => (Icons.check_circle, c.colors.secondary), 'failed' => (Icons.error_outline, c.colors.error), 'running' => (Icons.movie_filter_outlined, c.colors.primary), 'retry' => (Icons.replay, c.colors.primary), _ => (Icons.schedule, late ? c.colors.onSurfaceVariant : c.colors.primary)
    };

class _Cell extends StatelessWidget {
  const _Cell(this.d, {super.key, required this.faded, required this.past, required this.today, required this.selected, required this.plans, required this.runs, required this.onTap});
  final DateTime d;
  final bool faded, past, today, selected;
  final List<Plan> plans;
  final Map<String, Run> runs;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final line = BorderSide(color: context.colors.outlineVariant);
    return Semantics(label: dayName(d), button: true, selected: selected, child: Material(color: selected ? context.colors.primaryContainer : Colors.transparent, child: InkWell(onTap: onTap, child: Container(
      decoration: BoxDecoration(border: selected ? Border.all(color: context.colors.primary, width: 2) : Border(right: line, bottom: line)), padding: EdgeInsets.fromLTRB(7, 5, 5, selected ? 2 : 4),
      child: LayoutBuilder(builder: (context, box) {
        final room = ((box.maxHeight - 26) / 20).floor().clamp(0, 6), list = [...plans]..sort((a, b) => a.minute - b.minute), show = list.length > room ? (room - 1).clamp(0, 6) : list.length, lines = show == 0 ? 1 : (room ~/ show).clamp(1, 3);
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(width: 24, height: 22, alignment: Alignment.center, decoration: today ? const BoxDecoration(color: amber, borderRadius: BorderRadius.all(Radius.circular(5))) : null, child: Text('${d.day}', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: today ? const Color(0xFF1D1503) : faded || past ? context.colors.onSurfaceVariant : null))),
          for (final p in list.take(show)) Builder(builder: (context) {
            final (icon, color) = _look(context, runs['${p.id} ${dayKey(d)}'], past);
            return SizedBox(height: 20.0 * lines, child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Padding(padding: const EdgeInsets.only(top: 3), child: Icon(icon, size: 13, color: color)), const SizedBox(width: 4), Expanded(child: Text(box.maxWidth > 118 ? '${p.time} ${p.theme}' : p.theme, maxLines: lines, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, height: 1.3)))]));
          }),
          if (list.length > show) SizedBox(height: 18, child: Text(show == 0 ? '${list.length}' : 'mais ${list.length - show}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: context.colors.onSurfaceVariant))),
        ]);
      }),
    ))));
  }
}

class _PlanTile extends ConsumerWidget {
  const _PlanTile(this.p, this.day, this.run, {required this.past, required this.onEdit});
  final Plan p;
  final DateTime day;
  final Run? run;
  final bool past;
  final VoidCallback onEdit;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final studio = ref.read(studioProvider.notifier), r = run, video = (ref.watch(videosProvider).value ?? const <Film>[]).where((v) => v.id == r?.videoId).firstOrNull, late = r == null && p.at(day).isBefore(DateTime.now()), muted = TextStyle(color: context.colors.onSurfaceVariant, fontSize: 13.5, height: 1.4);
    final (icon, color) = _look(context, r, past);
    final status = switch (r?.status) { 'completed' => video == null ? 'Criado, mas o vídeo foi apagado' : 'Pronto', 'failed' => r!.error, 'running' => 'Criando agora', 'retry' => studio.paused ? 'Espera o calendário sair da pausa' : 'Vai continuar quando o computador estiver livre', _ => late ? (past ? 'Não foi criado: o Claquete estava fechado ou em pausa' : studio.paused ? 'O calendário está em pausa' : 'Na fila: começa quando o computador estiver livre') : '${p.ready ? 'Prompt pronto' : plural(p.scenes, 'cena', 'cenas')}, ${p.options.shape.label.toLowerCase()}, ${p.options.style.toLowerCase()}' };
    void open() {
      ref.read(openProjectProvider.notifier).open(r!.projectId);
      ref.read(sectionProvider.notifier).open(Section.chat);
    }

    return Panel(key: Key('tema_${p.id}'), padding: const EdgeInsets.fromLTRB(14, 12, 8, 8), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [Icon(icon, size: 17, color: color), const SizedBox(width: 6), Text(p.time, style: const TextStyle(fontWeight: FontWeight.w600)), if (p.repeat != Repeat.none) Text('  ${p.repeat.label.toLowerCase()}', style: muted)]), const SizedBox(height: 6),
      Text(p.theme, maxLines: 5, overflow: TextOverflow.ellipsis, style: const TextStyle(height: 1.4, fontSize: 15)), const SizedBox(height: 4), Text(status, style: muted.copyWith(color: r?.status == 'failed' ? context.colors.error : null)),
      if (r?.status == 'completed' && r!.error.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(r.error, style: muted.copyWith(color: context.colors.error))),
      if (video != null) Padding(padding: const EdgeInsets.only(top: 10), child: InkWell(onTap: () => enlarge(context, video), child: Stack(alignment: Alignment.center, children: [Poster(video, width: 200), const Icon(Icons.play_circle_fill, size: 40, color: Colors.white)]))),
      Wrap(children: [
        if (r != null && r.status != 'running' && r.projectId.isNotEmpty) TextButton(onPressed: open, child: const Text('Abrir')),
        if (video != null) TextButton(onPressed: () => saveVideo(context, studio, video), child: const Text('Baixar')),
        if (r?.status == 'failed') TextButton(key: const Key('tentar'), onPressed: () => studio.rerun(p.id, r!.day), child: const Text('Tentar de novo')),
        if (r == null && late) TextButton(key: const Key('criar_agora'), onPressed: () => studio.rerun(p.id, dayKey(day)), child: const Text('Criar agora')),
        if (r == null && !past || p.repeat != Repeat.none) TextButton(key: const Key('mudar_tema'), onPressed: onEdit, child: const Text('Mudar')),
        TextButton(key: const Key('apagar_tema'), onPressed: r?.status == 'running' ? null : () async {
          if (await confirm(context, title: 'Tirar do calendário?', text: p.repeat == Repeat.none ? 'Os vídeos já criados continuam em Meus vídeos.' : 'Este tema se repete. Ele sai de todos os dias; os vídeos já criados continuam em Meus vídeos.', action: 'Tirar', danger: true)) await studio.deletePlan(p.id);
        }, child: const Text('Tirar')),
      ]),
    ]));
  }
}

/// O que precisa estar certo para o calendário trabalhar sozinho.
class _Needs extends ConsumerStatefulWidget {
  const _Needs();
  @override
  ConsumerState<_Needs> createState() => _NeedsState();
}

class _NeedsState extends ConsumerState<_Needs> {
  bool? _startup;
  @override
  void initState() {
    super.initState();
    Native.startup().then((v) => mounted ? setState(() => _startup = v) : null, onError: (_) {});
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(studioProvider);
    ref.watch(settingsProvider);
    final studio = ref.read(studioProvider.notifier), rest = studio.restUntil, missing = [if (studio.active(ModelKind.video) == null) 'o modelo de vídeo', if (studio.active(ModelKind.text) == null) 'o modelo que escreve o roteiro'], muted = TextStyle(color: context.colors.onSurfaceVariant, height: 1.45, fontSize: 13.5);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (missing.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 14), child: Panel(onTap: () => ref.read(sectionProvider.notifier).open(Section.models), child: Row(children: [Icon(Icons.warning_amber_rounded, color: context.colors.error), const SizedBox(width: 10), Expanded(child: Text('Falta baixar ${missing.join(' e ')} para o calendário funcionar.', style: const TextStyle(height: 1.4)))]))),
      if (rest != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text('Você cancelou um vídeo. O calendário volta às ${'${rest.hour}'.padLeft(2, '0')}:${'${rest.minute}'.padLeft(2, '0')}.', style: muted)),
      SwitchListTile(key: const Key('pausar_calendario'), contentPadding: EdgeInsets.zero, title: const Text('Calendário em pausa'), subtitle: const Text('Nada é criado sozinho até você desligar isto'), value: studio.paused, onChanged: studio.pauseCalendar),
      SwitchListTile(key: const Key('abrir_com_windows'), contentPadding: EdgeInsets.zero, title: const Text('Abrir junto com o Windows'), subtitle: const Text('Fica ao lado do relógio, pronto para criar'), value: _startup ?? false, onChanged: _startup == null ? null : (v) async {
        final now = await Native.startup(v);
        if (mounted) setState(() => _startup = now);
      }), const SizedBox(height: 6),
      Text('O computador precisa estar ligado na hora marcada. Se não estiver, o vídeo é criado quando o Claquete abrir.', style: muted),
    ]);
  }
}

/// Formulário de um ou vários dias: um tema para cada, e os mesmos ajustes para todos.
class PlanForm extends ConsumerStatefulWidget {
  const PlanForm({super.key, required this.days, this.plan, required this.onDone, required this.drafts});

  /// Temas em rascunho, por dia. Sobrevivem a fechar o formulário.
  final Map<String, String> drafts;
  final List<DateTime> days;
  final Plan? plan;
  final VoidCallback onDone;
  @override
  ConsumerState<PlanForm> createState() => _PlanFormState();
}

class _PlanFormState extends ConsumerState<PlanForm> {
  final _themes = <String, TextEditingController>{};
  late var _same = false, _ready = widget.plan?.ready ?? false, _scenes = widget.plan?.scenes ?? 3, _minute = widget.plan?.minute ?? _firstTime(), _repeat = widget.plan?.repeat ?? Repeat.none;
  late var _options = widget.plan?.options ?? Draft.fromJson({'shape': ref.read(settingsProvider)['last_shape'], 'style': ref.read(settingsProvider)['last_style'], 'music': ref.read(settingsProvider)['plan_music']});

  /// Hoje, a próxima hora cheia; em outro dia, 9 da manhã.
  int _firstTime() {
    final saved = int.tryParse(ref.read(settingsProvider)['plan_minute'] ?? ''), now = DateTime.now(), today = widget.days.any((d) => dayNumber(d) == dayNumber(now));
    final base = saved ?? 540;
    return today && base <= now.hour * 60 + now.minute ? (now.hour == 23 ? 1435 : (now.hour + 1) * 60) : base;
  }

  TextEditingController _of(DateTime d) => _themes.putIfAbsent(dayKey(d), () => TextEditingController(text: widget.plan?.theme ?? widget.drafts[dayKey(d)] ?? ''));
  void _typed(DateTime d) => setState(() {
        if (widget.plan == null) widget.drafts[dayKey(d)] = _of(d).text;
      });

  @override
  void dispose() {
    for (final c in _themes.values) {
      c.dispose();
    }
    super.dispose();
  }

  List<DateTime> get _fields => _same || widget.plan != null ? [widget.days.first] : widget.days;
  bool get _complete => _fields.every((d) => _of(d).text.trim().isNotEmpty);

  Future<void> _suggest() async {
    final save = ref.read(settingsProvider.notifier), subject = await askText(context, title: 'Sugerir temas', initial: ref.read(settingsProvider)['channel'] ?? '', hint: 'Assunto do canal, como curiosidades do mar', action: 'Sugerir');
    if (subject == null || !mounted) return;
    await save.set('channel', subject);
    final list = mounted ? await guard(context, () => ref.read(studioProvider.notifier).suggestThemes(subject, _fields.length + 2)) : null;
    if (list == null || !mounted) return;
    setState(() {
      for (final (i, d) in _fields.indexed) {
        if (i < list.length) widget.drafts[dayKey(d)] = _of(d).text = list[i];
      }
    });
  }

  Future<void> _save() async {
    final studio = ref.read(studioProvider.notifier), save = ref.read(settingsProvider.notifier), old = widget.plan;
    final list = [for (final d in old != null ? [old.day] : widget.days) Plan(id: old?.id ?? newId(), theme: _of(_same || old != null ? widget.days.first : d).text.trim(), day: d, minute: _minute, repeat: _repeat, ready: _ready, scenes: _scenes, options: _options, createdAt: old?.createdAt ?? nowMs())];
    await save.set('plan_minute', '$_minute');
    await save.set('plan_music', _options.music);
    await studio.savePlans(list);
    for (final d in widget.days) {
      widget.drafts.remove(dayKey(d));
    }
    if (!mounted) return;
    context.toast(old != null ? 'Tema alterado.' : list.length == 1 ? 'Marcado para ${list.first.day.day}/${list.first.day.month} às ${list.first.time}.' : '${list.length} vídeos marcados no calendário.');
    widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    final w = ref.watch(studioProvider), many = widget.days.length > 1 && widget.plan == null, muted = TextStyle(color: context.colors.onSurfaceVariant, height: 1.45, fontSize: 13.5), estimate = ref.read(studioProvider.notifier).estimateSeconds(_options.withScenes([for (var i = 0; i < (_ready ? 1 : _scenes); i++) const Scene('x')]));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Expanded(child: ListView(padding: const EdgeInsets.fromLTRB(20, 22, 20, 12), children: [
        Row(children: [Expanded(child: Text(widget.plan != null ? 'Mudar o tema' : many ? '${widget.days.length} dias' : dayName(widget.days.first)[0].toUpperCase() + dayName(widget.days.first).substring(1), style: display(context, 21))), IconButton(tooltip: 'Fechar', icon: const Icon(Icons.close, size: 20), onPressed: widget.onDone)]), const SizedBox(height: 10),
        SegmentedButton<bool>(showSelectedIcon: false, segments: const [ButtonSegment(value: false, label: Text('Só o tema')), ButtonSegment(value: true, label: Text('Prompt pronto'))], selected: {_ready}, onSelectionChanged: (v) => setState(() => _ready = v.first)), const SizedBox(height: 6),
        Text(_ready ? 'O texto vai direto para o vídeo.' : 'No dia, a IA escreve o roteiro a partir do tema e cria o vídeo.', style: muted), const SizedBox(height: 12),
        if (many) CheckboxListTile(key: const Key('mesmo_tema'), contentPadding: EdgeInsets.zero, dense: true, controlAffinity: ListTileControlAffinity.leading, title: const Text('O mesmo tema em todos os dias'), value: _same, onChanged: (v) => setState(() => _same = v!)),
        for (final d in _fields) Padding(padding: const EdgeInsets.only(bottom: 10), child: TextField(key: Key('tema_dia_${dayKey(d)}'), controller: _of(d), minLines: many && !_same ? 1 : 3, maxLines: 6, inputFormatters: [LengthLimitingTextInputFormatter(3000)], onChanged: (_) => _typed(d), decoration: InputDecoration(labelText: many && !_same ? '${_week[d.weekday % 7].substring(0, 3)}, ${d.day}/${d.month}' : null, hintText: many && !_same ? 'Tema' : 'Tema do vídeo, como: a vida das abelhas'))),
        if (!_ready && widget.plan == null) Align(alignment: Alignment.centerLeft, child: TextButton.icon(key: const Key('sugerir'), icon: w.composing == 'temas' ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.auto_awesome_outlined, size: 18), label: Text(w.composing == 'temas' ? 'Pensando em temas...' : 'Sugerir temas'), onPressed: w.locked ? null : _suggest)),
        const SizedBox(height: 10), const Text('Quando', style: TextStyle(fontWeight: FontWeight.w600)), const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          Choice<int>(key: const Key('hora'), label: 'Hora', value: _minute ~/ 60, options: {for (var h = 0; h < 24; h++) h: '${'$h'.padLeft(2, '0')} h'}, onChanged: (v) => setState(() => _minute = v * 60 + _minute % 60)),
          Choice<int>(label: 'Minuto', value: _minute % 60, options: {for (var m = 0; m < 60; m += 5) m: '$m'.padLeft(2, '0'), _minute % 60: '${_minute % 60}'.padLeft(2, '0')}, onChanged: (v) => setState(() => _minute = _minute ~/ 60 * 60 + v)),
          Choice<Repeat>(key: const Key('repetir'), label: 'Repetir', value: _repeat, options: {for (final r in Repeat.values) r: r.label}, onChanged: (v) => setState(() => _repeat = v)),
        ]),
        const SizedBox(height: 18), const Text('O vídeo', style: TextStyle(fontWeight: FontWeight.w600)), const SizedBox(height: 8),
        if (!_ready) Padding(padding: const EdgeInsets.only(bottom: 8), child: Align(alignment: Alignment.centerLeft, child: Choice<int>(key: const Key('cenas'), label: 'Cenas', value: _scenes, options: {for (final i in {for (var k = 1; k <= 12; k++) k, 15, 20, 25, 30, 40, 50, 60, 90, 120, _scenes}.toList()..sort()) i: '$i'}, onChanged: (v) => setState(() => _scenes = v)))),
        Options(_options, photo: false, onChanged: (v) => setState(() => _options = _options.withFields(v))), const SizedBox(height: 14),
        Text('${_ready ? 'Cada cena tem' : 'O vídeo terá'} ${formatDuration((_ready ? 1 : _scenes) * _options.seconds * 1000)} e deve levar cerca de ${longTime(estimate)} para ficar pronto. Com falas, cada cena dura o tempo da conversa.', style: muted),
      ])),
      Padding(padding: const EdgeInsets.fromLTRB(20, 8, 20, 18), child: FilledButton(key: const Key('salvar_tema'), onPressed: _complete ? _save : null, child: Text(widget.plan != null ? 'Salvar' : many ? 'Agendar ${widget.days.length} vídeos' : 'Agendar'))),
    ]);
  }
}
