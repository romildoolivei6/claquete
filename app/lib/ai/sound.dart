import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// Som em 16 bits, um canal: o formato das falas.
class Wav {
  const Wav(this.rate, this.samples);
  final int rate;
  final Int16List samples;
  double get seconds => samples.length / rate;

  /// Lê PCM de 16 ou 32 bits e ponto flutuante, e junta os canais em um só. Nulo se não for um WAV que dá para ler.
  static Wav? read(Uint8List b) {
    if (b.length < 44 || String.fromCharCodes(b, 0, 4) != 'RIFF') return null;
    final d = ByteData.sublistView(b);
    var at = 12, rate = 0, channels = 1, bits = 16, kind = 1;
    while (at + 8 <= b.length) {
      final id = String.fromCharCodes(b, at, at + 4), left = b.length - at - 8, size = min(d.getUint32(at + 4, Endian.little), left);
      if (id == 'fmt ') {
        kind = d.getUint16(at + 8, Endian.little);
        channels = d.getUint16(at + 10, Endian.little);
        rate = d.getUint32(at + 12, Endian.little);
        bits = d.getUint16(at + 22, Endian.little);
        if (kind == 0xFFFE && size >= 26) kind = d.getUint16(at + 32, Endian.little);
      } else if (id == 'data') {
        final width = bits ~/ 8, n = width == 0 || channels == 0 ? 0 : size ~/ (width * channels);
        if (rate == 0 || n == 0 || ![16, 32].contains(bits)) return null;
        final out = Int16List(n);
        for (var i = 0; i < n; i++) {
          var sum = 0.0;
          for (var c = 0; c < channels; c++) {
            final p = at + 8 + (i * channels + c) * width;
            sum += bits == 16 ? d.getInt16(p, Endian.little) / 32768 : kind == 3 ? d.getFloat32(p, Endian.little) : d.getInt32(p, Endian.little) / 2147483648;
          }
          out[i] = (sum / channels * 32767).round().clamp(-32768, 32767);
        }
        return Wav(rate, out);
      }
      at += 8 + size + size % 2;
    }
    return null;
  }

  Uint8List bytes() {
    final d = ByteData(44 + samples.length * 2);
    void text(int at, String s) {
      for (var i = 0; i < 4; i++) {
        d.setUint8(at + i, s.codeUnitAt(i));
      }
    }

    text(0, 'RIFF');
    d.setUint32(4, 36 + samples.length * 2, Endian.little);
    text(8, 'WAVE');
    text(12, 'fmt ');
    d.setUint32(16, 16, Endian.little);
    d.setUint16(20, 1, Endian.little);
    d.setUint16(22, 1, Endian.little);
    d.setUint32(24, rate, Endian.little);
    d.setUint32(28, rate * 2, Endian.little);
    d.setUint16(32, 2, Endian.little);
    d.setUint16(34, 16, Endian.little);
    text(36, 'data');
    d.setUint32(40, samples.length * 2, Endian.little);
    for (var i = 0; i < samples.length; i++) {
      d.setInt16(44 + i * 2, samples[i], Endian.little);
    }
    return d.buffer.asUint8List();
  }

  /// Tira o silêncio do começo e do fim e deixa as falas todas no mesmo volume.
  Wav cleaned({double level = 0.09}) {
    final step = rate ~/ 100, n = samples.length ~/ step;
    if (n < 5) return this;
    final loud = [for (var i = 0; i < n; i++) _rms(i * step, (i + 1) * step)], top = loud.reduce(max), floor = max(top * 0.03, 0.0015);
    final a = loud.indexWhere((v) => v > floor), b = loud.lastIndexWhere((v) => v > floor);
    if (a < 0) return this;
    // Uma folga pequena nas pontas: as consoantes do fim são baixas.
    final cut = Int16List.fromList(samples.sublist(max(0, (a - 4) * step), min(samples.length, (b + 14) * step)));
    final voiced = loud.where((v) => v > top * 0.15), mean = sqrt(voiced.fold(0.0, (s, v) => s + v * v) / voiced.length), peak = cut.fold(1, (m, v) => max(m, v.abs())) / 32768, gain = min(level / mean, 0.89 / peak), fade = min(rate ~/ 200, cut.length ~/ 2);
    for (var i = 0; i < cut.length; i++) {
      final edge = min(1.0, min(i, cut.length - 1 - i) / fade);
      cut[i] = (cut[i] * gain * edge).round().clamp(-32768, 32767);
    }
    return Wav(rate, cut);
  }

  double _rms(int a, int b) {
    var s = 0.0;
    for (var i = a; i < b; i++) {
      s += samples[i] * samples[i];
    }
    return sqrt(s / (b - a)) / 32768;
  }

  bool get silent => samples.isEmpty || _rms(0, samples.length) < 0.0008;
}

/// Uma fala no tempo da cena.
class Cue {
  const Cue(this.at, this.seconds, this.who, this.text);

  /// Quando começa e quanto dura, em segundos.
  final double at, seconds;
  final String who, text;
  double get end => at + seconds;
  Map<String, dynamic> toJson() => {'at': at, 'seconds': seconds, 'who': who, 'text': text};
  factory Cue.fromJson(Map<String, dynamic> j) => Cue((j['at'] as num).toDouble(), (j['seconds'] as num).toDouble(), j['who'] as String, j['text'] as String);
  Cue moved(double by) => Cue(at + by, seconds, who, text);
}

/// Respiração antes da primeira fala, entre duas pessoas e depois da última.
const leadIn = 0.45, turnGap = 0.35, leadOut = 0.6;

/// Coloca as falas uma depois da outra.
List<Cue> placeLines(List<(String who, String text, double seconds)> lines, {double start = leadIn}) {
  final out = <Cue>[];
  var at = start;
  for (final (who, text, seconds) in lines) {
    out.add(Cue(at, seconds, who, text));
    at += seconds + turnGap;
  }
  return out;
}

/// O som de uma cena inteira: as falas nos seus lugares e silêncio no resto.
Wav mixCues(List<(Cue, Wav)> cues, double seconds, {int rate = 24000}) {
  final out = Int16List((seconds * rate).round());
  for (final (c, w) in cues) {
    final start = (c.at * rate).round(), step = w.rate / rate, n = (w.samples.length / step).floor();
    for (var i = 0; i < n && start + i < out.length; i++) {
      final p = i * step, k = p.floor(), f = p - k, a = w.samples[k], b = k + 1 < w.samples.length ? w.samples[k + 1] : a;
      out[start + i] = (out[start + i] + a + (b - a) * f).round().clamp(-32768, 32767);
    }
  }
  return Wav(rate, out);
}

/// Junta os sons das cenas em um arquivo só, sem carregar tudo na memória. Todos em 48 kHz, estéreo, 16 bits.
Future<void> joinWavs(List<File> parts, List<int> frames, File to, {int perFrame = 2000}) async {
  // 48000 amostras por segundo a 24 quadros: 2000 amostras por quadro, sem sobra, para o som não fugir da imagem.
  final total = frames.fold(0, (a, b) => a + b) * perFrame * 4, head = ByteData(44), out = await to.open(mode: FileMode.write);
  void text(int at, String s) {
    for (var i = 0; i < 4; i++) {
      head.setUint8(at + i, s.codeUnitAt(i));
    }
  }

  text(0, 'RIFF');
  head.setUint32(4, 36 + total, Endian.little);
  text(8, 'WAVE');
  text(12, 'fmt ');
  head.setUint32(16, 16, Endian.little);
  head.setUint16(20, 1, Endian.little);
  head.setUint16(22, 2, Endian.little);
  head.setUint32(24, 48000, Endian.little);
  head.setUint32(28, 48000 * 4, Endian.little);
  head.setUint16(32, 4, Endian.little);
  head.setUint16(34, 16, Endian.little);
  text(36, 'data');
  head.setUint32(40, total, Endian.little);
  try {
    await out.writeFrom(head.buffer.asUint8List());
    for (final (i, f) in parts.indexed) {
      final want = frames[i] * perFrame * 4, raw = f.existsSync() ? await f.readAsBytes() : Uint8List(0), from = _dataAt(raw), have = min(want, max(0, raw.length - from)) ~/ 4 * 4;
      if (have > 0) await out.writeFrom(raw, from, from + have);
      if (have < want) await out.writeFrom(Uint8List(want - have));
    }
  } finally {
    await out.close();
  }
}

int _dataAt(Uint8List b) {
  var at = 12;
  final d = ByteData.sublistView(b);
  while (at + 8 <= b.length) {
    if (String.fromCharCodes(b, at, at + 4) == 'data') return at + 8;
    final size = d.getUint32(at + 4, Endian.little);
    at += 8 + size + size % 2;
  }
  return b.length;
}

String _clock(double s, String mark) {
  final ms = (s * 1000).round();
  String two(int v) => '$v'.padLeft(2, '0');
  return '${two(ms ~/ 3600000)}:${two(ms ~/ 60000 % 60)}:${two(ms ~/ 1000 % 60)}$mark${'${ms % 1000}'.padLeft(3, '0')}';
}

/// Divide uma fala em legendas de até duas linhas de 42 letras, no tempo proporcional de cada pedaço.
List<Cue> captions(List<Cue> cues) => [
      for (final c in cues) ...() {
        final parts = <String>[];
        var now = '';
        for (final w in c.text.split(' ')) {
          if (now.isNotEmpty && ('$now $w'.length > 80 || now.length > 45 && RegExp(r'[.!?…]$').hasMatch(now))) {
            parts.add(now);
            now = w;
          } else {
            now = now.isEmpty ? w : '$now $w';
          }
        }
        if (now.isNotEmpty) parts.add(now);
        final letters = parts.fold(0, (n, p) => n + p.length);
        var at = c.at;
        return [for (final p in parts) () {
          final s = c.seconds * p.length / letters, out = Cue(at, s, c.who, p);
          at += s;
          return out;
        }()];
      }(),
    ];

List<String> _twoLines(String t) {
  if (t.length <= 42) return [t];
  final words = t.split(' '), half = t.length / 2;
  var a = '', best = 0, gap = double.infinity;
  for (var i = 0; i < words.length - 1; i++) {
    a = a.isEmpty ? words[i] : '$a ${words[i]}';
    if ((a.length - half).abs() < gap) {
      gap = (a.length - half).abs();
      best = i;
    }
  }
  return [words.take(best + 1).join(' '), words.skip(best + 1).join(' ')];
}

String srt(List<Cue> cues) => [for (final (i, c) in captions(cues).indexed) '${i + 1}\r\n${_clock(c.at, ',')} --> ${_clock(c.end, ',')}\r\n${_twoLines(c.text).join('\r\n')}\r\n'].join('\r\n');

/// Legenda para gravar na imagem, no formato que o FFmpeg desenha.
String ass(List<Cue> cues, int w, int h) {
  final size = (min(w, h) * 0.058).round(), side = (w * 0.07).round(), up = (h * (h > w ? 0.16 : 0.07)).round();
  String time(double s) {
    final t = _clock(s, '.');
    return t.substring(1, t.length - 1);
  }

  return '''[Script Info]
ScriptType: v4.00+
PlayResX: $w
PlayResY: $h
WrapStyle: 0
ScaledBorderAndShadow: yes

[V4+ Styles]
Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
Style: Fala,Barlow SemiBold,$size,&H00FFFFFF,&H00FFFFFF,&H00101010,&H80000000,0,0,0,0,100,100,0,0,1,${(size * 0.07).toStringAsFixed(1)},${(size * 0.03).toStringAsFixed(1)},2,$side,$side,$up,1

[Events]
Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
${[for (final c in captions(cues)) 'Dialogue: 0,${time(c.at)},${time(c.end)},Fala,,0,0,0,,${(h > w ? c.text : _twoLines(c.text).join(r'\N')).replaceAll(RegExp(r'[{}]'), '')}'].join('\n')}
''';
}

/// Uma fala tem o tamanho certo para o texto? Fora disso, a voz se perdeu: cortou, repetiu ou ficou muda.
bool plausible(Wav w, String text) {
  final letters = text.replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '').length, pace = letters / max(0.1, w.seconds);
  return !w.silent && (letters < 12 ? w.seconds < 4 : pace > 5 && pace < 26);
}
