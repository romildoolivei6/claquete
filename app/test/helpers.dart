import 'dart:io';

import 'package:claquete/ai/downloader.dart';
import 'package:claquete/ai/models.dart';
import 'package:claquete/core/util.dart';
import 'package:claquete/data/database.dart';
import 'package:claquete/data/models.dart';
import 'package:claquete/data/state.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Resposta no formato em que o roteirista escreve.
const written = '''Título: O Caramelo Voador
Cena 1: Um cachorro caramelo põe uma capa vermelha no quintal.
Prompt 1: A caramel-colored mongrel dog puts on a small red cape in a sunny backyard, slow push in, warm light.
Cena 2: Ele corre pela rua e salva um gatinho.
Prompt 2: The same caramel-colored mongrel dog with a red cape runs down a quiet street and rescues a kitten, tracking shot.
Cena 3: Os vizinhos aplaudem ao pôr do sol.
Prompt 3: Neighbors clap around the caramel dog with a red cape at sunset, wide shot.''';

const plan = Draft(title: 'Café na chuva', scenes: [Scene('Um café fumegante', 'A steaming cup of coffee on a wooden table'), Scene('Chuva na janela', 'Rain runs down a window')], seconds: 2);
const rtx = '  Vulkan0: NVIDIA GeForce RTX 3060 (12288 MiB, 11500 MiB free)', uhd = '  Vulkan1: Intel(R) UHD Graphics 770 (16000 MiB, 15000 MiB free)';

final nativeCalls = <MethodCall>[];
String downloadsDir = '', picked = '';
void mockPlugins() {
  nativeCalls.clear();
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('claquete/native'), (c) async {
    nativeCalls.add(c);
    return switch (c.method) { 'startup' => (c.arguments as Map)['on'] == 1, 'downloads' => downloadsDir, 'pickFolder' || 'pickSave' || 'pickOpen' => picked, _ => null };
  });
}

Future<AppDatabase> memoryDb() {
  sqfliteFfiInit();
  return AppDatabase.open(inMemoryDatabasePath, factory: databaseFactoryFfiNoIsolate);
}

Device device({int ramMb = 16000, int freeMb = 90000, String libDir = '/nao-existe', List<Adapter> cards = const []}) =>
    Device(name: 'PC', cpu: 'AMD Ryzen 5 5600', ramMb: ramMb, ramFreeMb: 9000, freeMb: freeMb, threads: 4, cores: 6, logical: 12, system: 'Windows 11 24H2 (26100)', features: 'AVX, AVX2', libDir: libDir, cards: cards);

Future<Boot> testBoot({Map<String, String> settings = const {'ready': '1'}, Device? on, String Function(ModelFile)? urlOf}) async {
  final dir = Directory.systemTemp.createTempSync('claquete'), paths = Paths('${dir.path}/d', '${dir.path}/c');
  return Boot(db: await memoryDb(), paths: paths, settings: {...settings}, device: on ?? device(), downloader: Downloader(Directory('${dir.path}/m')..createSync(), urlOf: urlOf));
}

ProviderContainer containerFor(Boot b) => ProviderContainer(retry: (_, _) => null, overrides: [bootProvider.overrideWithValue(b)]);

/// Cria o modelo no disco com o tamanho certo, sem gastar espaço de verdade.
void fakeModel(Boot b, String id) {
  for (final f in modelById(id)!.files) {
    b.downloader.file(f).openSync(mode: FileMode.write)
      ..truncateSync(f.size)
      ..closeSync();
  }
}

/// Um vídeo pronto na biblioteca, com uma capa de verdade.
Future<Film> addVideo(Boot b, {String title = 'Café na chuva', String project = '', Draft params = plan, int w = 832, int h = 480}) async {
  final v = Film(id: newId(), title: title, projectId: project, durationMs: 4000, width: w, height: h, model: 'Wan 2.2 Rápido', params: params, size: 3200000, tookS: 260, createdAt: nowMs());
  final d = b.paths.folder(v.id)..createSync(recursive: true);
  for (final n in ['video.mp4', 'cena_01.mp4', 'cena_02.mp4', 'cena_01.jpg', 'cena_02.jpg', 'fim_01.png', 'fim_02.png']) {
    File('${d.path}/$n').writeAsStringSync('original $n quadros=48 tam=832x480');
  }
  await b.db.insertVideo(v);
  return v;
}

/// Motores de mentira, com as mesmas mensagens dos verdadeiros.
Directory fakeEngines({String video = '', String? answer, String gpus = '', String wrong = 'false'}) {
  final d = Directory.systemTemp.createTempSync('motores');
  void script(String name, String body) {
    File('${d.path}/$name')
      ..createSync(recursive: true)
      ..writeAsStringSync(body);
    Process.runSync('chmod', ['755', '${d.path}/$name']);
  }

  script('video/sd-cli', '''#!/bin/bash
# Sem -M é uma imagem parada; com --audio-vae, imagem e som juntos.
if [[ " \$* " != *" -M "* ]]; then echo "\$@" >> "${d.path}/imagens.txt"; cat imagem.txt >> "${d.path}/pedidos-imagem.txt"; echo >> "${d.path}/pedidos-imagem.txt"; while [ \$# -gt 1 ]; do shift; done; echo "  |==>  | 1/4 - 2.10s/it" >&2; head -c 2000 /dev/zero | tr '\\0' i > "\$1"; exit 0; fi
if [[ " \$* " == *" --audio-vae "* ]]; then echo "\$@" >> "${d.path}/juntos.txt"; cat plano.txt >> "${d.path}/pedidos-juntos.txt"; while [ \$# -gt 1 ]; do [ "\$1" = --video-frames ] && q=\$2; shift; done; { echo "quadros=\$q tam=1344x768 som=1"; head -c 12000 /dev/zero | tr '\\0' v; } > "\$1"; exit 0; fi
echo "\$@" >> "${d.path}/pedidos.txt"; cat cena.txt >> "${d.path}/prompts.txt"; echo >> "${d.path}/prompts.txt"; env | grep COOPMAT >> "${d.path}/ambiente.txt"
while [ \$# -gt 0 ]; do case "\$1" in -o) out="\$2";; --steps) n="\$2";; --video-frames) q="\$2";; --backend) b="\$2";; --preview-path) p="\$2";; -W) w="\$2";; -H) h="\$2";; esac; shift; done
echo "[INFO ] encode_prompt completed in 2.00 s" >&2
for i in \$(seq \$n); do printf '\\r  |=====>   | %s/%s - 2.10s/it' \$i \$n; [ -n "\$p" ] && echo "\$i" > "\$p"; sleep 0.02; done; echo
$video
echo "[INFO ] sample completed in 6.30 s" >&2
som=certo; if [[ "\$b" == Vulkan* ]] && $wrong; then som=errado; fi
mkdir -p "\$(dirname "\$out")"; for ((i = 0; i < q; i++)); do printf '%s %s tam=%sx%s\\n' "\$som" "\$marca" "\$w" "\$h" > "\$(dirname "\$out")/q_\$(printf %04d \$i).png"; done
''');
  // O FFmpeg de mentira grava o destino, que é o último argumento, com os quadros, o tamanho e o som que o vídeo teria.
  script('video/ffmpeg', '''#!/usr/bin/env python3
import os, re, sys
a = sys.argv[1:]; out = a[-1]; todo = " ".join(a)
open("${d.path}/montagem.txt", "a").write(todo + "\\n")
def depois(x): return a[a.index(x) + 1]
def marca(t, k, padrao): m = re.search(k + "=(\\\\S+)", t); return m.group(1) if m else padrao
entrada = depois("-i"); ler = lambda p: open(p, errors="ignore").read()
if "print_format=json" in todo:
    print('{\\n"input_i" : "-20.10",\\n"input_tp" : "-3.20",\\n"input_lra" : "4.00",\\n"input_thresh" : "-30.20",\\n"target_offset" : "0.10"\\n}', file=sys.stderr)
elif "rawvideo" in a and "scale=64:64" in todo:
    errado = "errado" in ler(entrada.replace("%04d", "0000"))
    open(out, "wb").write(bytes((i * i // 7) % 251 if errado else i // 50 for i in range(64 * 64 * 3)) * 9)
elif "rawvideo" in a:
    t = ler(entrada); n = int(marca(t, "quadros", "48"))
    def cor(f): return 200 * (f % 2) if "pisca" in t else 0 if "preto" in t else 90 if "parado" in t else 90 + f % 40
    open(out, "wb").write(b"".join(bytes([cor(f)]) * 3072 for f in range(n)))
    print("  Stream #0:0: Video: h264 (High), yuv420p, " + marca(t, "tam", "832x480") + ", 24 fps", file=sys.stderr)
    if "som=1" in t: print("  Stream #0:1: Audio: aac (LC), 48000 Hz, stereo", file=sys.stderr)
elif "pcm_s16le" in a:
    import array, struct
    m = re.search(r"end=([\\d.]+)", todo); seg = float(m.group(1)) if m else 2; taxa = int(depois("-ar")); canais = int(depois("-ac")); mudo = "mudo" in ler(entrada)
    dados = array.array("h", [0 if mudo else (4000 if i % 40 < 20 else -4000) for i in range(int(seg * taxa) * canais)]).tobytes()
    open(out, "wb").write(b"RIFF" + struct.pack("<I", 36 + len(dados)) + b"WAVEfmt " + struct.pack("<IHHIIHH", 16, 1, canais, taxa, taxa * canais * 2, canais * 2, 16) + b"data" + struct.pack("<I", len(dados)) + dados)
elif "zoompan" in todo or "tpad" in todo or "subtitles=" in todo:
    t = ler(entrada); v = re.search(r"s=(\\d+)x(\\d+)", todo) or re.search(r"crop=(\\d+):(\\d+)", todo)
    open(out, "w").write("quadros=" + (depois("-frames:v") if "-frames:v" in a else marca(t, "quadros", "48")) + " tam=" + ("x".join(v.groups()) if v else marca(t, "tam", "0x0")) + (" legenda" if "subtitles=" in todo else ""))
elif "-start_number" in a:
    t = ler(entrada.replace("%04d", "%04d" % int(depois("-start_number")))); v = re.search("scale=(\\\\d+):(\\\\d+):flags", todo)
    open(out, "w").write("quadros=" + depois("-frames:v") + " tam=" + ("x".join(v.groups()) if v else marca(t, "tam", "0x0")) + " " + re.sub("tam=\\\\S+", "", t))
elif "concat" in a:
    partes = [ler(l[6:-1]) for l in ler(entrada).split("\\n") if l]
    open(out, "w").write("quadros=%d tam=%s som=%d" % (sum(int(marca(p, "quadros", "48")) for p in partes), marca(partes[0], "tam", "832x480"), "1:a:0" in a))
else: open(out, "w").write("imagem")
''');
  final text = File('${d.path}/resposta.txt')..writeAsStringSync(answer ?? written);
  script('texto/llama-server', '''#!/usr/bin/env python3
import http.server, json, os, sys
if "--list-devices" in sys.argv:
    print("""Available devices:\n$gpus""")
    sys.exit()
porta = int(sys.argv[sys.argv.index("--port") + 1])
def etapas(m):
    import re
    regra, pedido = m[0]["content"], m[-1]["content"]
    if "You describe a fictional character" in regra: return "Look: A 45-year-old man with a grey beard and a black coat.\\nVoice: Male, 45, deep and calm."
    if "planeja episódios" in regra:
        partes = len(re.findall(r"^Parte \\d+:", regra, re.M))
        return "Título: A Casa do Rio\\nPersonagem: Vantor | 45 anos, barba grisalha, casaco preto | grave e calma\\nPersonagem: Marina | 28 anos, cabelo cacheado, capa amarela | clara e firme\\n" + "\\n".join("Parte %d: Acontece a parte %d da história." % (i + 1, i + 1) for i in range(partes))
    if "divide uma parte" in regra:
        n = int(re.search(r"lista numerada de (\\d+) cenas", regra).group(1)); return "\\n".join("%d. Marina encontra a pista %d na casa." % (i + 1, i + 1) for i in range(n))
    if "episódio já planejado" in regra:
        nums = [int(x) for x in re.findall(r"^(\\d+)\\. ", pedido.split("Escreva")[-1], re.M)]
        return "\\n".join("Cena %d: Marina encontra a pista %d.\\nPrompt %d: Cinematic live-action film, Marina finds clue number %d in an old wooden house at night, slow push in.\\nFala: Marina (tensa): Achei a pista número %d.\\nFala: Vantor: Não toque nisso." % (n, n, n, n, n) for n in nums)
    return ""
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self): self.send_response(200); self.end_headers(); self.wfile.write(b"{}")
    def do_POST(self):
        corpo = b""
        if self.headers.get("transfer-encoding") == "chunked":
            while True:
                n = int(self.rfile.readline(), 16); corpo += self.rfile.read(n + 2)[:-2]
                if n == 0: break
        else: corpo = self.rfile.read(int(self.headers["content-length"]))
        certo = self.headers["authorization"] == "Bearer " + os.environ["LLAMA_API_KEY"]
        self.send_response(200 if certo else 401); self.end_headers()
        if self.path == "/tts":
            import array, struct
            j = json.loads(corpo); open("${d.path}/vozes.txt", "a", encoding="utf-8").write(json.dumps({k: (v if k != "speaker_ref_b64" else len(v)) for k, v in j.items()}, ensure_ascii=False) + "\\n")
            letras = len(j["input"].split("<|/voice|>")[-1]); n = int(24000 * max(1, letras / 14)); q = 2400
            d = array.array("h", [0] * q + [6000 if i % 200 < 100 else -6000 for i in range(n)] + [0] * q * 3).tobytes()
            self.wfile.write(b"RIFF" + struct.pack("<I", 36 + len(d)) + b"WAVEfmt " + struct.pack("<IHHIIHH", 16, 1, 1, 24000, 48000, 2, 16) + b"data" + struct.pack("<I", len(d)) + d); return
        pedido = json.loads(corpo)["messages"][0]["content"]
        resposta = "A fluffy gray cat sleeps on a red sofa while soft morning light moves across the room, static camera." if "prompts for a video model" in pedido else "1. A vida das abelhas\\n2. Como nasce um arco-íris\\n3. O fundo do mar\\n4. Um dia no deserto" if "Você sugere temas" in pedido else etapas(json.loads(corpo)["messages"]) or open("${text.path}", encoding="utf-8").read()
        if certo:
            for p in resposta.split(" "):
                self.wfile.write(("data: " + json.dumps({"choices": [{"delta": {"content": p + " "}}]}) + "\\n\\n").encode()); self.wfile.flush()
            self.wfile.write(b"data: [DONE]\\n\\n")
http.server.ThreadingHTTPServer(("127.0.0.1", porta), H).serve_forever()
''');
  return d;
}

ModelFile fileOf(String name, List<int> bytes) => ModelFile(name, 'x', bytes.length, sha256.convert(bytes).toString());
