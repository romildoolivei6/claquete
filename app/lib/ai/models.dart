/// Arquivos de modelo que o aplicativo baixa. Tamanho e código de verificação vêm do Hugging Face.
class ModelFile {
  const ModelFile(this.path, this.repo, this.size, this.sha256);
  final String path, repo, sha256;
  final int size;
  String get name => path.split('/').last;

  /// Sempre a mesma versão do arquivo: se o autor publicar outra, quem vai instalar não é afetado.
  String get url => 'https://huggingface.co/$repo/resolve/${_versions[repo] ?? 'main'}/$path';
}

const _versions = {
  'Green-Sky/FastWan2.2-TI2V-5B-FullAttn-GGUF': '3e8fe5537b1200654868aa24ea8d0f4012fb3a1e',
  'Kijai/WanVideo_comfy': '8260d429d19fd7a72304cad059160b95d843913f',
  'QuantStack/Wan2.2-TI2V-5B-GGUF': '57437632ddd08bdcbd1508c866aa22e126ed51d2',
  'Comfy-Org/MiniMax-H3': '7361244d1a5a44bb6d1b3e72b9b2fe3d7bba968e',
  'Comfy-Org/flux2-klein-4B': '5b3abca5c0dc1ecd4eaf3340868d09063fc1c965',
  'PrunaAI/P-H3-Image-Comfy': '177745a635feb2f0adf3db3693297cb63fea3dda',
  'VideoRebirthAI/hyperflow-h3-flash': '6834923e1a9ca4d15a2349a622b6677bea1404cb',
  'ggml-org/Qwen3-TTS-12Hz-1.7B-Base-GGUF': 'ca27d74bc954b73dadab5b71ca265d87fc861a7c',
  'jorge-menjivar/Qwen3-TTS-12Hz-1.7B-VoiceDesign-GGUF': '364214ed93aec7c4dd2e47a9ec3f60e5ecca7486',
  'leejet/FLUX.2-klein-4B-GGUF': '3b1f5a9dc3abb32238b053aeb3d823c30afdacbd',
  'unsloth/Qwen3-4B-GGUF': '22c9fc8a8c7700b76a1789366280a6a5a1ad1120',
  'city96/umt5-xxl-encoder-gguf': 'b535255bee98c2b0a59ea7c0ae2dcd0c6657b3b7',
  'unsloth/Qwen3.5-2B-GGUF': 'f6d5376be1edb4d416d56da11e5397a961aca8ae',
  'unsloth/gemma-4-E2B-it-GGUF': '0314792d7f1f7e229411f620751375812bb9faf2',
  'unsloth/gemma-4-E4B-it-GGUF': 'bfc15c382204943c3a8fff0c750b94ae2364d7a3',
  'unsloth/gemma-4-12b-it-GGUF': 'fc034cfff751157913579611efad8462ac1be606',
};

enum ModelKind {
  video('Vídeo', 'Filma as cenas'), image('Imagem', 'Cria o rosto dos personagens e o primeiro quadro de cada plano, para eles ficarem iguais do começo ao fim'), voice('Voz', 'Cria a voz de cada personagem e grava as falas'), text('Ideias e roteiros', 'Escreve os roteiros');
  const ModelKind(this.label, this.about);
  final String label, about;
}

class AiModel {
  const AiModel({required this.id, required this.kind, required this.name, required this.about, required this.files, required this.memoryMb, required this.quality, this.slow = false, this.steps = 3, this.gpuMb = 0, this.joint = false, this.terms = ''});
  final String id, name, about;
  final ModelKind kind;
  final List<ModelFile> files;

  /// Memória usada no pico, no processador.
  final int memoryMb;

  /// Ordem de qualidade dentro do tipo. Maior é melhor.
  final int quality;

  /// Lento demais para ser recomendado sozinho; fica para quem escolher.
  final bool slow;

  /// Etapas de criação para que o modelo foi treinado. Com mais de 10, é o modelo original, que calcula cada etapa duas vezes.
  final int steps;

  /// Memória de vídeo com que roda sem aperto.
  final int gpuMb;

  /// Cria a imagem e o som juntos, com as vozes sincronizadas.
  final bool joint;

  /// Condições de uso que a pessoa precisa aceitar antes de baixar.
  final String terms;

  bool get studio => steps > 10;
  int get size => files.fold(0, (n, f) => n + f.size);
  ModelFile get main => files.first;
}

/// Partes comuns aos modelos de vídeo: entender o texto e transformar o resultado em imagem.
const textReader = ModelFile('umt5-xxl-encoder-Q4_K_M.gguf', 'city96/umt5-xxl-encoder-gguf', 3655145312, '17cf97a5bbbc60a646d6105b832b6f657ce904a8a1ad970e4b59df0c67584a40');
const fineDecoder = ModelFile('VAE/Wan2.2_VAE.safetensors', 'QuantStack/Wan2.2-TI2V-5B-GGUF', 1409400960, 'e40321bd36b9709991dae2530eb4ac303dd168276980d3e9bc4b6e2b75fed156');
const quickDecoder = ModelFile('taew2_2.safetensors', 'Kijai/WanVideo_comfy', 22848080, '885f67667e7d8838340d0c9ce03dd3f2da73bc2b44e3eda6e41ec1d0f725f97e');
const _parts = [textReader, fineDecoder, quickDecoder];

const aiModels = [
  AiModel(id: 'fast-q6', kind: ModelKind.video, name: 'Wan 2.2 Rápido', about: 'Cria em 3 etapas, em vez de 30. O melhor equilíbrio entre tempo e imagem.', memoryMb: 6200, quality: 2, gpuMb: 5600,
      files: [ModelFile('FastWan2.2-TI2V-5B-q6_k.gguf', 'Green-Sky/FastWan2.2-TI2V-5B-FullAttn-GGUF', 4210247200, '416a87e30f2328dbefd7666ac90b395ead74f443748ff31c83483ac4ac6121cc'), ..._parts]),
  AiModel(id: 'fast-q8', kind: ModelKind.video, name: 'Wan 2.2 Rápido Alta', about: 'As mesmas 3 etapas, quase igual ao modelo original. Para placas com 10 GB ou mais.', memoryMb: 7200, quality: 3, gpuMb: 9800,
      files: [ModelFile('FastWan2.2-TI2V-5B-q8_0.gguf', 'Green-Sky/FastWan2.2-TI2V-5B-FullAttn-GGUF', 5412844128, 'b62f50ff87c4dfa2910c6883d45015e05b709366581698b302e259e7f25c9208'), ..._parts]),
  AiModel(id: 'wan-q4', kind: ModelKind.video, name: 'Wan 2.2 Estúdio', about: 'O modelo original, em 30 etapas. Segue melhor o pedido, mas leva cerca de 20 vezes mais tempo. Use com placa de vídeo.', memoryMb: 5600, quality: 4, slow: true, steps: 30, gpuMb: 5600,
      files: [ModelFile('Wan2.2-TI2V-5B-Q4_K_M.gguf', 'QuantStack/Wan2.2-TI2V-5B-GGUF', 3433116000, '95b19697b7f98e65b0a543640e9ca7b4dfec32e2a6e3731e8e10708be52655e2'), ..._parts]),
  AiModel(id: 'wan-q8', kind: ModelKind.video, name: 'Wan 2.2 Estúdio Alta', about: 'O modelo original em 30 etapas, na versão maior. Para placas fortes, com 10 GB ou mais.', memoryMb: 7200, quality: 5, slow: true, steps: 30, gpuMb: 9800,
      files: [ModelFile('Wan2.2-TI2V-5B-Q8_0.gguf', 'QuantStack/Wan2.2-TI2V-5B-GGUF', 5400179040, '57bece983817ab2f957546683bb670f13be7d99022d45674840cd999a050ea8f'), ..._parts]),
  AiModel(id: 'h3', kind: ModelKind.video, name: 'MiniMax H3', about: 'O melhor: imagem, vozes e som do lugar saem juntos, com a boca acompanhando a fala. É também o mais pesado.', memoryMb: 13000, quality: 6, slow: true, steps: 4, gpuMb: 11000, joint: true,
      terms: 'O MiniMax H3 tem licença própria, da MiniMax. Ela permite uso pessoal e comercial, mas não vale nos Estados Unidos, na União Europeia, no Reino Unido nem na Coreia do Sul. Empresas que faturam mais de US\$ 20 milhões por ano precisam de autorização. Ao publicar, diga que o vídeo foi feito com inteligência artificial.',
      files: [ModelFile('ref2va_gguf/minimax_h3_ref2va_hyperflow_flash_14b-Q4_K_M.gguf', 'VideoRebirthAI/hyperflow-h3-flash', 9220352512, 'a6b3018230cfcc35c552d7c2b2c5533fe37067f03f413ce7f9ddf7fcdea6ec2d'),
        ModelFile('text_encoders/p-h3-image_text_encoder_int8_convrot.safetensors', 'PrunaAI/P-H3-Image-Comfy', 5120870504, 'fb42c9ff0597e61729475d0b48b69b591ffe06d0b442a79dde22b14fadbe1c0f'),
        ModelFile('vae/minimax_h3_video_vae_int8_convrot.safetensors', 'Comfy-Org/MiniMax-H3', 2811065184, '52a2c8c73583c86e4f41cdcce3a6ad0ea562987bc0bf3d60a0cef5f5c8e60c0e'),
        ModelFile('vae/minimax_h3_audio_vae_fp32.safetensors', 'Comfy-Org/MiniMax-H3', 605254808, '8e505d95dd1561d47abd43d4238fd40d9bb1ae9e147ed0a4cba778d76ae4db48')]),
  AiModel(id: 'klein', kind: ModelKind.image, name: 'FLUX.2 Klein', about: 'Imagens realistas em 4 etapas. Recebe o retrato do personagem e mantém o rosto, o cabelo e a roupa.', memoryMb: 6000, quality: 1, steps: 4, gpuMb: 5000,
      files: [ModelFile('flux-2-klein-4b-Q8_0.gguf', 'leejet/FLUX.2-klein-4B-GGUF', 4300629440, '0bba6951258ec8f92d51114a8fa13e66828297bfff58a738f52729b3ef66fa28'),
        ModelFile('split_files/vae/flux2-vae.safetensors', 'Comfy-Org/flux2-klein-4B', 336211292, '868fe7b343cc8f3a19dbcfcafbc3d5f888802be3f89bd81b65b3621a066ce8f3'),
        ModelFile('Qwen3-4B-Q4_K_M.gguf', 'unsloth/Qwen3-4B-GGUF', 2497281312, 'f6f851777709861056efcdad3af01da38b31223a3ba26e61a4f8bf3a2195813a')]),
  AiModel(id: 'qwen-tts', kind: ModelKind.voice, name: 'Qwen3-TTS', about: 'Inventa uma voz a partir da descrição e fala português do Brasil. Roda no processador.', memoryMb: 3200, quality: 1,
      files: [ModelFile('Qwen3-TTS-12Hz-1.7B-VoiceDesign-Q4_K_M.gguf', 'jorge-menjivar/Qwen3-TTS-12Hz-1.7B-VoiceDesign-GGUF', 1035971520, '7998d73328afa34c7c4b27e9680996a415252f64891d1a86d00579063ea1f041'),
        ModelFile('mmproj-Qwen3-TTS-12Hz-1.7B-VoiceDesign-bf16.gguf', 'jorge-menjivar/Qwen3-TTS-12Hz-1.7B-VoiceDesign-GGUF', 676507744, '56ff6f8a19d3725a64c4468afc22d9cea0cfb33d96d6daaf7a28dfb14d460d95'),
        ModelFile('Qwen3-TTS-12Hz-1.7B-Base-Q8_0.gguf', 'ggml-org/Qwen3-TTS-12Hz-1.7B-Base-GGUF', 1847874400, 'ac7931aeb2e7aad1a6ed6602d353a5679c9d096b18ce8204ac730a8408d572e1'),
        ModelFile('mmproj-Qwen3-TTS-12Hz-1.7B-Base-bf16.gguf', 'ggml-org/Qwen3-TTS-12Hz-1.7B-Base-GGUF', 669081472, 'b9503e95e44705739cf82c15ce909b040b96a31ad79d02cf4dc5e1484399265d')]),
  AiModel(id: 'qwen-2b', kind: ModelKind.text, name: 'Qwen 3.5 2B', about: 'O mais leve, mas as ideias saem mais simples.', memoryMb: 1600, quality: 1, gpuMb: 1900,
      files: [ModelFile('Qwen3.5-2B-Q4_0.gguf', 'unsloth/Qwen3.5-2B-GGUF', 1214873856, 'cd70221bebaee0503e0f6717e174250cd7825aa88438b3aabec9ad55731d9bb1')]),
  AiModel(id: 'gemma-e2b', kind: ModelKind.text, name: 'Gemma 4 E2B', about: 'Escreve bem em português e é rápido.', memoryMb: 2200, quality: 2, gpuMb: 3300,
      files: [ModelFile('gemma-4-E2B-it-Q4_0.gguf', 'unsloth/gemma-4-E2B-it-GGUF', 3041378400, '31d3a3c630d4e71a7416498c42660dd3805066948acaec76a47e1ffac7010132')]),
  AiModel(id: 'gemma-e4b', kind: ModelKind.text, name: 'Gemma 4 E4B', about: 'Maior que o E2B, com ideias mais variadas.', memoryMb: 5300, quality: 3, gpuMb: 5300,
      files: [ModelFile('gemma-4-E4B-it-Q4_0.gguf', 'unsloth/gemma-4-E4B-it-GGUF', 4836002944, '4a403d2e4d80281063e4f517b1c061ded8476b4011a4fc2ba7dbff707075547e')]),
  AiModel(id: 'gemma-12b', kind: ModelKind.text, name: 'Gemma 4 12B', about: 'O que escreve melhor. Lento no processador.', memoryMb: 7900, quality: 4, slow: true, gpuMb: 7900,
      files: [ModelFile('gemma-4-12b-it-Q4_0.gguf', 'unsloth/gemma-4-12b-it-GGUF', 6738475840, '7cef807d864aed1cbb9b93623df3724bb5d19a943fca01c56146dda78004233a')]),
];

AiModel? modelById(String? id) => aiModels.where((m) => m.id == id).firstOrNull;

enum Fit { good, tight, no }

/// Vídeo embutido no processador. Arc A770 e B580 são placas; "Arc Graphics" e "Arc 140V" vêm no processador.
bool _integrated(String name) {
  final n = name.toLowerCase().replaceAll(RegExp(r'\((tm|r)\)'), '').trim();
  if (n.contains('intel')) return !RegExp(r'\barc (pro )?[ab]\d{2,3}\b').hasMatch(n);
  return n.contains('microsoft basic') || RegExp(r'radeon.*\bgraphics$|radeon \d{3}m\b').hasMatch(n);
}

/// Placa que o Windows informa, mesmo quando o driver não serve para o motor.
class Adapter {
  const Adapter(this.name, this.vramMb, this.driver);
  final String name, driver;
  final int vramMb;
  bool get integrated => _integrated(name);
}

/// Placa de vídeo que o motor consegue usar.
class Gpu {
  const Gpu(this.id, this.name, this.vramMb);
  final String id, name;
  final int vramMb;

  /// Vulkan emulado pelo processador: aparece na lista, mas é lento.
  bool get software => RegExp('llvmpipe|lavapipe|swiftshader|basic render', caseSensitive: false).hasMatch(name);

  /// Vídeo embutido no processador, que divide a memória com ele.
  bool get integrated => _integrated(name);

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'vram': vramMb};
  factory Gpu.fromJson(Map<String, dynamic> j) => Gpu(j['id'] as String, j['name'] as String, j['vram'] as int);

  /// Lê a resposta do motor, como "  Vulkan0: NVIDIA GeForce RTX 3060 (12288 MiB, 11500 MiB free)".
  static List<Gpu> parse(String text) => [
        for (final m in RegExp(r'^\s*(Vulkan\d+|CUDA\d+): (.+?) \((\d+) MiB', multiLine: true).allMatches(text)) Gpu(m.group(1)!, m.group(2)!.trim(), int.parse(m.group(3)!)),
      ];
}

/// O que o aplicativo lê do computador para escolher os modelos.
class Device {
  const Device({required this.name, required this.ramMb, required this.freeMb, required this.threads, required this.libDir, this.cpu = '', this.gpu, this.cores = 0, this.logical = 0, this.ramFreeMb = 0, this.system = '', this.features = '', this.cards = const []});
  final String name, libDir, cpu, system;

  /// Instruções do processador que aceleram a conta, como "AVX2, AVX-512".
  final String features;
  final int ramMb, ramFreeMb, freeMb, cores, logical;

  /// Núcleos usados no cálculo.
  final int threads;
  final List<Adapter> cards;

  /// Placa de vídeo em uso. Nulo: processador.
  final Gpu? gpu;

  factory Device.fromWindows(Map<String, dynamic> m, String libDir) => Device(
      name: m['name'] as String, cpu: (m['cpu'] as String).replaceAll(RegExp(r'\((R|TM)\)|\s+(CPU )?@.*$'), '').replaceAll(RegExp(r'\s+'), ' ').trim(), system: m['system'] as String, features: m['features'] as String,
      ramMb: m['ramMb'] as int, ramFreeMb: m['ramFreeMb'] as int, freeMb: m['freeMb'] as int, threads: (m['fast'] as int).clamp(2, 64), cores: m['cores'] as int, logical: m['logical'] as int, libDir: libDir,
      cards: [for (final c in m['cards'] as List) if (!((c as Map)['name'] as String).startsWith('Microsoft Basic')) Adapter(c['name'] as String, c['vramMb'] as int, c['driver'] as String)]);

  Device using({Gpu? gpu, int? threads}) => Device(name: name, cpu: cpu, ramMb: ramMb, ramFreeMb: ramFreeMb, freeMb: freeMb, threads: threads ?? this.threads, libDir: libDir, gpu: gpu, cores: cores, logical: logical, system: system, features: features, cards: cards);

  /// "8 GB" como o fabricante anuncia: o sistema informa um pouco menos.
  int get ramGb {
    const sizes = [2, 3, 4, 6, 8, 12, 16, 18, 24, 32, 48, 64, 96, 128];
    return sizes.firstWhere((g) => ramMb <= g * 1024, orElse: () => ramMb ~/ 1024);
  }

  Fit fit(AiModel m) {
    Fit within(int need, int have, double good, double tight) => need <= have * good ? Fit.good : need <= have * tight ? Fit.tight : Fit.no;
    final byRam = within(m.memoryMb, ramMb, 0.60, 0.85);
    if (gpu == null) return byRam;
    // O que não cabe na placa fica na memória do computador: roda, só que mais devagar.
    final byGpu = within(m.gpuMb, gpu!.vramMb, 1, m.kind == ModelKind.video ? 2 : 1.1);
    return m.kind == ModelKind.text ? (byRam.index < byGpu.index ? byRam : byGpu) : (byRam.index > byGpu.index ? byRam : byGpu);
  }

  /// Modelos de vídeo que rodam aqui, do mais rápido ao melhor, para a pessoa escolher entre tempo e resultado.
  List<AiModel> get choices => [for (final id in const ['fast-q6', 'fast-q8', 'h3']) if (modelById(id) case final m? when fit(m) != Fit.no) m];

  /// O melhor que roda com folga; se nenhum tem folga, o mais leve que ainda cabe.
  AiModel? best(ModelKind kind) {
    final list = aiModels.where((m) => m.kind == kind && !m.studio && (!m.slow || gpu != null && (!m.joint || gpu!.vramMb >= 15000 && ramMb >= 30000)) && (gpu != null || m.id != 'fast-q8')).toList()..sort((a, b) => b.quality - a.quality);
    return list.where((m) => fit(m) == Fit.good).firstOrNull ?? list.reversed.where((m) => fit(m) == Fit.tight).firstOrNull;
  }
}

/// Formatos da imagem.
enum Shape {
  wide('Deitado 16:9', 'YouTube e TV'), tall('Em pé 9:16', 'Reels, Shorts e TikTok'), square('Quadrado 1:1', 'Feed');
  const Shape(this.label, this.use);
  final String label, use;

  /// Tamanho das imagens paradas: um pouco acima do vídeo, para sobrar detalhe.
  (int, int) get still => switch (this) { wide => (1344, 768), tall => (768, 1344), square => (1024, 1024) };
  static Shape of(String? s) => values.where((x) => x.name == s).firstOrNull ?? wide;
}

/// Tamanhos da imagem. O modelo pede múltiplos de 32.
enum Grade {
  draft('Prévia rápida', 512, 288, 384), standard('Padrão', 832, 480, 640), high('Alta', 1280, 704, 960);
  const Grade(this.label, this._long, this._short, this._square);
  final String label;
  final int _long, _short, _square;
  /// Tamanho em que o modelo desenha. O rascunho em pé é maior que o deitado: em 288 x 512, o modelo fez as cores piscarem
  /// em 2 de cada 9 sementes do mesmo teste; em 384 x 672, em nenhuma.
  (int, int) size(Shape s) => this == draft && s == Shape.tall ? (384, 672) : switch (s) { Shape.wide => (_long, _short), Shape.tall => (_short, _long), Shape.square => (_square, _square) };

  /// Tamanho do arquivo entregue, na proporção exata do formato. Acima do rascunho, a imagem é ampliada.
  (int, int) output(Shape s) {
    final side = switch (this) { Grade.draft => 0, Grade.standard => 720, Grade.high => 1080 };
    if (side == 0) return s == Shape.tall ? (378, 672) : size(s);
    return switch (s) { Shape.wide => (side * 16 ~/ 9, side), Shape.tall => (side, side * 16 ~/ 9), Shape.square => (side, side) };
  }

  /// Tamanhos do H3, múltiplos de 32.
  (int, int) jointSize(Shape s) {
    final (a, b, c) = switch (this) { draft => (640, 352, 448), standard => (960, 544, 704), high => (1344, 768, 1024) };
    return switch (s) { Shape.wide => (a, b), Shape.tall => (b, a), Shape.square => (c, c) };
  }

  static Grade? of(String? s) => values.where((x) => x.name == s).firstOrNull;
}

const fps = 24;

/// O contraste só se acomoda depois dos primeiros quadros: eles são criados e descartados.
const warmUp = 5;

/// Quadros que o motor cria para uma cena. O modelo trabalha com 4n + 1.
int framesOf(int seconds) => seconds * fps + warmUp;

/// Segundos de uma etapa no computador de referência: 4 núcleos virtuais de servidor, sem placa de vídeo.
/// Medido com 512 x 288 e 49 quadros; para outros tamanhos, vale a conta de operações do modelo.
double referenceStep(AiModel m, int w, int h, int frames) {
  final tokens = (w ~/ 32) * (h ~/ 32) * ((frames - 1) ~/ 4 + 1);
  return (tokens * 10 + tokens * tokens * 3.7e-4) / 400 * (m.studio ? 2 : 1);
}

/// Segundos de um plano de [frames] quadros no computador de referência: texto, etapas e montagem dos quadros.
double referenceSeconds(AiModel m, Grade g, Shape s, int frames, {bool quick = true}) {
  if (m.joint) {
    final (w, h) = g.jointSize(s);
    final n = frames < 124 ? 124 : frames, tokens = (w ~/ 32) * (h ~/ 32) * (n / 24 * 6);
    return 120 + m.steps * tokens * jointStep + w * h * n / 1e6 * jointDecode;
  }
  final (w, h) = g.size(s);
  return 25 + referenceStep(m, w, h, frames + warmUp) * m.steps + w * h * (frames + warmUp) / 1e6 * (quick ? 1.8 : 60);
}

/// Medidas do H3 no computador de referência: segundos por bloco de imagem em cada etapa e por milhão de pontos na montagem.
const jointStep = 0.35, jointDecode = 6.0;

/// Segundos de uma imagem parada no computador de referência.
double referenceStill(AiModel m, int w, int h) => 40 + w * h / 1e6 * 60 * m.steps;
