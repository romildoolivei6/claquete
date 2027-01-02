import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../ai/engines.dart';
import '../ai/models.dart';
import '../core/util.dart';
import '../data/state.dart';
import '../services/log.dart';
import '../services/native.dart';
import 'models_ui.dart';
import 'theme.dart';
import 'widgets.dart';

class SettingsView extends ConsumerStatefulWidget {
  const SettingsView({super.key});
  @override
  ConsumerState<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends ConsumerState<SettingsView> {
  String? _moving;
  bool? _startup;
  late final Future<String> _downloads = Native.downloads();

  @override
  void initState() {
    super.initState();
    Native.startup().then((v) => mounted ? setState(() => _startup = v) : null, onError: (_) {});
  }

  Future<void> _moveModels(Studio studio) async {
    final w = ref.read(studioProvider);
    if (w.locked || w.downloading) return context.toast('Espere o trabalho atual terminar.');
    final to = await Native.pickFolder('Pasta para os modelos de IA');
    if (to == null || !mounted) return;
    setState(() => _moving = 'Movendo os modelos...');
    await guard(context, () => studio.moveModels(to, onFile: (n) => mounted ? setState(() => _moving = 'Movendo $n...') : null));
    if (mounted) setState(() => _moving = null);
  }

  Future<void> _copyReport(Studio studio) async {
    final b = ref.read(bootProvider), d = studio.device, s = ref.read(settingsProvider);
    await Clipboard.setData(ClipboardData(text: [
      'Claquete ${b.version}', d.system, 'Processador: ${d.cpu}, ${d.cores} núcleos, ${d.logical} linhas, ${d.features}; ${d.threads} em uso', 'Memória: ${d.ramMb} MB, ${d.ramFreeMb} MB livres; disco: ${d.freeMb} MB livres',
      'Placas no Windows: ${d.cards.map((c) => '${c.name} ${c.vramMb} MB driver ${c.driver}').join('; ')}', 'Placas no motor: ${(studio.gpus ?? const <Gpu>[]).map((g) => '${g.id} ${g.name} ${g.vramMb} MB').join('; ')}', 'Em uso: ${d.gpu?.name ?? 'processador'} (${s['processing'] ?? 'auto'})',
      'Teste: ${s['tested'] ?? 'nenhum'}; com falha: ${studio.broken.join(', ')}; modo rápido: ${[for (final g in studio.gpus ?? const <Gpu>[]) if (s['fast_${g.id}'] == '1') g.id].join(', ')}', 'Velocidades: ${[for (final k in s.keys) if (k.startsWith('speed_')) '$k=${s[k]}'].join(', ')}',
      'Modelos: ${[for (final k in ModelKind.values) studio.active(k)?.name ?? '-'].join(', ')}', if (lastLog.isNotEmpty) '\nÚltimo erro do motor:\n$lastLog', '\nRegistro:\n${Log.tail(3000)}',
    ].join('\n')));
    if (mounted) context.toast('Diagnóstico copiado. Ele não inclui suas ideias nem conversas.');
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(settingsProvider), save = ref.read(settingsProvider.notifier), w = ref.watch(studioProvider), studio = ref.read(studioProvider.notifier), d = studio.device, gpus = studio.gpus, times = studio.tested, muted = TextStyle(color: context.colors.onSurfaceVariant, height: 1.45);
    final mode = s['processing'] ?? 'auto', cores = max(ref.read(bootProvider).device.logical, 2);
    Widget part(String title, List<Widget> children) => Padding(padding: const EdgeInsets.only(bottom: 26), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(title, style: display(context, 20)), const SizedBox(height: 10), Panel(padding: const EdgeInsets.fromLTRB(20, 12, 20, 14), child: SizedBox(width: double.infinity, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children)))]));
    Widget option(String value, String title, String text) => RadioListTile<String>(key: Key('usar_$value'), contentPadding: EdgeInsets.zero, value: value, title: Text(title), subtitle: Text(text));
    String measured(String id) {
      final cpu = times['CPU'], mine = times[id];
      if (cpu == null || mine == null || id == 'CPU') return '';
      final r = cpu / mine;
      return r >= 1.15 ? ' No teste, foi ${r.toStringAsFixed(r < 10 ? 1 : 0).replaceAll('.', ',')} vezes mais rápida que o processador.' : ' No teste, não foi mais rápida que o processador.';
    }

    Widget folder(String title, String path, List<Widget> actions) => Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Row(children: [Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(title, style: const TextStyle(fontWeight: FontWeight.w600)), SelectableText(path, style: muted)])), ...actions]));
    Widget toggle(String key, String title, String text, bool on, ValueChanged<bool>? change) => SwitchListTile(key: Key(key), contentPadding: EdgeInsets.zero, title: Text(title), subtitle: Text(text), value: on, onChanged: change);
    return PageFrame(key: const Key('configuracoes'), title: 'Configurações', children: [
      part('Seu computador', const [ComputerFacts(full: true)]),
      part('Onde calcular', [
        RadioGroup<String>(groupValue: mode, onChanged: (v) => w.locked ? context.toast('Espere a criação atual terminar.') : save.set('processing', v!), child: Column(children: [
          option('auto', 'Automático', d.gpu != null && mode == 'auto' ? 'Usando ${d.gpu!.name}.' : mode == 'auto' ? 'Usando o processador.' : 'O aplicativo escolhe o mais rápido.'),
          for (final g in gpus ?? const <Gpu>[]) option(g.id, g.name, '${formatBytes(g.vramMb * 1048576)}${g.integrated ? ', divididos com o computador' : ' de memória de vídeo'}.${studio.broken.contains(g.id) ? ' No teste, a imagem saiu errada ou ela falhou: não recomendo.' : measured(g.id)}'),
          option('cpu', 'Processador', '${d.cpu.isEmpty ? 'Funciona em qualquer computador' : d.cpu}.'),
        ])),
        if (gpus == null) Text('Procurando placas de vídeo...', style: muted) else if (gpus.isEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text('Nenhuma placa de vídeo compatível com Vulkan respondeu. Se este computador tem uma, atualize o driver dela.', style: muted)),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(child: Text('Linhas do processador em uso: ${d.threads} de $cores', style: const TextStyle(fontWeight: FontWeight.w600))),
          SizedBox(width: 280, child: Slider(key: const Key('nucleos'), min: 1, max: cores.toDouble(), divisions: cores - 1, value: d.threads.clamp(1, cores).toDouble(), onChanged: (v) => save.set('threads', '${v.round()}'))),
        ]), const SizedBox(height: 8),
        if (w.testing != null) ...[
          Text('Testando: ${w.testing}', style: const TextStyle(fontWeight: FontWeight.w600)), const SizedBox(height: 8),
          Row(children: [Expanded(child: LinearProgressIndicator(value: w.progress.fraction == 0 ? null : w.progress.fraction, minHeight: 6, borderRadius: BorderRadius.circular(4))), const SizedBox(width: 12), TextButton(onPressed: studio.cancelGeneration, child: const Text('Parar'))]),
        ] else if ((gpus ?? const []).isNotEmpty) Row(children: [
          OutlinedButton.icon(key: const Key('testar'), icon: const Icon(Icons.speed), label: const Text('Testar a placa'), onPressed: w.locked ? null : () => guard(context, studio.testCards)), const SizedBox(width: 14),
          Expanded(child: Text('Cria a mesma cena curta no processador e na placa, compara os quadros, com as cores, e escolhe o mais rápido. Leva alguns minutos.', style: muted)),
        ]),
      ]),
      part('Criação', [
        toggle('continuar_sozinho', 'Continuar sozinho depois de reiniciar', 'Se o computador desligar no meio de um vídeo, a criação segue de onde parou ao abrir o Claquete.', s['auto_resume'] != '0', (v) => save.set('auto_resume', v ? '1' : '0')),
      ]),
      part('Calendário', [
        toggle('abrir_com_windows', 'Abrir junto com o Windows', 'O Claquete fica ao lado do relógio, sem abrir a janela.', _startup ?? false, _startup == null ? null : (v) async {
          final now = await Native.startup(v);
          if (mounted) setState(() => _startup = now);
        }),
        toggle('segundo_plano', 'Continuar ao fechar a janela', 'Quando há vídeos marcados. Para sair de vez, clique com o botão direito no ícone ao lado do relógio.', s['background'] != '0', (v) async {
          await save.set('background', v ? '1' : '0');
          await studio.tick();
        }),
        toggle('salvar_sozinho', 'Salvar os vídeos do calendário na pasta', 'Uma cópia vai para a pasta de vídeos salvos.', s['auto_save'] != '0', (v) => save.set('auto_save', v ? '1' : '0')),
      ]),
      part('Modelos de IA', [
        for (final k in ModelKind.values) Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Row(children: [SizedBox(width: 150, child: Text(k.label, style: const TextStyle(fontWeight: FontWeight.w600))), Expanded(child: Text(studio.active(k)?.name ?? 'Nenhum baixado', style: muted))])), const SizedBox(height: 8),
        OutlinedButton(onPressed: () => ref.read(sectionProvider.notifier).open(Section.models), child: const Text('Ver todos os modelos')),
      ]),
      part('Pastas', [
        FutureBuilder(future: _downloads, builder: (_, x) => folder('Vídeos salvos', s['save_dir'] ?? x.data ?? 'Downloads', [
              TextButton(onPressed: () async {
                final to = await Native.pickFolder('Pasta para salvar os vídeos');
                if (to != null) await save.set('save_dir', to);
              }, child: const Text('Mudar')),
              TextButton(onPressed: () async => guard(context, () async => Native.openFolder(await studio.saveFolder)), child: const Text('Abrir')),
            ])),
        Divider(color: context.colors.outlineVariant),
        folder('Modelos de IA', studio.downloader.dir.path, [TextButton(onPressed: _moving != null ? null : () => _moveModels(studio), child: const Text('Mudar')), TextButton(onPressed: () => Native.openFolder(studio.downloader.dir.path), child: const Text('Abrir'))]),
        Text(_moving ?? 'Os modelos ocupam vários GB. Ao mudar de pasta, os arquivos vão junto.', style: muted),
      ]),
      part('Aparência', [
        SegmentedButton<String>(key: const Key('tema'), showSelectedIcon: false, segments: const [ButtonSegment(value: 'system', label: Text('Automático')), ButtonSegment(value: 'light', label: Text('Claro')), ButtonSegment(value: 'dark', label: Text('Escuro'))], selected: {s['theme'] ?? 'system'}, onSelectionChanged: (v) => save.set('theme', v.first)), const SizedBox(height: 14),
        Row(children: [
          Expanded(child: Text('Tamanho das letras: ${((double.tryParse(s['zoom'] ?? '') ?? 1) * 100).round()}%', style: const TextStyle(fontWeight: FontWeight.w600))),
          SizedBox(width: 280, child: Slider(min: 0.9, max: 1.4, divisions: 5, value: double.tryParse(s['zoom'] ?? '') ?? 1, onChanged: (v) => save.set('zoom', v.toStringAsFixed(1)))),
        ]),
      ]),
      part('Atalhos do teclado', [
        for (final (k, t) in const [('Enter', 'Enviar a mensagem'), ('Shift + Enter', 'Pular linha'), ('Ctrl + Enter', 'Gerar o vídeo da conversa'), ('Ctrl + N', 'Novo vídeo'), ('Ctrl + 1 a 5', 'Conversa, Séries, Calendário, Meus vídeos e Modelos'), ('Ctrl + ,', 'Configurações'), ('Ctrl + clique', 'Marcar vários dias no calendário')])
          Padding(padding: const EdgeInsets.symmetric(vertical: 5), child: Row(children: [SizedBox(width: 150, child: Text(k, style: const TextStyle(fontWeight: FontWeight.w600))), Expanded(child: Text(t))])),
      ]),
      part('Ajuda', [
        for (final (q, a) in _help) Theme(data: Theme.of(context).copyWith(dividerColor: Colors.transparent), child: ExpansionTile(tilePadding: EdgeInsets.zero, childrenPadding: const EdgeInsets.only(bottom: 12), expandedCrossAxisAlignment: CrossAxisAlignment.start, expandedAlignment: Alignment.centerLeft, title: Text(q, style: const TextStyle(fontWeight: FontWeight.w600)), children: [Text(a, style: muted)])),
      ]),
      part('Sobre', [
        Text('Claquete ${ref.read(bootProvider).version}', style: const TextStyle(fontWeight: FontWeight.w600)), const SizedBox(height: 4),
        Text('Os vídeos são criados por inteligência artificial neste computador. Ao publicar, diga que a imagem e as vozes são geradas por IA. O MiniMax H3, quando usado, tem licença própria e exige esse aviso.', style: muted), const SizedBox(height: 10),
        const Text('Privacidade', style: TextStyle(fontWeight: FontWeight.w600)), const SizedBox(height: 2),
        Text('O Claquete não tem conta, anúncio nem rastreamento. Ideias, roteiros e vídeos ficam só neste computador. A internet é usada apenas para baixar os modelos, do site Hugging Face.', style: muted), const SizedBox(height: 10),
        const Text('Direitos', style: TextStyle(fontWeight: FontWeight.w600)), const SizedBox(height: 2),
        Text('Use fotos, músicas e vozes suas ou com autorização. Não crie vídeos que enganem sobre pessoas reais, nem imite a voz de alguém sem permissão. O resultado pode, por acaso, lembrar obras existentes: assista antes de publicar. O aplicativo não cobra nem limita o uso dos vídeos.', style: muted), const SizedBox(height: 12),
        Wrap(spacing: 8, children: [
          OutlinedButton.icon(key: const Key('diagnostico'), icon: const Icon(Icons.copy, size: 18), label: const Text('Copiar o diagnóstico'), onPressed: () => _copyReport(studio)),
          TextButton(onPressed: () => showLicensePage(context: context, applicationName: 'Claquete', applicationVersion: ref.read(bootProvider).version), child: const Text('Licenças')),
        ]),
      ]),
    ]);
  }
}

const _help = [
  ('Por que demora tanto?', 'Cada quadro é desenhado aqui, sem servidor. Uma placa de vídeo dedicada é dezenas de vezes mais rápida que o processador. Em um computador mais simples, a qualidade é a mesma e o tempo é maior: um episódio pode levar dias. Dá para fechar e continuar depois.'),
  ('Como fazer um episódio sem esperar tanto?', 'Antes de gerar, toque em ver as imagens e ouvir as vozes: o que você aprova ali é aproveitado na filmagem. Para testar a história, use a prévia rápida. E, se a imagem puder ficar parada com a câmera em movimento, escolha Imagem: Fotográfico.'),
  ('Como faço alguém falar?', 'No modo Criar a ideia, o roteirista escreve as falas. Se você já tem o roteiro, escreva o nome e dois-pontos antes da fala, como em "Helena (com medo): Tem alguém aí?". Para contar a história de fora da cena, use Narrador.'),
  ('A boca acompanha a fala?', 'Com o MiniMax H3, sim: ele cria a imagem e a voz juntas. Com os modelos Wan, a voz é gravada à parte e o movimento da boca é só parecido.'),
  ('Como manter o mesmo personagem na série toda?', 'Crie a série em Séries e elenco. O rosto e a voz de cada personagem ficam guardados e valem para todos os episódios. Para isso, baixe também o modelo de imagem.'),
  ('As cores piscam ou a imagem sai estranha', 'O Claquete confere cada cena e tenta de novo quando vê cores piscando, imagem preta ou parada. Se ainda sair assim, ele avisa: refaça a cena ou mude a descrição.'),
  ('Cancelei ou a luz caiu no meio', 'O que ficou pronto é guardado por 30 dias. Se o computador reiniciou, a criação continua sozinha ao abrir o Claquete. Se você cancelou, abra a conversa e toque em criar as que faltam.'),
  ('O calendário funciona com o computador desligado?', 'Não. Se o computador estiver desligado na hora, o vídeo mais recente é criado quando o Claquete abrir.'),
];
