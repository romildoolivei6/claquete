import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import '../ai/models.dart';
import '../core/catalog.dart';
import '../core/util.dart';
import '../data/models.dart';
import '../data/state.dart';
import '../services/native.dart';
import 'theme.dart';
import 'widgets.dart';

/// Toca uma voz: uma por vez em todo o aplicativo.
class PlaySound extends StatefulWidget {
  const PlaySound(this.file, {super.key, required this.tip, this.size = 20});
  final File file;
  final String tip;
  final double size;
  static Player? _player;
  static _PlaySoundState? _owner;
  @override
  State<PlaySound> createState() => _PlaySoundState();
}

class _PlaySoundState extends State<PlaySound> {
  var _on = false;
  StreamSubscription<bool>? _sub;

  void _done() {
    _sub?.cancel();
    _sub = null;
    if (mounted) setState(() => _on = false);
  }

  Future<void> _tap() async {
    final mine = PlaySound._owner == this && _on;
    PlaySound._owner?._done();
    PlaySound._owner = null;
    if (mine) return PlaySound._player?.stop();
    final p = PlaySound._player ??= Player(configuration: const PlayerConfiguration(title: 'Claquete'));
    PlaySound._owner = this;
    setState(() => _on = true);
    await p.open(Media(Uri.file(widget.file.path).toString()));
    _sub = p.stream.completed.listen((end) => end ? _done() : null);
  }

  @override
  void dispose() {
    if (PlaySound._owner == this) {
      PlaySound._owner = null;
      PlaySound._player?.stop();
    }
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IconButton(tooltip: _on ? 'Parar' : widget.tip, iconSize: widget.size, visualDensity: VisualDensity.compact, color: context.colors.primary, icon: Icon(_on ? Icons.stop_circle_outlined : Icons.play_circle_outline), onPressed: _tap);
}

/// O rosto de um personagem, ou as iniciais enquanto ele não foi criado.
class Face extends ConsumerWidget {
  const Face(this.c, {super.key, this.size = 44});
  final Character c;
  final double size;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(revisionProvider);
    final f = c.id.isEmpty ? null : File(ref.watch(bootProvider).paths.portrait(c.id));
    Widget empty() => ColoredBox(color: context.colors.surfaceContainerHighest, child: Center(child: c.narrator ? Icon(Icons.record_voice_over_outlined, size: size * 0.45, color: context.colors.onSurfaceVariant) : Text(c.name.isEmpty ? '?' : c.name.characters.first.toUpperCase(), style: display(context, size * 0.42, color: context.colors.onSurfaceVariant))));
    return ClipRRect(borderRadius: BorderRadius.circular(size * 0.18), child: SizedBox(width: size, height: size * 1.25, child: f == null || !f.existsSync() ? empty() : Image.file(f, key: ValueKey(f.lastModifiedSync()), fit: BoxFit.cover, alignment: Alignment.topCenter, cacheWidth: (size * 2.5).round(), semanticLabel: 'Rosto de ${c.name}', errorBuilder: (_, _, _) => empty())));
  }
}

/// Um personagem: rosto, voz e o que dá para mudar.
class CharacterCard extends ConsumerWidget {
  const CharacterCard(this.c, {super.key, this.style = 'Cinema', this.onRemove});
  final Character c;
  final String style;
  final VoidCallback? onRemove;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(revisionProvider);
    final w = ref.watch(studioProvider), studio = ref.read(studioProvider.notifier), paths = ref.watch(bootProvider).paths, muted = TextStyle(color: context.colors.onSurfaceVariant, height: 1.4, fontSize: 14);
    final voice = File(paths.voice(c.id)), hasVoice = voice.existsSync(), hasFace = c.narrator || File(paths.portrait(c.id)).existsSync(), making = w.rehearsing == c.id;
    return Panel(key: Key('personagem_${c.key}'), padding: const EdgeInsets.all(14), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Face(c, size: 92), const SizedBox(width: 16),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [Expanded(child: Text(c.name, style: display(context, 18))), if (hasVoice) PlaySound(voice, tip: 'Ouvir a voz de ${c.name}', size: 24)]),
        if (!c.narrator) Text(c.look.isEmpty ? 'Aparência: escolhida na criação' : c.look, style: const TextStyle(height: 1.4)),
        Text(c.voice.isEmpty ? 'Voz: escolhida na criação' : 'Voz: ${c.voice}', style: muted), const SizedBox(height: 6),
        if (making) Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [LinearProgressIndicator(value: w.progress.fraction == 0 ? null : w.progress.fraction, minHeight: 6, borderRadius: BorderRadius.circular(4)), const SizedBox(height: 6), Row(children: [Expanded(child: Text(w.progress.label, style: muted)), TextButton(onPressed: studio.cancelGeneration, child: const Text('Cancelar'))])]))
        else Wrap(spacing: 4, children: [
          if (!hasVoice || !hasFace) TextButton.icon(key: Key('criar_${c.key}'), icon: const Icon(Icons.auto_awesome_outlined, size: 18), label: Text(c.narrator ? 'Criar a voz' : hasFace ? 'Criar a voz' : hasVoice ? 'Criar o rosto' : 'Criar rosto e voz'), onPressed: w.locked ? null : () => guard(context, () => studio.meet(c, style: style))),
          TextButton(key: Key('editar_${c.key}'), onPressed: w.locked ? null : () => editCharacter(context, studio, c), child: const Text('Mudar')),
          PopupMenuButton<VoidCallback>(tooltip: 'Mais opções de ${c.name}', icon: const Icon(Icons.more_horiz, size: 20), enabled: !w.locked, onSelected: (f) => f(), itemBuilder: (_) => [
            if (hasFace && !c.narrator) PopupMenuItem(value: () => guard(context, () => studio.meet(c, style: style, face: true)), child: const Text('Outro rosto')),
            if (hasVoice) PopupMenuItem(value: () => guard(context, () => studio.meet(c, style: style, speech: true)), child: const Text('Outra voz')),
            if (!c.narrator) PopupMenuItem(value: () async {
              final f = await Native.pickImage();
              if (f == null || !context.mounted || !await confirm(context, title: 'Usar esta foto?', text: 'O rosto da foto vai aparecer nas cenas. Use só fotos suas ou de quem autorizou.', action: 'Usar a foto')) return;
              if (context.mounted) await guard(context, () => studio.usePhoto(c, f));
            }, child: const Text('Usar uma foto')),
            PopupMenuItem(value: () async {
              final f = await Native.pickVoice();
              if (f == null || !context.mounted || !await confirm(context, title: 'Usar esta voz?', text: 'O personagem vai falar com a voz da gravação. Use só a sua voz ou a de quem autorizou por escrito. Imitar alguém sem permissão é crime em muitos casos.', action: 'Tenho autorização')) return;
              if (context.mounted) await guard(context, () => studio.useVoice(c, f));
            }, child: const Text('Usar uma gravação de voz')),
            if (onRemove != null) PopupMenuItem(value: onRemove, child: const Text('Apagar')),
          ]),
        ]),
      ])),
    ]));
  }
}

Future<void> editCharacter(BuildContext context, Studio studio, Character c, {bool create = false}) async {
  final now = await showDialog<Character>(context: context, builder: (_) => _CharacterDialog(c, create: create));
  if (now == null) return;
  await studio.saveCharacter(now);
}

class _CharacterDialog extends StatefulWidget {
  const _CharacterDialog(this.c, {required this.create});
  final Character c;
  final bool create;
  @override
  State<_CharacterDialog> createState() => _CharacterDialogState();
}

class _CharacterDialogState extends State<_CharacterDialog> {
  late final _name = TextEditingController(text: widget.c.name), _look = TextEditingController(text: widget.c.look), _voice = TextEditingController(text: widget.c.voice);
  @override
  void dispose() {
    _name.dispose();
    _look.dispose();
    _voice.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(title: Text(widget.create ? 'Novo personagem' : widget.c.name), content: SizedBox(width: 480, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        if (widget.create) Padding(padding: const EdgeInsets.only(bottom: 14), child: TextField(key: const Key('nome_personagem'), controller: _name, autofocus: true, maxLength: 40, decoration: const InputDecoration(labelText: 'Nome', counterText: ''), onChanged: (_) => setState(() {}))),
        if (!widget.c.narrator) TextField(key: const Key('aparencia'), controller: _look, minLines: 2, maxLines: 5, maxLength: 500, decoration: const InputDecoration(labelText: 'Aparência', hintText: 'Idade, rosto, cabelo, roupa e cores', counterText: '')), const SizedBox(height: 14),
        TextField(key: const Key('voz'), controller: _voice, minLines: 1, maxLines: 4, maxLength: 300, decoration: const InputDecoration(labelText: 'Voz', hintText: 'Grave, calma, um pouco rouca, 50 anos', counterText: '')), const SizedBox(height: 10),
        if (!widget.create) Text('Ao mudar a aparência ou a voz, ela é criada de novo. Os vídeos prontos não mudam.', style: TextStyle(color: context.colors.onSurfaceVariant, height: 1.4)),
      ]))), actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Voltar')),
        FilledButton(key: const Key('salvar_personagem'), onPressed: _name.text.trim().isEmpty ? null : () => Navigator.pop(context, widget.c.withFields({'name': _name.text.trim(), 'look': _look.text.trim(), 'voice': _voice.text.trim()})), child: const Text('Salvar')),
      ]);
}

/// Cria ou muda uma série.
Future<Series?> editSeries(BuildContext context, WidgetRef ref, [Series? old]) async {
  final now = await showDialog<Series>(context: context, builder: (_) => _SeriesDialog(old));
  if (now != null) await ref.read(dbProvider).saveSeries(now);
  return now;
}

class _SeriesDialog extends StatefulWidget {
  const _SeriesDialog(this.old);
  final Series? old;
  @override
  State<_SeriesDialog> createState() => _SeriesDialogState();
}

class _SeriesDialogState extends State<_SeriesDialog> {
  late final _name = TextEditingController(text: widget.old?.name), _about = TextEditingController(text: widget.old?.about);
  late var _style = widget.old?.style ?? 'Cinema', _shape = widget.old?.shape ?? Shape.wide;
  @override
  void dispose() {
    _name.dispose();
    _about.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(title: Text(widget.old == null ? 'Nova série' : 'Mudar a série'), content: SizedBox(width: 520, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        TextField(key: const Key('nome_serie'), controller: _name, autofocus: true, maxLength: 60, decoration: const InputDecoration(labelText: 'Nome', counterText: ''), onChanged: (_) => setState(() {})), const SizedBox(height: 14),
        TextField(key: const Key('sobre_serie'), controller: _about, minLines: 3, maxLines: 8, maxLength: 2500, decoration: const InputDecoration(labelText: 'Sobre a série', hintText: 'Onde se passa, o clima, o conflito e o que não pode mudar. O roteirista lê isto em todo episódio.', counterText: '')), const SizedBox(height: 14),
        Wrap(spacing: 8, runSpacing: 8, children: [
          Choice<String>(label: 'Estilo', value: _style, options: {for (final s in styles) s.name: s.name}, onChanged: (v) => setState(() => _style = v)),
          Choice<Shape>(label: 'Formato', value: _shape, options: {for (final s in Shape.values) s: s.label}, details: {for (final s in Shape.values) s: s.use}, onChanged: (v) => setState(() => _shape = v)),
        ]),
      ]))), actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Voltar')),
        FilledButton(key: const Key('salvar_serie'), onPressed: _name.text.trim().isEmpty ? null : () => Navigator.pop(context, Series(id: widget.old?.id ?? newId(), name: _name.text.trim(), about: _about.text.trim(), style: _style, shape: _shape, createdAt: widget.old?.createdAt ?? nowMs())), child: const Text('Salvar')),
      ]);
}

/// Séries: o elenco fixo e os episódios de cada uma.
class SeriesView extends ConsumerWidget {
  const SeriesView({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(seriesProvider).value ?? const <Series>[], cast = ref.watch(castProvider).value ?? const <Character>[], films = ref.watch(videosProvider).value ?? const <Film>[], studio = ref.read(studioProvider.notifier), w = ref.watch(studioProvider), muted = TextStyle(color: context.colors.onSurfaceVariant, height: 1.45);
    ref.watch(settingsProvider);
    final lacks = [for (final k in [ModelKind.image, ModelKind.voice]) if (studio.active(k) == null) k];
    return PageFrame(title: 'Séries e elenco', about: 'Em uma série, os personagens têm sempre o mesmo rosto e a mesma voz, e o roteirista sabe o que aconteceu nos episódios anteriores.', children: [
      if (lacks.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 14), child: Panel(onTap: () => ref.read(sectionProvider.notifier).open(Section.models), child: Row(children: [Icon(Icons.download, color: context.colors.primary), const SizedBox(width: 12), Expanded(child: Text(lacks.length == 2 ? 'Baixe os modelos de imagem e de voz para criar o elenco.' : lacks.first == ModelKind.image ? 'Baixe o modelo de imagem para criar os rostos.' : 'Baixe o modelo de voz para criar as vozes.')), Icon(Icons.chevron_right, color: context.colors.onSurfaceVariant)]))),
      Align(alignment: Alignment.centerLeft, child: FilledButton.icon(key: const Key('nova_serie'), icon: const Icon(Icons.add, size: 20), label: const Text('Nova série'), onPressed: () => editSeries(context, ref))),
      for (final s in list) ...[
        const SizedBox(height: 28),
        Row(children: [
          Expanded(child: Text(s.name, style: display(context, 23))),
          TextButton(onPressed: () => editSeries(context, ref, s), child: const Text('Mudar')),
          TextButton(onPressed: w.locked ? null : () async {
            if (!await confirm(context, title: 'Apagar a série?', text: 'O elenco dela, com os rostos e as vozes, é apagado. Os episódios prontos continuam em Meus vídeos.', action: 'Apagar', danger: true)) return;
            for (final c in cast.where((c) => c.owner == s.id)) {
              await studio.removeCharacter(c);
            }
            await studio.db.deleteSeries(s.id);
          }, child: const Text('Apagar')),
        ]),
        if (s.about.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4, bottom: 4), child: Text(s.about, maxLines: 4, overflow: TextOverflow.ellipsis, style: muted)),
        Padding(padding: const EdgeInsets.only(top: 4, bottom: 12), child: Wrap(spacing: 10, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          FilledButton.tonalIcon(key: Key('episodio_${s.name}'), icon: const Icon(Icons.movie_creation_outlined, size: 20), label: Text('Criar o episódio ${films.where((v) => v.params.series == s.id).length + 1}'), onPressed: () async {
            await ref.read(settingsProvider.notifier).set('series', s.id);
            ref.read(openProjectProvider.notifier).open(null);
            ref.read(sectionProvider.notifier).open(Section.chat);
          }),
          OutlinedButton.icon(key: Key('novo_personagem_${s.name}'), icon: const Icon(Icons.person_add_alt, size: 20), label: const Text('Novo personagem'), onPressed: w.locked ? null : () => editCharacter(context, studio, Character(id: newId(), name: '', owner: s.id, seed: nowMs() % (1 << 30), createdAt: nowMs()), create: true)),
        ])),
        for (final c in cast.where((c) => c.owner == s.id)) Padding(padding: const EdgeInsets.only(bottom: 10), child: CharacterCard(c, style: s.style, onRemove: () async {
          if (await confirm(context, title: 'Apagar ${c.name}?', text: 'O rosto e a voz são apagados. Os vídeos prontos não mudam.', action: 'Apagar', danger: true)) await studio.removeCharacter(c);
        })),
        if (!cast.any((c) => c.owner == s.id)) Text('O elenco aparece aqui. Crie os personagens agora ou deixe o roteirista criar no primeiro episódio.', style: muted),
      ],
      if (list.isEmpty) Padding(padding: const EdgeInsets.only(top: 18), child: Text('Dê um nome à sua série e conte do que ela trata. Depois é só pedir o primeiro episódio.', style: muted)),
    ]);
  }
}
