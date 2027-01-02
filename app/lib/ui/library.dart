import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/util.dart';
import '../data/models.dart';
import '../data/state.dart';
import '../services/native.dart';
import 'cards.dart';
import 'player.dart';
import 'theme.dart';
import 'widgets.dart';

/// Todos os vídeos, com pesquisa.
class LibraryView extends ConsumerStatefulWidget {
  const LibraryView({super.key});
  @override
  ConsumerState<LibraryView> createState() => _LibraryViewState();
}

class _LibraryViewState extends ConsumerState<LibraryView> {
  var _query = '';
  @override
  Widget build(BuildContext context) {
    final all = ref.watch(videosProvider).value ?? const <Film>[], q = fold(_query.trim()), list = [for (final v in all) if (q.isEmpty || fold('${v.title} ${v.params.style} ${v.params.scenes.map((s) => s.text).join(' ')}').contains(q)) v], studio = ref.read(studioProvider.notifier), muted = TextStyle(color: context.colors.onSurfaceVariant, fontSize: 13.5);
    return Padding(padding: const EdgeInsets.fromLTRB(32, 26, 32, 0), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: Text('Meus vídeos', style: display(context, 27))),
        SizedBox(width: 300, child: TextField(key: const Key('pesquisa'), onChanged: (v) => setState(() => _query = v), decoration: const InputDecoration(hintText: 'Título, estilo ou cena', prefixIcon: Icon(Icons.search)))),
      ]), const SizedBox(height: 18),
      Expanded(child: list.isEmpty
          ? Center(child: Text(all.isEmpty ? 'Os vídeos que você criar aparecem aqui.' : 'Nada encontrado para "$_query".', style: TextStyle(color: context.colors.onSurfaceVariant, fontSize: 16)))
          : GridView.builder(padding: const EdgeInsets.only(bottom: 28), gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 300, mainAxisExtent: 246, crossAxisSpacing: 16, mainAxisSpacing: 16), itemCount: list.length, itemBuilder: (context, i) {
              final v = list[i];
              return Panel(key: Key('item_${v.id}'), padding: EdgeInsets.zero, onTap: () => enlarge(context, v), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: LayoutBuilder(builder: (_, b) => Stack(fit: StackFit.expand, children: [
                      Poster(v, width: b.maxWidth),
                      Positioned(right: 8, bottom: 8, child: Container(padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2), decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(4)), child: Text(formatDuration(v.durationMs), style: const TextStyle(color: Colors.white, fontSize: 12.5)))),
                    ]))),
                Padding(padding: const EdgeInsets.fromLTRB(14, 8, 2, 8), child: Row(children: [
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(v.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)), Text('${formatDate(v.createdAt)}, ${formatBytes(v.size)}', maxLines: 1, overflow: TextOverflow.ellipsis, style: muted)])),
                  PopupMenuButton<VoidCallback>(tooltip: 'Mais ações', icon: const Icon(Icons.more_vert, size: 20), onSelected: (f) => f(), itemBuilder: (_) => [
                    PopupMenuItem(value: () => saveVideo(context, studio, v), child: const Text('Baixar')),
                    PopupMenuItem(value: () async {
                      final to = await Native.pickSave(safeFileName(v.title, 'mp4'));
                      if (to == null || !context.mounted) return;
                      await guard(context, () async {
                        await Native.copyOver(ref.read(bootProvider).paths.video(v.id), to);
                        await studio.copySubtitles(v, to);
                      });
                    }, child: const Text('Salvar como')),
                    PopupMenuItem(value: () => studio.reveal(v), child: const Text('Ver na pasta')),
                    PopupMenuItem(value: () async {
                      if (await ref.read(dbProvider).project(v.projectId) == null) {
                        if (context.mounted) context.toast('A conversa deste vídeo foi apagada.');
                        return;
                      }
                      ref.read(openProjectProvider.notifier).open(v.projectId);
                      ref.read(sectionProvider.notifier).open(Section.chat);
                    }, child: const Text('Abrir a conversa')),
                    PopupMenuItem(value: () async {
                      final t = await askText(context, title: 'Mudar o nome', initial: v.title, maxLength: 70);
                      if (t != null) await ref.read(dbProvider).renameVideo(v.id, t);
                    }, child: const Text('Mudar o nome')),
                    PopupMenuItem(value: () async {
                      if (await confirm(context, title: 'Apagar o vídeo?', text: 'As cópias que você já baixou continuam nas suas pastas.', action: 'Apagar', danger: true)) await studio.delete(v);
                    }, child: const Text('Apagar')),
                  ]),
                ])),
              ]));
            })),
    ]));
  }
}
