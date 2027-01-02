import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/state.dart';
import 'calendar.dart';
import 'cast.dart';
import 'chat.dart';
import 'library.dart';
import 'models_ui.dart';
import 'settings.dart';
import 'theme.dart';
import 'widgets.dart';

/// A janela: conversas à esquerda e o trabalho no centro.
class Shell extends ConsumerStatefulWidget {
  const Shell({super.key});
  @override
  ConsumerState<Shell> createState() => _ShellState();
}

class _ShellState extends ConsumerState<Shell> {
  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_key);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final studio = ref.read(studioProvider.notifier);
      await studio.refreshGpus();
      await studio.checkCard();
      await studio.resumeInterrupted();
      if (mounted) studio.watchCalendar();
    });
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_key);
    super.dispose();
  }

  bool _key(KeyEvent e) {
    if (e is! KeyDownEvent || !mounted || !HardwareKeyboard.instance.isControlPressed || !(ModalRoute.of(context)?.isCurrent ?? true)) return false;
    final k = e.logicalKey, to = {LogicalKeyboardKey.digit1: Section.chat, LogicalKeyboardKey.digit2: Section.series, LogicalKeyboardKey.digit3: Section.calendar, LogicalKeyboardKey.digit4: Section.videos, LogicalKeyboardKey.digit5: Section.models, LogicalKeyboardKey.comma: Section.settings}[k];
    if (to != null) {
      ref.read(sectionProvider.notifier).open(to);
    } else if (k == LogicalKeyboardKey.keyN) {
      _new();
    } else if (k == LogicalKeyboardKey.enter && ref.read(sectionProvider) == Section.chat) {
      final id = ref.read(openProjectProvider), studio = ref.read(studioProvider.notifier), w = ref.read(studioProvider);
      if (id == null || w.locked) return false;
      studio.db.project(id).then((p) => p != null && p.draft.ready ? studio.generate(id, p.draft) : null);
    } else {
      return false;
    }
    return true;
  }

  void _new() {
    ref.read(openProjectProvider.notifier).open(null);
    ref.read(sectionProvider.notifier).open(Section.chat);
  }

  @override
  Widget build(BuildContext context) => Scaffold(body: Row(children: [
        SizedBox(width: 256, child: Material(color: context.colors.surfaceContainerLow, shape: Border(right: BorderSide(color: context.colors.outlineVariant)), child: _Sidebar(onNew: _new))),
        Expanded(child: switch (ref.watch(sectionProvider)) {
          Section.chat => Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 860), child: const Padding(padding: EdgeInsets.only(top: 14), child: Conversation()))),
          Section.series => const SeriesView(), Section.calendar => const CalendarView(), Section.videos => const LibraryView(), Section.models => const ModelsView(), Section.settings => const SettingsView(),
        }),
      ]));
}

class _Sidebar extends ConsumerWidget {
  const _Sidebar({required this.onNew});
  final VoidCallback onNew;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(projectsProvider).value ?? const [], open = ref.watch(openProjectProvider), section = ref.watch(sectionProvider), w = ref.watch(studioProvider), studio = ref.read(studioProvider.notifier);
    ref.watch(settingsProvider);
    Widget nav(Section s, IconData icon, String label) => _Item(key: Key('ir_${s.name}'), icon: icon, label: label, selected: section == s, onTap: () => ref.read(sectionProvider.notifier).open(s));
    final gpu = studio.gpu;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(padding: const EdgeInsets.fromLTRB(18, 18, 16, 16), child: Row(children: [const Logo(size: 34), const SizedBox(width: 10), Text('Claquete', style: display(context, 24))])),
      Padding(padding: const EdgeInsets.fromLTRB(12, 0, 12, 12), child: FilledButton.icon(key: const Key('novo_video'), onPressed: onNew, icon: const Icon(Icons.add, size: 20), label: const Text('Novo vídeo'))),
      nav(Section.series, Icons.theater_comedy_outlined, 'Séries e elenco'),
      nav(Section.calendar, Icons.calendar_month_outlined, 'Calendário'),
      nav(Section.videos, Icons.video_library_outlined, 'Meus vídeos'),
      nav(Section.models, Icons.memory, 'Modelos de IA'),
      nav(Section.settings, Icons.settings_outlined, 'Configurações'),
      Padding(padding: const EdgeInsets.fromLTRB(20, 20, 16, 6), child: Text('Conversas', style: TextStyle(color: context.colors.onSurfaceVariant, fontWeight: FontWeight.w600, fontSize: 13.5))),
      Expanded(child: list.isEmpty
          ? Padding(padding: const EdgeInsets.symmetric(horizontal: 20), child: Text('Suas conversas ficam aqui.', style: TextStyle(color: context.colors.onSurfaceVariant)))
          : ListView.builder(padding: const EdgeInsets.only(bottom: 12), itemCount: list.length, itemBuilder: (context, i) {
              final p = list[i];
              return _Item(label: p.title, selected: section == Section.chat && open == p.id, onTap: () {
                ref.read(openProjectProvider.notifier).open(p.id);
                ref.read(sectionProvider.notifier).open(Section.chat);
              }, onDelete: () async {
                final busy = ref.read(studioProvider);
                if (busy.composing == p.id || busy.busy && (await studio.db.tasks()).any((t) => t.id == busy.generating && t.projectId == p.id)) {
                  if (context.mounted) context.toast('Espere a criação terminar.');
                  return;
                }
                if (!context.mounted || !await confirm(context, title: 'Apagar conversa?', text: 'Os vídeos dela continuam em Meus vídeos.', action: 'Apagar', danger: true)) return;
                if (ref.read(openProjectProvider) == p.id) ref.read(openProjectProvider.notifier).open(null);
                await ref.read(dbProvider).deleteProject(p.id);
              });
            })),
      if (w.downloading || w.busy) Padding(padding: const EdgeInsets.fromLTRB(20, 10, 16, 4), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(w.testing != null ? 'Conferindo: ${w.testing}' : w.moving ? 'Movendo os modelos' : w.rehearsing != null ? w.progress.label : w.generating != null ? (w.scenes > 1 ? 'Cena ${w.scene < 1 ? 1 : w.scene} de ${w.scenes}' : w.progress.label) : 'Baixando modelos', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), const SizedBox(height: 6),
        LinearProgressIndicator(value: !w.busy || w.progress.fraction == 0 ? null : w.progress.fraction, minHeight: 4, borderRadius: BorderRadius.circular(3)),
      ])),
      Padding(padding: const EdgeInsets.fromLTRB(20, 8, 16, 14), child: Row(children: [
        Icon(gpu == null ? Icons.developer_board : Icons.bolt, size: 18, color: context.colors.secondary), const SizedBox(width: 8),
        Expanded(child: Tooltip(message: 'Onde o vídeo é calculado. Mude em Configurações.', child: Text(studio.gpus == null ? 'Procurando placa de vídeo...' : gpu?.name ?? 'Processador', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: context.colors.onSurfaceVariant)))),
      ])),
    ]);
  }
}

class _Item extends StatefulWidget {
  const _Item({super.key, required this.label, required this.selected, required this.onTap, this.icon, this.onDelete});
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;
  final VoidCallback? onDelete;
  @override
  State<_Item> createState() => _ItemState();
}

class _ItemState extends State<_Item> {
  var _over = false;
  @override
  Widget build(BuildContext context) => MouseRegion(onEnter: (_) => setState(() => _over = true), onExit: (_) => setState(() => _over = false), child: Padding(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1), child: Material(
        color: widget.selected ? context.colors.primaryContainer : Colors.transparent, borderRadius: BorderRadius.circular(8),
        child: InkWell(borderRadius: BorderRadius.circular(8), onTap: widget.onTap, child: SizedBox(height: 40, child: Row(children: [
          const SizedBox(width: 12), if (widget.icon != null) ...[Icon(widget.icon, size: 20, color: widget.selected ? context.colors.onPrimaryContainer : context.colors.onSurfaceVariant), const SizedBox(width: 12)],
          Expanded(child: Text(widget.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15, fontWeight: widget.selected ? FontWeight.w600 : FontWeight.w500))),
          if (widget.onDelete != null && (_over || widget.selected)) IconButton(tooltip: 'Apagar conversa', iconSize: 18, constraints: const BoxConstraints.tightFor(width: 36, height: 36), padding: EdgeInsets.zero, icon: const Icon(Icons.delete_outline), onPressed: widget.onDelete) else const SizedBox(width: 10),
        ]))),
      )));
}
