/// Estilos de imagem. O modelo foi treinado em inglês, então a descrição vai em inglês: [lead] abre o prompt e [tags] fecha.
class Style {
  const Style(this.name, this.lead, this.tags, this.words);
  final String name, lead, tags;
  final List<String> words;
}

const styles = [
  Style('Cinema', 'Cinematic live-action film', 'Natural lighting, shallow depth of field, 35mm lens, realistic textures', ['cinema', 'cinematografico', 'realista', 'realismo', 'filme']),
  Style('Documentário', 'Documentary footage', 'Natural light, realistic, handheld camera, true-to-life colors', ['documentario', 'reportagem']),
  Style('Animação 3D', 'Stylized 3D animated film style, soft global illumination, expressive rounded characters', 'Colorful 3D cartoon render', ['animacao 3d', '3d', 'animacao']),
  Style('Desenho 2D', '2D hand-drawn cartoon animation, clean outlines, flat bright colors', 'Simple cartoon illustration in motion', ['desenho animado', 'desenho 2d', 'desenho', 'cartoon', '2d']),
  Style('Anime', 'Anime style animation, detailed painted background, cel shading', 'Japanese anime film look', ['anime', 'manga']),
  Style('Massinha', 'Claymation stop-motion style, handmade clay figures in a miniature set', 'Visible fingerprints on clay, plasticine animation', ['massinha', 'stop motion', 'argila']),
  Style('Aquarela', 'Animated watercolor painting style, soft paper texture, flowing pigments', 'Hand-painted watercolor illustration in motion', ['aquarela', 'pintura']),
  Style('Anos 80', '1980s VHS home video footage', 'Film grain, soft colors, slight tape noise', ['anos 80', 'retro', 'vhs']),
];

Style styleOf(String name) => styles.firstWhere((s) => s.name == name, orElse: () => styles.first);
