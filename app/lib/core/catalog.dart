/// Estilos de imagem. O modelo foi treinado em inglês, então a descrição vai em inglês.
class Style {
  const Style(this.name, this.tags, this.words);
  final String name, tags;
  final List<String> words;
}

const styles = [
  Style('Cinema', 'cinematic live-action film, natural lighting, shallow depth of field, 35mm lens, realistic textures', ['cinema', 'cinematografico', 'realista', 'realismo', 'filme']),
  Style('Documentário', 'documentary footage, natural light, realistic, handheld camera, true-to-life colors', ['documentario', 'reportagem']),
  Style('Animação 3D', 'stylized 3D animated film, soft global illumination, expressive rounded characters, vivid colors', ['animacao 3d', '3d', 'animacao']),
  Style('Desenho 2D', '2D hand-drawn cartoon animation, clean outlines, flat bright colors', ['desenho animado', 'desenho 2d', 'desenho', 'cartoon', '2d']),
  Style('Anime', 'anime style animation, detailed painted backgrounds, cel shading', ['anime', 'manga']),
  Style('Massinha', 'claymation stop-motion, handmade clay figures, visible fingerprints, miniature set', ['massinha', 'stop motion', 'argila']),
  Style('Aquarela', 'animated watercolor painting, soft paper texture, flowing pigments', ['aquarela', 'pintura']),
  Style('Anos 80', '1980s VHS home video look, film grain, soft colors, slight tape noise', ['anos 80', 'retro', 'vhs']),
];

Style styleOf(String name) => styles.firstWhere((s) => s.name == name, orElse: () => styles.first);
