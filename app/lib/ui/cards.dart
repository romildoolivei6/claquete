import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../ai/models.dart';
import '../ai/writer.dart';
import '../core/catalog.dart';
import '../core/util.dart';
import '../data/models.dart';
import '../data/state.dart';
import '../services/native.dart';
import 'cast.dart';
import 'player.dart';
import 'theme.dart';
import 'widgets.dart';

/// Os ajustes de imagem, iguais na conversa e no calendário.
class Options extends ConsumerWidget {
  const Options(this.d, {super.key, required this.onChanged, this.photo = true});
  final Draft d;
  final ValueChanged<Map<String, dynamic>> onChanged;
  final bool photo;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(settingsProvider);
    final studio = ref.read(studioProvider.notifier), film = studio.filmModel(d);
    String size(Grade g) => '${g.output(d.shape).$1} × ${g.output(d.shape).$2}';
    final grade = studio.gradeOf(d);
    return Wrap(spacing: 8, runSpacing: 8, children: [
      Choice<Shape>(key: const Key('formato'), label: 'Formato', value: d.shape, options: {for (final s in Shape.values) s: s.label}, details: {for (final s in Shape.values) s: s.use}, onChanged: (v) => onChanged({'shape': v.name})),
      Choice<String>(key: const Key('estilo'), label: 'Estilo', value: d.style, options: {for (final s in styles) s.name: s.name}, onChanged: (v) => onChanged({'style': v})),
      Choice<Motion>(key: const Key('movimento'), label: 'Imagem', value: d.motion, options: {for (final m in Motion.values) m: m.label}, details: {for (final m in Motion.values) m: m.about}, onChanged: (v) => onChanged({'motion': v.name})),
      if (d.motion == Motion.film) Choice<Grade>(key: const Key('qualidade'), label: 'Qualidade', value: grade, options: {for (final g in Grade.values.reversed) g: g.label}, details: {for (final g in Grade.values) g: '${size(g)}${g == Grade.draft ? ', só para testar a ideia' : g == Grade.high ? ', a melhor' : ''}'}, onChanged: (v) => onChanged({'grade': v.name})),
      Choice<int>(key: const Key('segundos'), label: 'Cena sem fala', value: d.seconds, options: {for (final n in {...const [3, 5, 8, 10, 15], d.seconds}.toList()..sort()) n: '$n segundos'}, details: const {5: 'Cena com fala dura o tempo da conversa'}, onChanged: (v) => onChanged({'seconds': v})),
      if (d.scenes.isEmpty || d.scenes.any((s) => s.lines.isNotEmpty)) Choice<bool>(key: const Key('falas'), label: 'Falas', value: d.speech, options: const {true: 'Com voz', false: 'Sem voz'}, onChanged: (v) => onChanged({'speech': v})),
      if (d.speech && (d.scenes.isEmpty || d.speaks)) Choice<Subtitles>(key: const Key('legenda'), label: 'Legenda', value: d.subtitles, options: {for (final s in Subtitles.values) s: s.label}, details: {for (final s in Subtitles.values) if (s.about.isNotEmpty) s: s.about}, onChanged: (v) => onChanged({'subtitles': v.name})),
      if (photo) FileChoice(key: const Key('foto'), icon: Icons.image_outlined, empty: 'Começar de uma foto', path: d.image, onClear: () => onChanged({'image': ''}), onPick: () async {
        final f = await Native.pickImage();
        if (f != null) onChanged({'image': f});
      }),
      FileChoice(key: const Key('trilha'), icon: Icons.music_note_outlined, empty: 'Pôr uma trilha', path: d.music, onClear: () => onChanged({'music': ''}), onPick: () async {
        final f = await Native.pickMusic();
        if (f != null) onChanged({'music': f});
      }),
      if (film?.joint == true && d.motion == Motion.film) Text('Feito com MiniMax H3', style: TextStyle(fontSize: 13, height: 2.6, color: context.colors.onSurfaceVariant)),
    ]);
  }
}

final _small = IconButton.styleFrom(tapTargetSize: MaterialTapTargetSize.shrinkWrap);

/// O roteiro antes de gerar: elenco, cenas e falas que dá para mudar, e os ajustes.
class PlanCard extends ConsumerStatefulWidget {
  const PlanCard(this.d, {super.key, required this.projectId, required this.editable});
  final Draft d;
  final String projectId;
  final bool editable;
  @override
  ConsumerState<PlanCard> createState() => _PlanCardState();
}

class _PlanCardState extends ConsumerState<PlanCard> {
  /// Um episódio inteiro na conversa ficaria enorme: mostra o começo e abre o resto quando a pessoa pede.
  static const _few = 8;
  var _all = false;

  Draft get d => widget.d;
  Future<void> _edit(Studio studio, int i) async {
    final isNew = i == d.scenes.length, old = isNew ? const Scene('') : d.scenes[i], s = await showDialog<Scene>(context: context, builder: (_) => SceneDialog(old, title: isNew ? 'Nova cena' : 'Cena ${i + 1}', names: [for (final c in d.cast) c.name]));
    if (s == null) return;
    await studio.editScenes(widget.projectId, [for (final (k, x) in d.scenes.indexed) k == i ? s : x, if (isNew) s]);
  }

  @override
  Widget build(BuildContext context) {
    final editable = widget.editable, w = ref.watch(studioProvider), studio = ref.read(studioProvider.notifier), muted = TextStyle(color: context.colors.onSurfaceVariant, height: 1.4), projectId = widget.projectId;
    ref.watch(settingsProvider);
    ref.watch(revisionProvider);
    final known = {for (final c in ref.watch(castProvider).value ?? const <Character>[]) c.id: c}, cast = [for (final c in d.cast) known[c.id] ?? c], rehearsing = w.rehearsing == projectId;
    final shown = _all || d.scenes.length <= _few + 2 ? d.scenes.length : _few, image = studio.active(ModelKind.image) != null, voice = studio.active(ModelKind.voice) != null;
    return Panel(padding: EdgeInsets.zero, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Stripes(),
      Padding(padding: const EdgeInsets.fromLTRB(18, 14, 12, 0), child: Row(children: [
        Expanded(child: Text(d.title.isEmpty ? 'Sem título' : d.title, style: display(context, 20))),
        if (editable) IconButton(tooltip: 'Mudar o título', iconSize: 19, icon: const Icon(Icons.edit_outlined), onPressed: () async {
          final t = await askText(context, title: 'Título', initial: d.title, maxLength: 70);
          if (t != null) await studio.editDraft(projectId, {'title': t});
        }),
      ])),
      if (cast.isNotEmpty) Padding(padding: const EdgeInsets.fromLTRB(18, 8, 18, 4), child: Wrap(key: const Key('elenco'), spacing: 10, runSpacing: 10, children: [
        for (final c in cast) Tooltip(message: [if (!c.narrator && c.look.isNotEmpty) c.look, if (c.voice.isNotEmpty) 'Voz: ${c.voice}'].join('\n'), child: InkWell(key: Key('ver_${c.key}'), borderRadius: BorderRadius.circular(10), onTap: !editable ? null : () => showDialog<void>(context: context, builder: (_) => Dialog(child: SizedBox(width: 620, child: Padding(padding: const EdgeInsets.all(12), child: Consumer(builder: (context, ref, _) {
          final now = (ref.watch(castProvider).value ?? const <Character>[]).where((x) => x.id == c.id).firstOrNull ?? c;
          return SingleChildScrollView(child: CharacterCard(now, style: d.style));
        }))))), child: Container(padding: const EdgeInsets.fromLTRB(5, 5, 12, 5), decoration: BoxDecoration(borderRadius: BorderRadius.circular(10), border: Border.all(color: context.colors.outlineVariant)), child: Row(mainAxisSize: MainAxisSize.min, children: [Face(c, size: 34), const SizedBox(width: 10), Text(c.name, style: const TextStyle(fontWeight: FontWeight.w600))])))),
      ])),
      for (final (i, s) in d.scenes.take(shown).indexed) Padding(padding: const EdgeInsets.fromLTRB(18, 12, 12, 0), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: 66, child: Padding(padding: const EdgeInsets.only(top: 1), child: Text('CENA ${i + 1}', style: display(context, 14, color: context.colors.primary)))),
        if (studio.rehearsed(d, i) case final f?) Padding(padding: const EdgeInsets.only(right: 12, top: 2), child: Tooltip(message: 'Ver maior', child: InkWell(key: Key('quadro_$i'), onTap: () => showDialog<void>(context: context, builder: (_) => Dialog(clipBehavior: Clip.antiAlias, child: Image.file(f, fit: BoxFit.contain, semanticLabel: 'Imagem da cena ${i + 1}'))), child: ClipRRect(borderRadius: BorderRadius.circular(6), child: Image.file(f, width: d.shape == Shape.tall ? 60 : 124, fit: BoxFit.cover, cacheWidth: 300, semanticLabel: 'Imagem da cena ${i + 1}'))))),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SelectableText(s.text, style: const TextStyle(height: 1.45, fontSize: 15.5)),
          for (final l in s.lines) Padding(padding: const EdgeInsets.only(top: 5), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: Text.rich(TextSpan(children: [TextSpan(text: '${l.who}${l.tone.isEmpty ? '' : ' (${l.tone})'}: ', style: TextStyle(fontWeight: FontWeight.w600, color: d.speech ? context.colors.secondary : context.colors.onSurfaceVariant)), TextSpan(text: l.text, style: d.speech ? null : TextStyle(color: context.colors.onSurfaceVariant, decoration: TextDecoration.lineThrough))]), style: const TextStyle(height: 1.45, fontSize: 15))),
            if (d.speech) if (studio.recorded(d, l) case final f?) PlaySound(f, tip: 'Ouvir a fala'),
          ])),
        ])),
        if (editable) ...[
          IconButton(key: Key('cena_$i'), tooltip: 'Mudar a cena ${i + 1}', iconSize: 18, style: _small, constraints: const BoxConstraints.tightFor(width: 34, height: 28), padding: EdgeInsets.zero, icon: const Icon(Icons.edit_outlined), onPressed: () => _edit(studio, i)),
          if (studio.rehearsed(d, i) != null) IconButton(key: Key('outra_imagem_$i'), tooltip: 'Outra imagem para a cena ${i + 1}', iconSize: 18, style: _small, constraints: const BoxConstraints.tightFor(width: 34, height: 28), padding: EdgeInsets.zero, icon: const Icon(Icons.refresh), onPressed: w.locked ? null : () async {
            await studio.editScenes(projectId, [for (final (k, x) in d.scenes.indexed) k == i ? x.again() : x]);
            final p = await studio.db.project(projectId);
            if (p != null) await studio.rehearse(projectId, p.draft);
          }),
          if (d.scenes.length > 1) IconButton(tooltip: 'Tirar a cena ${i + 1}', iconSize: 18, style: _small, constraints: const BoxConstraints.tightFor(width: 34, height: 28), padding: EdgeInsets.zero, icon: const Icon(Icons.delete_outline), onPressed: () {
            studio.editScenes(projectId, [for (final (k, x) in d.scenes.indexed) if (k != i) x]);
            context.toast('Cena ${i + 1} retirada.', action: SnackBarAction(label: 'Desfazer', onPressed: () => studio.editScenes(projectId, d.scenes)));
          }),
        ] else const SizedBox(width: 6),
      ])),
      if (shown < d.scenes.length) Padding(padding: const EdgeInsets.fromLTRB(10, 8, 12, 0), child: TextButton(key: const Key('ver_cenas'), onPressed: () => setState(() => _all = true), child: Text('Ver as outras ${d.scenes.length - shown} cenas'))),
      if (!editable) const SizedBox(height: 16) else ...[
        Padding(padding: const EdgeInsets.fromLTRB(10, 4, 12, 0), child: TextButton.icon(key: const Key('nova_cena'), icon: const Icon(Icons.add, size: 18), label: const Text('Mais uma cena'), onPressed: d.scenes.length >= maxScenes ? null : () => _edit(studio, d.scenes.length))),
        Padding(padding: const EdgeInsets.fromLTRB(18, 10, 18, 0), child: Options(d, onChanged: (v) => studio.editDraft(projectId, v))),
        if (d.scenes.length > 1 && !image) Padding(padding: const EdgeInsets.fromLTRB(6, 6, 18, 0), child: CheckboxListTile(key: const Key('ligadas'), dense: true, controlAffinity: ListTileControlAffinity.leading, title: const Text('Continuar cada cena de onde a anterior parou'), subtitle: const Text('Bom para uma ação seguida, no mesmo lugar'), value: d.linked, onChanged: (v) => studio.editDraft(projectId, {'linked': v}))),
        if (!image && cast.any((c) => !c.narrator)) Padding(padding: const EdgeInsets.fromLTRB(18, 12, 18, 0), child: InkWell(onTap: () => ref.read(sectionProvider.notifier).open(Section.models), child: Row(children: [Icon(Icons.info_outline, size: 20, color: context.colors.primary), const SizedBox(width: 10), Expanded(child: Text('Sem o modelo de imagem, o rosto dos personagens muda de uma cena para outra. Baixe em Modelos de IA.', style: muted))]))),
        Padding(padding: const EdgeInsets.fromLTRB(18, 14, 18, 0), child: Text(w.busy && !rehearsing ? 'Espere a criação atual terminar.' : '${formatDuration(d.totalSeconds * 1000)} de vídeo, em ${plural(d.scenes.length, 'cena', 'cenas')}. Leva cerca de ${longTime(studio.estimateSeconds(d))} neste computador${studio.calibrated(d) ? '' : ', pela minha estimativa'}.', key: const Key('tempo'), style: muted)),
        if (rehearsing) Padding(padding: const EdgeInsets.fromLTRB(18, 12, 18, 18), child: Column(key: const Key('ensaiando'), crossAxisAlignment: CrossAxisAlignment.start, children: [
          LinearProgressIndicator(value: w.progress.fraction == 0 ? null : w.progress.fraction, minHeight: 6, borderRadius: BorderRadius.circular(4)), const SizedBox(height: 6),
          Row(children: [Expanded(child: Text('${w.scene > 0 ? 'Cena ${w.scene} de ${w.scenes}: ${w.progress.label.toLowerCase()}' : w.progress.label}.', style: muted)), TextButton(key: const Key('parar_ensaio'), onPressed: studio.cancelGeneration, child: const Text('Parar'))]),
        ])) else Padding(padding: const EdgeInsets.fromLTRB(18, 12, 18, 18), child: Wrap(spacing: 12, runSpacing: 8, children: [
          FilledButton.icon(key: const Key('gerar'), icon: const Icon(Icons.movie_creation_outlined, size: 20), label: const Text('Gerar vídeo'), onPressed: w.locked ? null : () => studio.generate(projectId, d)),
          if (image || voice && d.speaks) Tooltip(message: 'Cria o primeiro quadro de cada cena e as falas. A filmagem aproveita tudo.', child: OutlinedButton.icon(key: const Key('ensaiar'), icon: const Icon(Icons.theaters_outlined, size: 20), label: Text(image && voice && d.speaks ? 'Ver as imagens e ouvir as vozes antes' : image ? 'Ver as imagens antes' : 'Ouvir as vozes antes'), onPressed: w.locked ? null : () => studio.rehearse(projectId, d))),
        ])),
      ],
    ]));
  }
}

/// Mudar uma cena: o que aparece e quem fala.
class SceneDialog extends StatefulWidget {
  const SceneDialog(this.s, {super.key, required this.title, required this.names});
  final Scene s;
  final String title;
  final List<String> names;
  @override
  State<SceneDialog> createState() => _SceneDialogState();
}

class _SceneDialogState extends State<SceneDialog> {
  late final _text = TextEditingController(text: widget.s.text);
  late final _lines = [for (final l in widget.s.lines) _LineFields(l)];
  @override
  void dispose() {
    _text.dispose();
    for (final l in _lines) {
      l.dispose();
    }
    super.dispose();
  }

  void _save() {
    final text = _text.text.trim(), lines = [for (final l in _lines) if (l.who.text.trim().isNotEmpty && speakable(l.words.text).isNotEmpty) Line(l.who.text.trim(), speakable(l.words.text), l.tone.text.trim())];
    Navigator.pop(context, Scene(text.isEmpty ? 'Os personagens conversam' : text, text == widget.s.text ? widget.s.prompt : looksEnglish(text) ? text : '', lines, widget.s.take));
  }

  @override
  Widget build(BuildContext context) {
    final names = {...widget.names, 'Narrador'}.toList();
    return AlertDialog(title: Text(widget.title), content: SizedBox(width: 620, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      TextField(key: const Key('texto_cena'), controller: _text, autofocus: true, minLines: 2, maxLines: 6, maxLength: 800, decoration: const InputDecoration(labelText: 'O que aparece e o que acontece', counterText: ''), onChanged: (_) => setState(() {})),
      for (final (i, l) in _lines.indexed) Padding(key: ObjectKey(l), padding: const EdgeInsets.only(top: 14), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: 150, child: Column(children: [
          TextField(key: Key('quem_$i'), controller: l.who, maxLength: 40, decoration: InputDecoration(labelText: 'Quem fala', counterText: '', suffixIcon: PopupMenuButton<String>(tooltip: 'Escolher do elenco', icon: const Icon(Icons.arrow_drop_down), onSelected: (v) => setState(() => l.who.text = v), itemBuilder: (_) => [for (final n in names) PopupMenuItem(value: n, child: Text(n))]))), const SizedBox(height: 8),
          TextField(key: Key('jeito_$i'), controller: l.tone, maxLength: 60, decoration: const InputDecoration(labelText: 'Jeito', hintText: 'com raiva', counterText: '')),
        ])), const SizedBox(width: 10),
        Expanded(child: TextField(key: Key('fala_$i'), controller: l.words, minLines: 3, maxLines: 5, maxLength: 400, decoration: const InputDecoration(labelText: 'Fala', counterText: ''), onChanged: (_) => setState(() {}))),
        IconButton(tooltip: 'Tirar a fala', iconSize: 20, icon: const Icon(Icons.close), onPressed: () => setState(() => _lines.removeAt(i).dispose())),
      ])),
      const SizedBox(height: 8),
      TextButton.icon(key: const Key('nova_fala'), icon: const Icon(Icons.add, size: 18), label: const Text('Mais uma fala'), onPressed: () => setState(() => _lines.add(_LineFields(Line(_lines.length > 1 ? _lines[_lines.length - 2].who.text : widget.names.firstOrNull ?? 'Narrador', ''))))),
    ]))), actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Voltar')),
      FilledButton(key: const Key('salvar_cena'), onPressed: _text.text.trim().isEmpty && _lines.every((l) => l.words.text.trim().isEmpty) ? null : _save, child: const Text('Salvar')),
    ]);
  }
}

class _LineFields {
  _LineFields(Line l) : who = TextEditingController(text: l.who), tone = TextEditingController(text: l.tone), words = TextEditingController(text: l.text);
  final TextEditingController who, tone, words;
  void dispose() {
    who.dispose();
    tone.dispose();
    words.dispose();
  }
}

/// Criação em andamento, com a prévia e o progresso que o motor informa.
class TaskCard extends ConsumerWidget {
  const TaskCard(this.t, {super.key});
  final GenTask t;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final w = ref.watch(studioProvider), studio = ref.read(studioProvider.notifier), muted = TextStyle(color: context.colors.onSurfaceVariant, height: 1.4), title = t.request.title.isEmpty ? 'Seu vídeo' : t.request.title;
    if (w.generating == t.id) {
      final f = w.progress.fraction, spent = (nowMs() - w.startedAt) / 1000, left = f > 0.3 ? spent / f * (1 - f) : studio.estimateSeconds(t.request) - spent, shape = (t.request.grade ?? Grade.draft).output(t.request.shape);
      return Panel(key: const Key('gerando'), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ClipRRect(borderRadius: BorderRadius.circular(8), child: SizedBox(width: 176, height: 176 * (shape.$2 / shape.$1).clamp(0.5, 1.25), child: w.preview == 0 ? ColoredBox(color: context.colors.surfaceContainerHigh, child: Icon(Icons.movie_filter_outlined, size: 32, color: context.colors.onSurfaceVariant)) : _Preview(w.preview))), const SizedBox(width: 18),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [Expanded(child: Text('Criando "$title"', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16))), TextButton(key: const Key('cancelar'), onPressed: studio.cancelGeneration, child: const Text('Cancelar'))]), const SizedBox(height: 4),
          LinearProgressIndicator(value: f == 0 ? null : f, minHeight: 7, borderRadius: BorderRadius.circular(4)), const SizedBox(height: 10),
          Text('${w.scenes > 1 && w.scene > 0 ? 'Cena ${w.scene} de ${w.scenes}: ${w.progress.label.toLowerCase()}' : w.progress.label}. ${left < 60 ? 'Falta menos de 1 min' : 'Faltam cerca de ${longTime(left.round())}'}.', style: muted), const SizedBox(height: 4),
          Text('Pode minimizar: eu aviso quando terminar.', style: muted),
        ])),
      ]));
    }
    final done = t.status == 'completed' ? const <int>[] : studio.finishedScenes(t), total = t.request.scenes.length;
    return Panel(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [Icon(t.status == 'failed' ? Icons.error_outline : Icons.block, color: t.status == 'failed' ? context.colors.error : context.colors.onSurfaceVariant), const SizedBox(width: 10), Expanded(child: Text(t.status == 'cancelled' ? 'Criação cancelada' : t.status == 'completed' ? '"$title" foi apagado' : '"$title" não ficou pronto', style: const TextStyle(fontWeight: FontWeight.w600)))]),
      if (t.error.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(t.error, style: const TextStyle(height: 1.4))),
      if (done.isNotEmpty) ...[
        const SizedBox(height: 12), SceneStrip(t.id, done), const SizedBox(height: 8),
        Text('${plural(done.length, 'cena ficou pronta', 'cenas ficaram prontas')}, de $total. Elas ficam guardadas por 30 dias.', style: muted),
      ],
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 4, children: [
        if (done.isNotEmpty) FilledButton(key: const Key('continuar_criacao'), onPressed: w.locked ? null : () => studio.resume(t), child: Text(done.length == total ? 'Montar o vídeo' : 'Criar ${total - done.length == 1 ? 'a que falta' : 'as ${total - done.length} que faltam'}')),
        if (done.isNotEmpty && done.length < total) OutlinedButton(key: const Key('montar_prontas'), onPressed: w.locked ? null : () => studio.joinFinished(t), child: const Text('Montar só com as prontas')),
        TextButton(onPressed: w.locked ? null : () => studio.generate(t.projectId, t.request), child: Text(done.isEmpty ? 'Gerar de novo' : 'Começar do zero')),
      ]),
    ]));
  }
}

/// Uma tira com uma imagem de cada cena.
class SceneStrip extends ConsumerWidget {
  const SceneStrip(this.id, this.scenes, {super.key, this.height = 54, this.selected, this.onTap});
  final String id;
  final List<int> scenes;
  final double height;
  final int? selected;
  final ValueChanged<int>? onTap;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final paths = ref.watch(bootProvider).paths;
    return Wrap(spacing: 6, runSpacing: 6, children: [
      for (final i in scenes) Semantics(button: onTap != null, selected: selected == i, label: 'Cena ${i + 1}', child: Material(color: Colors.transparent, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6), side: BorderSide(color: selected == i ? context.colors.primary : context.colors.outlineVariant, width: selected == i ? 2.5 : 1)), clipBehavior: Clip.antiAlias, child: InkWell(key: Key('tira_$i'), onTap: onTap == null ? null : () => onTap!(i), child: Stack(children: [
            Padding(padding: const EdgeInsets.all(2), child: Image.file(File(paths.still(id, i)), height: height, fit: BoxFit.contain, cacheHeight: (height * MediaQuery.devicePixelRatioOf(context)).round(), excludeFromSemantics: true, errorBuilder: (_, _, _) => SizedBox(width: height * 1.6, height: height, child: const Icon(Icons.movie_outlined, size: 20)))),
            Positioned(left: 5, top: 5, child: Container(padding: const EdgeInsets.symmetric(horizontal: 5), decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(3)), child: Text('${i + 1}', style: const TextStyle(color: Colors.white, fontSize: 12)))),
          ])))),
    ]);
  }
}

class _Preview extends ConsumerWidget {
  const _Preview(this.version);
  final int version;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final file = ref.read(studioProvider.notifier).previewFile;
    // Cada etapa reescreve o arquivo: lê os bytes de novo quando o número muda.
    return FutureBuilder<Uint8List?>(key: ValueKey(version), future: file.readAsBytes().then<Uint8List?>((b) => b, onError: (_) => null), builder: (_, s) => s.data == null || s.data!.isEmpty ? ColoredBox(color: context.colors.surfaceContainerHigh) : Image.memory(s.data!, fit: BoxFit.cover, gaplessPlayback: true, excludeFromSemantics: true, errorBuilder: (_, _, _) => ColoredBox(color: context.colors.surfaceContainerHigh)));
  }
}

Future<void> saveVideo(BuildContext context, Studio studio, Film v) => guard(context, () async {
      final path = await studio.save(v);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(width: 540, persist: false, duration: const Duration(seconds: 6), content: savedText(path), action: SnackBarAction(label: 'Abrir a pasta', onPressed: () => Native.reveal(path))));
    });

/// O vídeo pronto: ver, baixar e refazer partes.
class VideoCard extends ConsumerWidget {
  const VideoCard(this.v, {super.key});
  final Film v;

  Future<void> _redo(BuildContext context, Studio studio) async {
    final r = await showDialog<(int, String, List<Line>)>(context: context, builder: (_) => _RedoDialog(v));
    if (r != null) await studio.redoScene(v, r.$1, r.$2, r.$3);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final studio = ref.read(studioProvider.notifier), w = ref.watch(studioProvider), tall = v.height > v.width, muted = TextStyle(color: context.colors.onSurfaceVariant, fontSize: 13.5);
    return Align(alignment: Alignment.centerLeft, child: ConstrainedBox(constraints: BoxConstraints(maxWidth: tall ? 360 : v.width == v.height ? 480 : 640), child: Panel(key: Key('video_${v.id}'), padding: const EdgeInsets.all(14), color: context.colors.primaryContainer, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      VideoBox(v, key: ValueKey('tela_${v.id}')), const SizedBox(height: 12),
      Text(v.title, style: display(context, 20)), const SizedBox(height: 2),
      Text('${formatDuration(v.durationMs)}, ${v.width} × ${v.height}, ${v.params.speaks ? v.params.music.isEmpty ? 'com falas' : 'com falas e trilha' : v.params.music.isEmpty ? 'sem som' : 'com trilha'}, criado em ${longTime(v.tookS)}${v.model == 'MiniMax H3' ? ', feito com MiniMax H3' : ''}', style: muted), const SizedBox(height: 12),
      if (v.params.notes.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 12), child: Row(key: const Key('avisos'), crossAxisAlignment: CrossAxisAlignment.start, children: [Icon(Icons.warning_amber_rounded, size: 20, color: context.colors.error), const SizedBox(width: 8), Expanded(child: Text('Assista antes de usar. ${v.params.notes.join(' ')}', style: const TextStyle(height: 1.4)))])),
      Wrap(spacing: 8, runSpacing: 4, children: [
        FilledButton.icon(key: const Key('baixar_video'), icon: const Icon(Icons.download, size: 20), label: const Text('Baixar'), onPressed: () => saveVideo(context, studio, v)),
        TextButton.icon(key: const Key('refazer'), icon: const Icon(Icons.replay, size: 18), label: const Text('Refazer cena'), onPressed: w.locked ? null : () => _redo(context, studio)),
        TextButton.icon(key: const Key('trocar_trilha'), icon: const Icon(Icons.music_note_outlined, size: 18), label: Text(v.params.music.isEmpty ? 'Pôr trilha' : 'Trocar trilha'), onPressed: w.locked ? null : () async {
          final f = await Native.pickMusic();
          if (f != null) await studio.changeMusic(v, f);
        }),
        if (v.params.speaks) PopupMenuButton<Subtitles>(key: const Key('trocar_legenda'), tooltip: 'Trocar a legenda', enabled: !w.locked, onSelected: (x) => studio.changeSubtitles(v, x), itemBuilder: (_) => [for (final x in Subtitles.values) if (x != v.params.subtitles) PopupMenuItem(value: x, child: Text(x.label))], child: Padding(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12), child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.subtitles_outlined, size: 18, color: context.colors.primary), const SizedBox(width: 8), Text('Legenda', style: TextStyle(color: context.colors.primary, fontWeight: FontWeight.w600))]))),
        if (v.params.grade != Grade.high && v.params.motion == Motion.film) TextButton.icon(key: const Key('melhorar'), icon: const Icon(Icons.hd_outlined, size: 20), label: const Text('Fazer na melhor qualidade'), onPressed: w.locked ? null : () async {
          final time = longTime(studio.estimateSeconds(v.params.withFields({'grade': Grade.high.name, 'redo': null})));
          if (await confirm(context, title: 'Fazer na melhor qualidade?', text: 'O roteiro é o mesmo, mas a imagem é criada de novo: fica parecida, não igual. Leva cerca de $time. Este vídeo continua em Meus vídeos.', action: 'Fazer')) await studio.upgrade(v, Grade.high);
        }),
        if (ref.watch(openProjectProvider) == v.projectId) TextButton.icon(key: const Key('outra_versao'), icon: const Icon(Icons.refresh, size: 18), label: const Text('Outra versão'), onPressed: w.locked ? null : () => studio.generate(v.projectId, v.params.withFields({'seed': null}))),
      ]),
    ]))));
  }
}

class _RedoDialog extends StatefulWidget {
  const _RedoDialog(this.v);
  final Film v;
  @override
  State<_RedoDialog> createState() => _RedoDialogState();
}

class _RedoDialogState extends State<_RedoDialog> {
  late final _scenes = widget.v.params.scenes;

  /// O que a pessoa já escreveu em cada cena não se perde ao olhar outra.
  late final _texts = [for (final s in _scenes) TextEditingController(text: s.text)];
  late final _said = [for (final s in _scenes) [for (final l in s.lines) TextEditingController(text: l.text)]];
  var _i = 0;

  @override
  void dispose() {
    for (final c in [..._texts, ..._said.expand((x) => x)]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(title: const Text('Refazer uma cena'), content: SizedBox(width: 480, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (_scenes.length > 1) Padding(padding: const EdgeInsets.only(bottom: 14), child: SceneStrip(widget.v.id, [for (var k = 0; k < _scenes.length; k++) k], selected: _i, onTap: (k) => setState(() => _i = k))),
        TextField(key: const Key('texto_cena'), controller: _texts[_i], minLines: 3, maxLines: 6, maxLength: 600, decoration: InputDecoration(labelText: 'Cena ${_i + 1}', counterText: ''), onChanged: (_) => setState(() {})), const SizedBox(height: 10),
        for (final (k, l) in _scenes[_i].lines.indexed) Padding(padding: const EdgeInsets.only(bottom: 10), child: TextField(key: Key('refala_${_i}_$k'), controller: _said[_i][k], minLines: 1, maxLines: 3, maxLength: 400, decoration: InputDecoration(labelText: l.who, counterText: ''))),
        Text('As outras cenas ficam como estão, e o vídeo atual continua em Meus vídeos.', style: TextStyle(color: context.colors.onSurfaceVariant, height: 1.4)),
      ]))), actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Voltar')),
        FilledButton(key: const Key('refazer_ok'), onPressed: _texts[_i].text.trim().isEmpty ? null : () => Navigator.pop(context, (_i, _texts[_i].text.trim(), [for (final (k, l) in _scenes[_i].lines.indexed) if (speakable(_said[_i][k].text).isNotEmpty) Line(l.who, speakable(_said[_i][k].text), l.tone)])), child: Text('Refazer a cena ${_i + 1}')),
      ]);
}
