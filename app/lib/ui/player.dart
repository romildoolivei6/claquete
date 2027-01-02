import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../core/util.dart';
import '../data/models.dart';
import '../data/state.dart';
import 'widgets.dart';

/// A capa do vídeo, que vira o player quando a pessoa aperta tocar.
class VideoBox extends ConsumerStatefulWidget {
  const VideoBox(this.v, {super.key, this.autoplay = false});
  final Film v;
  final bool autoplay;

  /// O player aberto por último, para os testes acompanharem.
  static Player? current;
  @override
  ConsumerState<VideoBox> createState() => _VideoBoxState();
}

class _VideoBoxState extends ConsumerState<VideoBox> {
  Player? _player;
  VideoController? _view;
  double? _drag;
  final _subs = <StreamSubscription<void>>[];

  @override
  void initState() {
    super.initState();
    if (widget.autoplay) _open();
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    if (VideoBox.current == _player) VideoBox.current = null;
    _player?.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    VideoBox.current?.pause();
    final p = _player = VideoBox.current = Player(configuration: const PlayerConfiguration(title: 'Claquete'));
    _view = VideoController(p);
    _subs.addAll([p.stream.playing.listen((_) => _refresh()), p.stream.position.listen((_) => _refresh()), p.stream.duration.listen((_) => _refresh())]);
    await p.setPlaylistMode(PlaylistMode.single);
    await p.open(Media(Uri.file(ref.read(bootProvider).paths.video(widget.v.id)).toString()));
    _refresh();
    // Os controles aparecem embaixo da imagem: rola a conversa para eles caberem.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && Scrollable.maybeOf(context) != null) Scrollable.ensureVisible(context, alignment: 0.5, duration: const Duration(milliseconds: 250));
    });
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  void _toggle() {
    final p = _player;
    if (p == null) {
      _open();
      return;
    }
    if (!p.state.playing && VideoBox.current != p) {
      VideoBox.current?.pause();
      VideoBox.current = p;
    }
    p.playOrPause();
  }

  @override
  Widget build(BuildContext context) {
    final v = widget.v, p = _player, paths = ref.watch(bootProvider).paths, playing = p?.state.playing ?? false, total = v.durationMs, at = _drag ?? (p == null || total == 0 ? 0.0 : (p.state.position.inMilliseconds / total).clamp(0.0, 1.0));
    const white = Colors.white;
    return ClipRRect(borderRadius: BorderRadius.circular(10), child: ColoredBox(color: Colors.black, child: Column(mainAxisSize: MainAxisSize.min, children: [
      Flexible(child: AspectRatio(aspectRatio: v.width == 0 ? 16 / 9 : v.width / v.height, child: GestureDetector(onTap: _toggle, child: Stack(fit: StackFit.expand, children: [
        if (_view != null) Video(controller: _view!, controls: null, fill: Colors.black)
        else Image.file(File(paths.cover(v.id)), fit: BoxFit.cover, gaplessPlayback: true, excludeFromSemantics: true, errorBuilder: (_, _, _) => const ColoredBox(color: Color(0xFF20262B))),
        if (!playing) Center(child: IconButton.filled(key: const Key('tocar'), tooltip: 'Tocar', iconSize: 34, style: IconButton.styleFrom(backgroundColor: const Color(0xFFFFC23C), foregroundColor: const Color(0xFF1D1503)), constraints: const BoxConstraints.tightFor(width: 64, height: 64), onPressed: _toggle, icon: const Icon(Icons.play_arrow_rounded))),
      ])))),
      if (p != null) SizedBox(height: 44, child: Row(children: [
        IconButton(tooltip: playing ? 'Pausar' : 'Tocar', color: white, icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded), onPressed: _toggle),
        Expanded(child: SliderTheme(data: SliderTheme.of(context).copyWith(trackHeight: 3, activeTrackColor: const Color(0xFFFFC23C), thumbColor: const Color(0xFFFFC23C), inactiveTrackColor: Colors.white24, thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6)), child: Slider(value: at, semanticFormatterCallback: (x) => formatDuration((x * total).round()), onChanged: (x) => setState(() => _drag = x), onChangeEnd: (x) {
          p.seek(Duration(milliseconds: (x * total).round()));
          setState(() => _drag = null);
        }))),
        Text('${formatDuration((at * total).round())} / ${formatDuration(total)}', style: const TextStyle(color: white, fontSize: 13, fontFeatures: [FontFeature.tabularFigures()])),
        if (v.params.music.isNotEmpty || v.params.speaks) IconButton(tooltip: p.state.volume == 0 ? 'Ligar o som' : 'Sem som', color: white, iconSize: 20, icon: Icon(p.state.volume == 0 ? Icons.volume_off : Icons.volume_up), onPressed: () async {
          await p.setVolume(p.state.volume == 0 ? 100 : 0);
          _refresh();
        }),
        IconButton(tooltip: 'Ampliar', color: white, iconSize: 20, icon: const Icon(Icons.open_in_full), onPressed: () {
          p.pause();
          enlarge(context, v);
        }),
      ])),
    ])));
  }
}

/// O vídeo grande, por cima da janela.
Future<void> enlarge(BuildContext context, Film v) => showDialog<void>(context: context, barrierColor: Colors.black87, builder: (c) => Dialog(backgroundColor: Colors.transparent, elevation: 0, insetPadding: const EdgeInsets.all(28), child: Stack(children: [
      Center(child: VideoBox(v, autoplay: true)),
      Positioned(top: 0, right: 0, child: IconButton.filledTonal(tooltip: 'Fechar', icon: const Icon(Icons.close), onPressed: () => Navigator.pop(c))),
    ])));

/// Salva o vídeo e mostra onde ficou.
Widget savedText(String path) => Text('Salvo: $path', maxLines: 2, overflow: TextOverflow.ellipsis);

/// Miniatura parada, para listas e para o calendário.
class Poster extends ConsumerWidget {
  const Poster(this.v, {super.key, this.width = 96});
  final Film v;
  final double width;
  @override
  Widget build(BuildContext context, WidgetRef ref) => ClipRRect(borderRadius: BorderRadius.circular(6), child: SizedBox(width: width, height: width * 9 / 16, child: ColoredBox(color: Colors.black, child: Image.file(File(ref.watch(bootProvider).paths.cover(v.id)), fit: v.width >= v.height * 1.5 ? BoxFit.cover : BoxFit.contain, excludeFromSemantics: true, cacheWidth: (width * MediaQuery.devicePixelRatioOf(context) * 1.8).round(), errorBuilder: (_, _, _) => ColoredBox(color: context.colors.surfaceContainerHighest, child: const Icon(Icons.movie_outlined))))));
}
