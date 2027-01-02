import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../ai/engines.dart';
import 'theme.dart';

extension ContextTools on BuildContext {
  ColorScheme get colors => Theme.of(this).colorScheme;
  void toast(String text, {SnackBarAction? action}) => ScaffoldMessenger.of(this)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text), action: action, persist: false));
}

/// Executa e mostra o erro em linguagem comum. Devolve nulo se falhar.
Future<T?> guard<T>(BuildContext context, Future<T> Function() job) async {
  try {
    return await job();
  } catch (e) {
    if (context.mounted) {
      context.toast(switch (e) { AiError(:final message) => message, FileSystemException() => 'Não consegui gravar o arquivo. Verifique o espaço livre.', _ => 'Não deu certo. Tente de novo.' });
    }
    return null;
  }
}

/// A marca: uma claquete entreaberta, com o sinal de tocar no lugar da lousa.
class LogoPainter extends CustomPainter {
  const LogoPainter({required this.color, required this.accent});
  final Color color, accent;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide, body = Paint()..color = color, mark = Paint()..color = accent, yellow = Paint()..color = amber, stripe = Paint()..color = const Color(0xFF1D1503);
    void bar(double top, double angle) {
      canvas.save();
      canvas.translate(s * 0.08, s * (top + 0.16));
      canvas.rotate(angle);
      final r = RRect.fromRectAndRadius(Rect.fromLTWH(0, -s * 0.16, s * 0.84, s * 0.16), Radius.circular(s * 0.03));
      canvas.clipRRect(r);
      canvas.drawRRect(r, yellow);
      for (var i = 0; i < 4; i++) {
        final x = s * (0.05 + i * 0.235);
        canvas.drawPath(Path()..addPolygon([Offset(x + s * 0.08, -s * 0.16), Offset(x + s * 0.18, -s * 0.16), Offset(x + s * 0.10, 0), Offset(x, 0)], true), stripe);
      }
      canvas.restore();
    }

    bar(0.16, -0.24);
    bar(0.34, 0);
    canvas.drawRRect(RRect.fromRectAndCorners(Rect.fromLTWH(s * 0.08, s * 0.52, s * 0.84, s * 0.40), bottomLeft: Radius.circular(s * 0.07), bottomRight: Radius.circular(s * 0.07)), body);
    canvas.drawPath(Path()..addPolygon([Offset(s * 0.43, s * 0.60), Offset(s * 0.62, s * 0.72), Offset(s * 0.43, s * 0.84)], true), mark);
  }

  @override
  bool shouldRepaint(LogoPainter old) => old.accent != accent || old.color != color;
}

/// A faixa listrada da plaquinha, no alto dos cartões de roteiro.
class Stripes extends StatelessWidget {
  const Stripes({super.key, this.height = 10});
  final double height;
  @override
  Widget build(BuildContext context) => SizedBox(height: height, width: double.infinity, child: CustomPaint(painter: _StripesPainter(Theme.of(context).brightness == Brightness.dark ? const Color(0xFF2B3238) : const Color(0xFF22282C))));
}

class _StripesPainter extends CustomPainter {
  const _StripesPainter(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, Paint()..color = amber);
    final w = size.height * 1.7;
    for (var x = -w; x < size.width + w; x += w * 2) {
      canvas.drawPath(Path()..addPolygon([Offset(x + size.height, 0), Offset(x + size.height + w, 0), Offset(x + w, size.height), Offset(x, size.height)], true), Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(_StripesPainter old) => old.color != color;
}

class Logo extends StatelessWidget {
  const Logo({super.key, this.size = 40});
  final double size;
  @override
  Widget build(BuildContext context) => Semantics(label: 'Claquete', image: true, child: CustomPaint(size: Size.square(size), painter: LogoPainter(color: Theme.of(context).brightness == Brightness.dark ? const Color(0xFFF2F4F5) : const Color(0xFF22282C), accent: Theme.of(context).brightness == Brightness.dark ? const Color(0xFF0E1114) : amber)));
}

class Panel extends StatelessWidget {
  const Panel({super.key, required this.child, this.onTap, this.onLongPress, this.padding = const EdgeInsets.all(16), this.color});
  final Widget child;
  final VoidCallback? onTap, onLongPress;
  final EdgeInsets padding;
  final Color? color;
  @override
  Widget build(BuildContext context) => Material(
        color: color ?? context.colors.surfaceContainer, clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: context.colors.outlineVariant)),
        child: InkWell(onTap: onTap, onLongPress: onLongPress, child: Padding(padding: padding, child: child)),
      );
}

Future<bool> confirm(BuildContext context, {required String title, required String text, required String action, bool danger = false}) async =>
    await showDialog<bool>(context: context, builder: (c) => AlertDialog(title: Text(title), content: Text(text, style: const TextStyle(height: 1.45)), actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Voltar')),
          FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(64, 48), backgroundColor: danger ? c.colors.error : null, foregroundColor: danger ? c.colors.onError : null),
              onPressed: () => Navigator.pop(c, true), child: Text(action)),
        ])) ?? false;

Future<String?> askText(BuildContext context, {required String title, String initial = '', String? hint, String action = 'Salvar', int maxLength = 100, bool multiline = false}) =>
    showDialog<String>(context: context, builder: (_) => _TextDialog(title: title, initial: initial, hint: hint, action: action, maxLength: maxLength, multiline: multiline));

class _TextDialog extends StatefulWidget {
  const _TextDialog({required this.title, required this.initial, this.hint, required this.action, required this.maxLength, required this.multiline});
  final String title, initial, action;
  final String? hint;
  final int maxLength;
  final bool multiline;
  @override
  State<_TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<_TextDialog> {
  late final _c = TextEditingController(text: widget.initial)..selection = TextSelection(baseOffset: 0, extentOffset: widget.initial.length);
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _ok() {
    if (_c.text.trim().isNotEmpty) Navigator.pop(context, _c.text.trim());
  }

  @override
  Widget build(BuildContext context) => AlertDialog(title: Text(widget.title), content: SizedBox(width: 400, child: TextField(controller: _c, autofocus: true, maxLength: widget.maxLength, minLines: widget.multiline ? 3 : 1,
          maxLines: widget.multiline ? 6 : 1, textCapitalization: TextCapitalization.sentences, decoration: InputDecoration(hintText: widget.hint, counterText: ''), onSubmitted: (_) => _ok())), actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Voltar')),
        FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(64, 48)), onPressed: _ok, child: Text(widget.action)),
      ]);
}

/// Página com título e largura confortável de leitura.
class PageFrame extends StatelessWidget {
  const PageFrame({super.key, required this.title, required this.children, this.about, this.width = 860});
  final String title;
  final String? about;
  final List<Widget> children;
  final double width;
  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.fromLTRB(32, 26, 32, 36), children: [Center(child: ConstrainedBox(constraints: BoxConstraints(maxWidth: width), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(title, style: display(context, 27)), if (about != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(about!, style: TextStyle(color: context.colors.onSurfaceVariant, height: 1.45, fontSize: 15))), const SizedBox(height: 20), ...children,
      ])))]);
}

/// Um ajuste em forma de etiqueta, que abre a lista de opções ali mesmo.
class Choice<T> extends StatelessWidget {
  const Choice({super.key, required this.label, required this.value, required this.options, required this.onChanged, this.details = const {}});
  final String label;
  final T value;
  final Map<T, String> options;
  final Map<T, String> details;
  final ValueChanged<T>? onChanged;
  @override
  Widget build(BuildContext context) => PopupMenuButton<(T,)>(
        enabled: onChanged != null, tooltip: 'Mudar: ${label.toLowerCase()}', position: PopupMenuPosition.under, color: context.colors.surfaceContainerHigh, constraints: const BoxConstraints(minWidth: 220, maxWidth: 360),
        onSelected: (v) => onChanged!(v.$1),
        itemBuilder: (_) => [for (final o in options.entries) PopupMenuItem(value: (o.key,), child: Row(children: [
              Expanded(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [Text(o.value), if (details[o.key] != null) Text(details[o.key]!, style: TextStyle(fontSize: 13, color: context.colors.onSurfaceVariant))])),
              if (o.key == value) Icon(Icons.check, size: 18, color: context.colors.primary),
            ]))],
        child: Container(padding: const EdgeInsets.fromLTRB(12, 8, 6, 8), decoration: BoxDecoration(borderRadius: BorderRadius.circular(8), border: Border.all(color: context.colors.outline)), child: Row(mainAxisSize: MainAxisSize.min, children: [
          Text('$label: ', style: TextStyle(color: context.colors.onSurfaceVariant, fontSize: 14)),
          Flexible(child: Text(options[value] ?? '$value', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14))), Icon(Icons.arrow_drop_down, size: 20, color: context.colors.onSurfaceVariant),
        ])),
      );
}

/// Arquivo escolhido pela pessoa: foto ou música.
class FileChoice extends StatelessWidget {
  const FileChoice({super.key, required this.icon, required this.empty, required this.path, required this.onPick, required this.onClear});
  final IconData icon;
  final String empty, path;
  final VoidCallback onPick, onClear;
  @override
  Widget build(BuildContext context) => InkWell(borderRadius: BorderRadius.circular(8), onTap: onPick, child: Container(padding: EdgeInsets.fromLTRB(10, 8, path.isEmpty ? 12 : 4, 8), decoration: BoxDecoration(borderRadius: BorderRadius.circular(8), border: Border.all(color: context.colors.outline)), child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 18, color: path.isEmpty ? context.colors.onSurfaceVariant : context.colors.primary), const SizedBox(width: 8),
        ConstrainedBox(constraints: const BoxConstraints(maxWidth: 190), child: Text(path.isEmpty ? empty : path.split(RegExp(r'[\\/]')).last, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, fontWeight: path.isEmpty ? FontWeight.w500 : FontWeight.w600))),
        if (path.isNotEmpty) IconButton(tooltip: 'Tirar', iconSize: 16, constraints: const BoxConstraints.tightFor(width: 26, height: 22), padding: EdgeInsets.zero, icon: const Icon(Icons.close), onPressed: onClear),
      ])));
}

/// "8 min", "1 h 20 min".
String about(int seconds) {
  final m = (seconds / 60).ceil();
  return m < 1 ? '1 min' : m < 60 ? '$m min' : '${m ~/ 60} h${m % 60 == 0 ? '' : ' ${m % 60} min'}';
}

/// O mesmo para trabalhos que passam de um dia: "cerca de 2 dias e 5 h".
String longTime(int seconds) {
  if (seconds < 36 * 3600) return about(seconds);
  final h = (seconds / 3600).round(), d = h ~/ 24, rest = h % 24;
  return '$d ${d == 1 ? 'dia' : 'dias'}${rest == 0 ? '' : ' e $rest h'}';
}
