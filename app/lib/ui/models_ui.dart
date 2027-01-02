import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../ai/models.dart';
import '../core/util.dart';
import '../data/state.dart';
import 'theme.dart';
import 'widgets.dart';

String fitText(Fit f, AiModel m, Device d) {
  if (d.gpu == null) return switch (f) { Fit.good => 'Roda neste computador', Fit.tight => 'No limite da memória deste computador', Fit.no => 'Não cabe na memória deste computador' };
  return switch (f) { Fit.good => 'Roda bem nesta placa de vídeo', Fit.tight => m.gpuMb > d.gpu!.vramMb ? 'Divide o peso com a memória do computador: funciona, mais devagar' : 'No limite da memória do computador', Fit.no => 'Não cabe neste computador' };
}

int _files(Iterable<AiModel> models, int Function(ModelFile) value) => {for (final m in models) for (final f in m.files) f.name: f}.values.fold(0, (n, f) => n + value(f));

/// Andamento do download, igual no começo, na conversa e na lista de modelos.
class DownloadCard extends ConsumerWidget {
  const DownloadCard({super.key, this.canDiscard = false});
  final bool canDiscard;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(settingsProvider);
    final w = ref.watch(studioProvider), studio = ref.read(studioProvider.notifier), models = w.downloading ? [for (final id in w.queue) modelById(id)!] : studio.unfinished;
    if (models.isEmpty) return const SizedBox.shrink();
    final total = _files(models, (f) => f.size), done = total - studio.downloader.missing(models.expand((m) => m.files)), live = w.downloading ? _files(models, (f) => studio.downloader.has(f) ? f.size : w.got[f.name] ?? (studio.downloader.part(f).existsSync() ? studio.downloader.part(f).lengthSync() : 0)) : done;
    final left = w.speed <= 0 ? null : (total - live) / w.speed, muted = TextStyle(color: context.colors.onSurfaceVariant, height: 1.4);
    final time = left == null ? 'medindo a velocidade' : left < 90 ? 'falta cerca de 1 min' : left < 5400 ? 'faltam cerca de ${(left / 60).round()} min' : 'faltam cerca de ${(left / 3600).toStringAsFixed(1).replaceAll('.', ',')} h';
    return Panel(key: const Key('download'), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(child: Text(w.verifying ? 'Conferindo o arquivo...' : w.downloading ? 'Baixando ${models.first.name}' : 'Download pausado', style: const TextStyle(fontWeight: FontWeight.w600))),
        if (w.downloading) TextButton(key: const Key('pausar'), onPressed: studio.pauseDownload, child: const Text('Pausar'))
        else FilledButton(key: const Key('continuar'), style: FilledButton.styleFrom(minimumSize: const Size(64, 44), padding: const EdgeInsets.symmetric(horizontal: 16)), onPressed: () => studio.download(models), child: const Text('Continuar')),
      ]), const SizedBox(height: 4),
      if (!w.downloading && w.downloadError != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(w.downloadError!, style: const TextStyle(height: 1.4))),
      LinearProgressIndicator(value: w.verifying ? null : live / total, minHeight: 6, borderRadius: BorderRadius.circular(4)), const SizedBox(height: 8),
      Row(children: [
        Expanded(child: Text('${formatBytes(live)} de ${formatBytes(total)}${w.downloading && !w.verifying ? ', $time' : ''}', style: muted)),
        if (!w.downloading && canDiscard) TextButton(onPressed: () async {
          if (await confirm(context, title: 'Desistir do download?', text: 'O que já foi baixado deste modelo é apagado para liberar espaço.', action: 'Desistir', danger: true)) await studio.discardDownloads();
        }, child: const Text('Desistir')),
      ]),
    ]));
  }
}

/// O que o aplicativo descobriu sobre o computador.
class ComputerFacts extends ConsumerWidget {
  const ComputerFacts({super.key, this.full = false});
  final bool full;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(settingsProvider);
    final studio = ref.read(studioProvider.notifier), d = studio.device, gpus = studio.gpus, muted = TextStyle(color: context.colors.onSurfaceVariant, height: 1.4, fontSize: 14);
    String gb(int mb) => formatBytes(mb * 1048576);
    Widget row(IconData icon, String title, String text) => Padding(padding: const EdgeInsets.symmetric(vertical: 7), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 22, color: context.colors.secondary), const SizedBox(width: 14), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(title, style: const TextStyle(fontWeight: FontWeight.w600, height: 1.3)), if (text.isNotEmpty) Text(text, style: muted)])),
        ]));
    String usable(Adapter c) => gpus == null ? 'Conferindo se ela serve para criar vídeos...' : gpus.any((g) => g.name.startsWith(c.name) || c.name.startsWith(g.name)) ? (c.integrated ? 'Embutida no processador, usa a memória dele' : 'Pronta para criar vídeos') : c.integrated ? 'Embutida no processador' : 'O driver não respondeu. Atualize o driver desta placa';
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final c in d.cards) row(Icons.bolt, c.name, '${c.vramMb < 600 ? 'Memória dividida com o computador' : '${gb(c.vramMb)} de memória de vídeo'}${full && c.driver.isNotEmpty ? ', driver ${c.driver}' : ''}. ${usable(c)}.'),
      if (d.cards.isEmpty) row(Icons.bolt, 'Nenhuma placa de vídeo com driver', 'O cálculo fica no processador. Se há uma placa, instale o driver do fabricante.'),
      row(Icons.developer_board, d.cpu.isEmpty ? 'Processador' : d.cpu, '${plural(d.cores, 'núcleo', 'núcleos')}, ${d.logical} linhas de execução${full && d.features.isNotEmpty ? ', ${d.features}' : ''}.'),
      row(Icons.memory, '${d.ramGb} GB de memória', full ? '${gb(d.ramFreeMb)} livres ao abrir o aplicativo.' : ''),
      row(Icons.storage, '${gb(d.freeMb)} livres no disco', full ? '${d.system}.' : ''),
    ]);
  }
}

/// Primeira abertura: o aplicativo olha o computador, escolhe os modelos e baixa.
class SetupScreen extends ConsumerStatefulWidget {
  const SetupScreen({super.key});
  @override
  ConsumerState<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends ConsumerState<SetupScreen> {
  var _withText = true, _withCast = true;
  AiModel? _video;
  void _enter() => ref.read(settingsProvider.notifier).set('ready', '1');

  @override
  void initState() {
    super.initState();
    ref.read(studioProvider.notifier).refreshGpus();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(settingsProvider);
    final w = ref.watch(studioProvider), studio = ref.read(studioProvider.notifier), d = studio.device, muted = TextStyle(color: context.colors.onSurfaceVariant, height: 1.45, fontSize: 15);
    final video = _video ?? d.best(ModelKind.video), text = d.best(ModelKind.text), image = d.best(ModelKind.image), voice = d.best(ModelKind.voice), chosen = [?video, if (_withCast || video?.joint == true) ...[?image, ?voice], if (_withText) ?text], need = studio.downloader.missing(chosen.expand((m) => m.files)), space = need / 1048576 + 2000 <= d.freeMb;
    Widget row(IconData icon, AiModel m, String use) => Padding(padding: const EdgeInsets.symmetric(vertical: 7), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Icon(icon, color: context.colors.primary), const SizedBox(width: 14), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(use, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)), Text('${m.name}, ${formatBytes(m.size)}', style: muted)]))]));
    final left = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Logo(size: 76), const SizedBox(height: 24), Text('Vídeos e séries com IA,\ndentro do seu computador', style: display(context, 32)), const SizedBox(height: 12),
      Text('Sem conta, sem assinatura e sem internet depois do download. Nada do que você escreve sai daqui.', style: muted), const SizedBox(height: 26),
      if (video != null) ...[
        Text('O que escolhi para ele', style: display(context, 18)), const SizedBox(height: 4),
        row(Icons.movie_creation_outlined, video, 'Filma as cenas'),
        if (d.choices.length > 1) Padding(padding: const EdgeInsets.only(left: 38, bottom: 6), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Choice<String>(key: const Key('escolher_video'), label: 'Modelo', value: video.id, options: {for (final m in d.choices) m.id: m.name}, details: {for (final m in d.choices) m.id: studio.slowNote(m)}, onChanged: w.downloading ? null : (v) => setState(() => _video = modelById(v))), const SizedBox(height: 6),
          Text('${studio.slowNote(video)}${video.joint ? ' A boca acompanha a fala.' : ''}', style: muted),
        ])),
        if (image != null && voice != null) ...[
          if (_withCast || video.joint) ...[row(Icons.face_outlined, image, 'Cria os rostos e a imagem de cada plano'), row(Icons.record_voice_over_outlined, voice, 'Cria as vozes dos personagens')],
          SwitchListTile(key: const Key('com_elenco'), contentPadding: EdgeInsets.zero, title: const Text('Personagens com rosto e voz'), subtitle: const Text('Para séries e vídeos com falas'), value: _withCast || video.joint, onChanged: w.downloading || video.joint ? null : (v) => setState(() => _withCast = v)),
        ],
        if (text != null) ...[if (_withText) row(Icons.edit_outlined, text, 'Escreve ideias e roteiros'), SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Criar ideias e roteiros com IA'), subtitle: const Text('Desligue se você só vai usar prompts prontos'), value: _withText, onChanged: w.downloading ? null : (v) => setState(() => _withText = v))],
      ],
    ]);
    final right = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Panel(key: const Key('computador'), padding: const EdgeInsets.fromLTRB(20, 16, 20, 16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('Seu computador', style: display(context, 18)), const SizedBox(height: 6), const ComputerFacts()])), const SizedBox(height: 14),
      if (video == null) Text('Este computador não tem memória suficiente para os modelos de vídeo. É preciso ter pelo menos 8 GB.', style: muted)
      else Text(d.gpu != null ? 'Vou usar a placa de vídeo. Antes do primeiro vídeo, confiro se ela cria as imagens certas.' : studio.gpus == null ? 'Procurando a melhor forma de calcular...' : 'Vou usar o processador. A qualidade é a mesma de uma placa de vídeo, mas demora muito mais. O trabalho pode ser interrompido e continuado.', style: muted),
      if (!space && !w.downloading && need > 0) Padding(padding: const EdgeInsets.only(top: 12), child: Text('Falta espaço: são necessários ${formatBytes(need + 2000 * 1048576)} livres.', style: TextStyle(color: context.colors.error))),
      const SizedBox(height: 16), if (w.downloading || studio.unfinished.isNotEmpty) const Padding(padding: EdgeInsets.only(bottom: 12), child: DownloadCard()),
      if (video != null && !w.downloading && need > 0 && studio.unfinished.isEmpty) FilledButton(key: const Key('baixar'), onPressed: space ? () async {
        if (!await acceptTerms(context, ref, chosen)) return;
        if (_video != null) await ref.read(settingsProvider.notifier).set('model_video', _video!.id);
        await studio.download(chosen);
      } : null, child: Text('Baixar (${formatBytes(need)})')),
      if (w.downloading || (video != null && need == 0)) FilledButton(key: const Key('entrar'), onPressed: _enter, child: Text(need == 0 ? 'Começar' : 'Entrar enquanto baixa')),
      if (!w.downloading && need > 0 || video == null) TextButton(key: const Key('depois'), onPressed: _enter, child: const Text('Agora não')),
    ]);
    return Scaffold(body: Center(child: SingleChildScrollView(padding: const EdgeInsets.all(40), child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 1000), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: left), const SizedBox(width: 56), SizedBox(width: 420, child: right)])))));
  }
}

class ModelsView extends ConsumerWidget {
  const ModelsView({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(settingsProvider);
    final w = ref.watch(studioProvider), studio = ref.read(studioProvider.notifier), d = studio.device, muted = TextStyle(color: context.colors.onSurfaceVariant, height: 1.4);
    return PageFrame(title: 'Modelos de IA', about: d.gpu != null ? 'Recomendação para ${d.gpu!.name}, com ${formatBytes(d.gpu!.vramMb * 1048576)}, e ${d.ramGb} GB de memória.' : 'Recomendação para ${d.cpu}, com ${d.ramGb} GB de memória.', children: [
      if (ref.read(bootProvider).modelsAway.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text('A pasta dos modelos não foi encontrada: ${ref.read(bootProvider).modelsAway}. Ligue o disco e abra o Claquete de novo, ou baixe os modelos outra vez.', style: TextStyle(color: context.colors.error, height: 1.4))),
      const DownloadCard(canDiscard: true),
      for (final kind in ModelKind.values) ...[
        Padding(padding: const EdgeInsets.only(top: 14, bottom: 2), child: Text(kind.label, style: display(context, 20))),
        Padding(padding: const EdgeInsets.only(bottom: 10), child: Text('${kind.about}.', style: muted)),
        for (final m in aiModels.where((m) => m.kind == kind)) Padding(padding: const EdgeInsets.only(bottom: 12), child: Builder(builder: (context) {
          final slow = kind == ModelKind.video ? studio.slowNote(m) : null, fit = d.fit(m), ready = studio.downloader.ready(m), using = studio.active(kind)?.id == m.id, best = d.best(kind)?.id == m.id, need = studio.downloader.missing(m.files);
          return Panel(key: Key('modelo_${m.id}'), padding: const EdgeInsets.fromLTRB(18, 14, 12, 8), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [Expanded(child: Text(m.name, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16))), Padding(padding: const EdgeInsets.only(right: 6), child: using ? Text('Em uso', style: TextStyle(color: context.colors.onPrimaryContainer, fontWeight: FontWeight.w600)) : best ? Text('Recomendado', style: TextStyle(color: context.colors.secondary, fontWeight: FontWeight.w600)) : null)]), const SizedBox(height: 4),
            Text(m.about, style: const TextStyle(height: 1.4)), const SizedBox(height: 6),
            Row(children: [Icon(switch (fit) { Fit.good => Icons.check_circle_outline, Fit.tight => Icons.info_outline, Fit.no => Icons.block }, size: 18, color: fit == Fit.good ? context.colors.secondary : fit == Fit.no ? context.colors.error : context.colors.onSurfaceVariant), const SizedBox(width: 6), Expanded(child: Text('${fitText(fit, m, d)}.${slow == null || fit == Fit.no ? '' : ' $slow'}', style: muted))]), const SizedBox(height: 4),
            Wrap(spacing: 8, children: [
              if (!ready && !w.queue.contains(m.id)) TextButton.icon(icon: const Icon(Icons.download, size: 20), label: Text('Baixar ${formatBytes(need)}'), onPressed: fit == Fit.no ? null : () async {
                if (await acceptTerms(context, ref, [m])) await studio.download([m]);
              }),
              if (w.queue.contains(m.id)) const TextButton(onPressed: null, child: Text('Na fila de download')),
              if (ready && !using) TextButton(onPressed: () => ref.read(settingsProvider.notifier).set('model_${kind.name}', m.id), child: const Text('Usar este')),
              if (ready) TextButton(onPressed: w.locked ? null : () async {
                if (await confirm(context, title: 'Apagar modelo?', text: 'Para usar ${m.name} de novo, será preciso baixar outra vez.', action: 'Apagar', danger: true)) await studio.deleteModel(m);
              }, child: const Text('Apagar')),
            ]),
          ]));
        })),
      ],
    ]);
  }
}

/// Mostra as condições dos modelos que têm licença própria. Devolve falso se a pessoa não aceitar.
Future<bool> acceptTerms(BuildContext context, WidgetRef ref, List<AiModel> models) async {
  for (final m in models.where((m) => m.terms.isNotEmpty)) {
    if (ref.read(settingsProvider)['terms_${m.id}'] == '1') continue;
    if (!context.mounted || !await confirm(context, title: 'Antes de baixar o ${m.name}', text: m.terms, action: 'Li e aceito')) return false;
    await ref.read(settingsProvider.notifier).set('terms_${m.id}', '1');
  }
  return true;
}
