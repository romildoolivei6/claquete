import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../ai/models.dart';
import '../core/util.dart';
import '../data/models.dart';
import '../data/state.dart';
import 'cards.dart';
import 'cast.dart';
import 'models_ui.dart';
import 'theme.dart';
import 'widgets.dart';

/// A conversa: mensagens, cartões e o campo de escrever, com os dois caminhos.
class Conversation extends ConsumerStatefulWidget {
  const Conversation({super.key});
  @override
  ConsumerState<Conversation> createState() => _ConversationState();
}

class _ConversationState extends ConsumerState<Conversation> {
  late final _text = TextEditingController(text: _typed['${ref.read(openProjectProvider)}']);
  final _scroll = ScrollController();
  var _count = 0, _sending = false;
  String? _id;
  static final _typed = <String, String>{};
  late final _focus = FocusNode(onKeyEvent: (_, e) {
    // Enter envia e Shift+Enter pula linha.
    if (e is! KeyDownEvent || e.logicalKey != LogicalKeyboardKey.enter || HardwareKeyboard.instance.isShiftPressed || HardwareKeyboard.instance.isControlPressed) return KeyEventResult.ignored;
    _send();
    return KeyEventResult.handled;
  });
  static const _ideas = ['Um cachorro caramelo que vira super-herói do bairro, vertical, 3 cenas', 'A história de uma semente que vira árvore, em aquarela', 'Um robô aprendendo a fazer pão de queijo, animação 3D'];
  static const _prompts = ['Cena 1: uma sala escura, chuva na janela. Helena abre a porta devagar.\nHelena: Tem alguém aí?\nCena 2: um homem de casaco preto sai da sombra.\nOtávio (calmo): Eu estava esperando você.', 'Um café fumegante em uma mesa de madeira, chuva na janela, luz quente, a câmera se aproxima devagar', 'Cena 1: um barco pequeno sai do porto ao amanhecer\nCena 2: golfinhos pulam ao lado do barco\nCena 3: o barco some no horizonte dourado'];

  @override
  void dispose() {
    _typed['$_id'] = _text.text;
    _text.dispose();
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Chegou algo novo: desce até ele, mesmo que a pessoa tenha rolado para cima.
  void _follow(int count) {
    if (count > _count) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients && _scroll.offset > 0) _scroll.animateTo(0, duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
      });
    }
    _count = count;
  }

  bool get _ready => ref.read(settingsProvider)['mode'] == 'prompt';
  void _send() {
    final t = _text.text;
    if (t.trim().isEmpty || ref.read(studioProvider).composing != null) return;
    _text.clear();
    _typed.remove('${ref.read(openProjectProvider)}');
    _sending = true; // a conversa nova nasce agora: o campo continua vazio
    ref.read(studioProvider.notifier).send(t, ready: _ready).whenComplete(() => _sending = false);
  }

  @override
  Widget build(BuildContext context) {
    final id = _id = ref.watch(openProjectProvider), messages = id == null ? const <ChatMessage>[] : ref.watch(messagesProvider(id)).value ?? const [], w = ref.watch(studioProvider), ready = ref.watch(settingsProvider)['mode'] == 'prompt';
    // O que foi escrito em uma conversa espera nela, sem passar para outra.
    ref.listen(openProjectProvider, (old, next) {
      if (_sending) return;
      _typed['$old'] = _text.text;
      _text.text = _typed['$next'] ?? '';
    });
    final tasks = {for (final t in ref.watch(tasksProvider).value ?? const <GenTask>[]) t.id: t}, videos = {for (final v in ref.watch(videosProvider).value ?? const <Film>[]) v.id: v};
    final lastDraft = messages.where((m) => m.draft != null).lastOrNull?.id, composing = w.composing != null && w.composing == id, studio = ref.read(studioProvider.notifier), missing = studio.active(ModelKind.video) == null;
    _follow(messages.length + (composing ? 1 : 0));
    return Column(children: [
      if (missing || w.downloading || studio.unfinished.isNotEmpty) Padding(padding: const EdgeInsets.fromLTRB(20, 4, 20, 8), child: w.downloading || studio.unfinished.isNotEmpty ? const DownloadCard(canDiscard: true) : Panel(onTap: () => ref.read(sectionProvider.notifier).open(Section.models), child: Row(children: [
        Icon(Icons.download, color: context.colors.primary), const SizedBox(width: 12), Expanded(child: Text('Baixe o modelo de vídeo para começar.', style: const TextStyle(height: 1.4))), Icon(Icons.chevron_right, color: context.colors.onSurfaceVariant),
      ]))),
      Expanded(child: messages.isEmpty && !composing
          ? Center(child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(28, 12, 28, 12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(ready ? 'Cole o roteiro e eu filmo' : 'O que vamos filmar?', style: display(context, 32)), const SizedBox(height: 8),
              Text(ready ? 'Escreva Cena 1, Cena 2 e assim por diante. Para alguém falar, ponha o nome e dois-pontos antes da fala. Dá para colar um episódio inteiro.' : 'Conte a ideia. Eu escrevo as cenas e as falas, crio o elenco e você ajusta tudo antes de gerar.', style: TextStyle(fontSize: 16, height: 1.45, color: context.colors.onSurfaceVariant)), const SizedBox(height: 22),
              for (final e in ready ? _prompts : _ideas) Padding(padding: const EdgeInsets.only(bottom: 10), child: Panel(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13), onTap: () {
                _text.text = e;
                _focus.requestFocus();
              }, child: SizedBox(width: double.infinity, child: Text(e, style: const TextStyle(height: 1.45))))),
            ])))
          : ListView(reverse: true, controller: _scroll, padding: const EdgeInsets.fromLTRB(20, 12, 20, 12), children: [
              if (composing) _Composing(w.partial, w.writing),
              for (final m in messages.reversed) Padding(key: ValueKey(m.id), padding: const EdgeInsets.only(bottom: 16), child: switch (m.role) {
                'task' => videos[m.taskId] != null ? VideoCard(videos[m.taskId]!) : tasks[m.taskId] == null ? const SizedBox.shrink() : TaskCard(tasks[m.taskId]!),
                'model' => NeedModelCard(m, projectId: id!),
                'error' => Panel(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Icon(Icons.error_outline, color: context.colors.error), const SizedBox(width: 10), Expanded(child: Text(m.content, style: const TextStyle(height: 1.4)))]),
                    Align(alignment: Alignment.centerRight, child: TextButton(onPressed: w.composing != null ? null : () => studio.retry(id!), child: const Text('Tentar de novo'))),
                  ])),
                'user' => Align(alignment: Alignment.centerRight, child: Container(constraints: const BoxConstraints(maxWidth: 620), padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11), decoration: BoxDecoration(color: context.colors.surfaceContainerHigh, borderRadius: BorderRadius.circular(12)), child: SelectableText(m.content, style: const TextStyle(fontSize: 16, height: 1.4)))),
                _ => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    if (m.content.isNotEmpty) SelectableText(m.content, style: const TextStyle(fontSize: 16, height: 1.45)),
                    if (m.draft != null) Padding(padding: const EdgeInsets.only(top: 10), child: PlanCard(m.draft!, projectId: id!, editable: m.id == lastDraft)),
                  ]),
              }),
            ])),
      Padding(padding: const EdgeInsets.fromLTRB(20, 6, 16, 16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (messages.isEmpty && !composing) _Ahead(ready: ready),
        SegmentedButton<bool>(key: const Key('modo'), showSelectedIcon: false, style: const ButtonStyle(minimumSize: WidgetStatePropertyAll(Size(44, 38)), textStyle: WidgetStatePropertyAll(TextStyle(fontFamily: 'Barlow', fontSize: 14, fontWeight: FontWeight.w600))), segments: const [ButtonSegment(value: false, icon: Icon(Icons.lightbulb_outline, size: 18), label: Text('Criar a ideia')), ButtonSegment(value: true, icon: Icon(Icons.notes, size: 18), label: Text('Já tenho o roteiro'))], selected: {ready}, onSelectionChanged: (v) => ref.read(settingsProvider.notifier).set('mode', v.first ? 'prompt' : 'idea')), const SizedBox(height: 8),
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(child: TextField(key: const Key('mensagem'), controller: _text, focusNode: _focus, minLines: 1, maxLines: 8, inputFormatters: [LengthLimitingTextInputFormatter(60000)], decoration: InputDecoration(hintText: ready ? 'Cole ou escreva o roteiro' : messages.isEmpty ? 'Conte a ideia do vídeo' : 'Peça uma mudança no roteiro'))),
          const SizedBox(width: 8),
          if (composing) IconButton.filledTonal(key: const Key('parar'), tooltip: 'Parar', constraints: const BoxConstraints.tightFor(width: 48, height: 48), onPressed: studio.cancelCompose, icon: const Icon(Icons.stop_rounded))
          else ListenableBuilder(listenable: _text, builder: (_, _) => IconButton.filled(key: const Key('enviar'), tooltip: 'Enviar (Enter)', constraints: const BoxConstraints.tightFor(width: 48, height: 48), onPressed: w.composing != null || _text.text.trim().isEmpty ? null : _send, icon: const Icon(Icons.arrow_upward))),
        ]),
      ])),
    ]);
  }
}

class _Composing extends StatelessWidget {
  const _Composing(this.partial, this.step);
  final String partial, step;
  @override
  Widget build(BuildContext context) {
    // A versão em inglês é para o modelo de vídeo: enquanto escreve, mostra só o que a pessoa lê.
    final text = [for (final l in partial.split('\n')) if (l.trim().isNotEmpty && !RegExp(r'^\W*prompt', caseSensitive: false).hasMatch(l)) l.replaceAll('*', '').trim()].join('\n');
    return Padding(padding: const EdgeInsets.only(bottom: 14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2.5)), const SizedBox(width: 12), Text(step.isEmpty ? 'Escrevendo o roteiro...' : '$step...', style: TextStyle(color: context.colors.onSurfaceVariant))]),
      if (text.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: Panel(child: SizedBox(width: double.infinity, child: Text(text, style: const TextStyle(height: 1.5))))),
    ]));
  }
}

/// Falta um modelo para atender o pedido: baixa daqui mesmo.
class NeedModelCard extends ConsumerWidget {
  const NeedModelCard(this.m, {super.key, required this.projectId});
  final ChatMessage m;
  final String projectId;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(settingsProvider);
    final w = ref.watch(studioProvider), studio = ref.read(studioProvider.notifier), kind = ModelKind.values.where((k) => k.name == m.content).firstOrNull ?? ModelKind.video, words = kind == ModelKind.text;
    final model = studio.device.best(kind), ready = studio.active(kind) != null, waiting = model != null && w.queue.contains(model.id);
    final (what, todo) = switch (kind) { ModelKind.text => ('o modelo que escreve roteiros', 'eu escrevo o seu'), ModelKind.video => ('o modelo que filma', 'toque em gerar'), ModelKind.image => ('o modelo que cria as imagens', 'toque em gerar'), ModelKind.voice => ('o modelo das vozes', 'toque em gerar') };
    final text = ready ? (words ? 'O roteirista está pronto.' : 'Pronto: ${what.replaceFirst('o modelo', 'o modelo')} foi baixado. Toque em gerar.')
        : model == null ? (words ? 'Este computador não tem memória para o modelo que escreve roteiros. Dá para usar o seu texto como prompt.' : 'Este computador não tem memória para $what.')
        : waiting ? 'Baixando $what. Quando terminar, $todo.' : 'Falta baixar $what, uma vez só. Depois ele funciona sem internet.';
    return Panel(key: const Key('falta_modelo'), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(text, style: const TextStyle(height: 1.45, fontSize: 16)), const SizedBox(height: 12),
      Wrap(spacing: 10, runSpacing: 8, children: [
        if (ready && words) FilledButton(onPressed: w.composing != null ? null : () => studio.retry(projectId), child: const Text('Escrever o roteiro')),
        if (!ready && model != null && !waiting) FilledButton.icon(key: const Key('baixar_modelo'), icon: const Icon(Icons.download, size: 20), label: Text('Baixar ${model.name} (${formatBytes(studio.downloader.missing(model.files))})'), onPressed: () async {
          if (await acceptTerms(context, ref, [model])) await studio.downloadFor(kind);
        }),
        if (words && !ready) OutlinedButton(key: const Key('usar_texto'), onPressed: () => studio.retry(projectId, ready: true), child: const Text('Usar meu texto como prompt')),
        if (kind == ModelKind.voice && !ready) OutlinedButton(key: const Key('sem_vozes'), onPressed: w.locked ? null : () async {
          await studio.editDraft(projectId, {'speech': false});
          final p = await studio.db.project(projectId);
          if (p != null) await studio.generate(projectId, p.draft);
        }, child: const Text('Gerar sem as falas')),
      ]),
    ]));
  }
}

/// Série e duração do próximo vídeo, em cima do campo de escrever.
class _Ahead extends ConsumerWidget {
  const _Ahead({required this.ready});
  final bool ready;
  static const lengths = {0: 'Automática', 30: '30 segundos', 60: '1 minuto', 120: '2 minutos', 180: '3 minutos', 300: '5 minutos', 480: '8 minutos', 600: '10 minutos', 900: '15 minutos', 1200: '20 minutos'};
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider), save = ref.read(settingsProvider.notifier), list = ref.watch(seriesProvider).value ?? const <Series>[], films = ref.watch(videosProvider).value ?? const <Film>[], now = list.where((s) => s.id == settings['series']).firstOrNull;
    return Padding(padding: const EdgeInsets.only(bottom: 10), child: Align(alignment: Alignment.centerLeft, child: Wrap(spacing: 8, runSpacing: 8, children: [
      Choice<String>(key: const Key('serie'), label: 'Série', value: now?.id ?? '', options: {'': 'Nenhuma', for (final s in list) s.id: s.name, '+': 'Nova série'}, details: {for (final s in list) s.id: 'O próximo é o episódio ${films.where((v) => v.params.series == s.id).length + 1}'}, onChanged: (v) async {
        if (v != '+') return save.set('series', v);
        final s = await editSeries(context, ref);
        if (s != null) await save.set('series', s.id);
      }),
      if (!ready) Choice<int>(key: const Key('duracao'), label: 'Duração', value: int.tryParse(settings['length'] ?? '') ?? 0, options: lengths, details: const {0: 'Pelo que você escrever'}, onChanged: (v) => save.set('length', '$v')),
    ])));
  }
}
