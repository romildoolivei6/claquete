import 'package:material_ui/material_ui.dart';

/// Amarelo da luz de tungstênio, sobre grafite de estúdio.
const amber = Color(0xFFFFC23C);
const _ink = Color(0xFF1D1503);

/// Títulos em Barlow Condensed, como na plaquinha de cena; texto corrido em Barlow.
TextStyle display(BuildContext c, double size, {FontWeight weight = FontWeight.w700, Color? color}) =>
    TextStyle(fontFamily: 'BarlowCondensed', fontSize: size * 1.14, fontWeight: weight, height: 1.12, color: color ?? Theme.of(c).colorScheme.onSurface);

ThemeData claqueteTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final primary = dark ? amber : const Color(0xFF8A5A00); // texto e ícones precisam de contraste sobre o fundo claro
  final bg = dark ? const Color(0xFF0E1114) : const Color(0xFFF2F4F5);
  final surface = dark ? const Color(0xFF171B1F) : Colors.white;
  final text = dark ? const Color(0xFFF2F4F5) : const Color(0xFF14181B);
  final muted = dark ? const Color(0xFF9DA7AE) : const Color(0xFF525D65);
  final line = dark ? const Color(0xFF2B3238) : const Color(0xFFDCE1E4);
  final edge = dark ? const Color(0xFF66727A) : const Color(0xFF7C888F); // contorno do que se pode tocar: 3 para 1 sobre o fundo
  final tint = Color.alphaBlend(amber.withValues(alpha: dark ? 0.13 : 0.20), surface);

  final scheme = ColorScheme(
    brightness: brightness, primary: primary, onPrimary: dark ? _ink : Colors.white,
    primaryContainer: tint, onPrimaryContainer: dark ? const Color(0xFFFFDC8F) : const Color(0xFF6B4500),
    secondary: dark ? const Color(0xFF7CC6D6) : const Color(0xFF0B6577), onSecondary: dark ? const Color(0xFF04252C) : Colors.white,
    secondaryContainer: tint, onSecondaryContainer: text,
    error: dark ? const Color(0xFFFF8F84) : const Color(0xFFB3261E), onError: dark ? const Color(0xFF3B0A0A) : Colors.white,
    surface: bg, onSurface: text, onSurfaceVariant: muted, outline: edge, outlineVariant: line,
    surfaceContainerLowest: bg, surfaceContainerLow: surface, surfaceContainer: surface,
    surfaceContainerHigh: dark ? const Color(0xFF20262B) : const Color(0xFFE9EDEF), surfaceContainerHighest: dark ? const Color(0xFF2B3238) : const Color(0xFFDDE3E6),
    inverseSurface: dark ? const Color(0xFFF2F4F5) : const Color(0xFF22282C), onInverseSurface: dark ? const Color(0xFF14181B) : const Color(0xFFF2F4F5),
    inversePrimary: amber, shadow: Colors.black, scrim: Colors.black,
  );
  final base = ThemeData(colorScheme: scheme, fontFamily: 'Barlow', scaffoldBackgroundColor: bg, splashFactory: InkSparkle.splashFactory);
  final pill = Color.alphaBlend(amber.withValues(alpha: dark ? 0.22 : 0.32), surface);
  const round = RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(10)));
  TextStyle title(double s) => TextStyle(fontFamily: 'BarlowCondensed', fontWeight: FontWeight.w700, fontSize: s * 1.14, color: text);
  return base.copyWith(
    appBarTheme: AppBarTheme(backgroundColor: bg, surfaceTintColor: Colors.transparent, elevation: 0, scrolledUnderElevation: 0, centerTitle: false, titleTextStyle: title(19),),
    filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(backgroundColor: amber, foregroundColor: _ink, minimumSize: const Size(64, 46), shape: round, textStyle: const TextStyle(fontFamily: 'Barlow', fontSize: 16, fontWeight: FontWeight.w600))),
    outlinedButtonTheme: OutlinedButtonThemeData(style: OutlinedButton.styleFrom(minimumSize: const Size(64, 46), shape: round, foregroundColor: text, side: BorderSide(color: edge, width: 1.2),
        textStyle: const TextStyle(fontFamily: 'Barlow', fontSize: 16, fontWeight: FontWeight.w600))),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(foregroundColor: scheme.onPrimaryContainer, minimumSize: const Size(44, 42), textStyle: const TextStyle(fontFamily: 'Barlow', fontSize: 15, fontWeight: FontWeight.w600))),
    inputDecorationTheme: InputDecorationTheme(filled: true, fillColor: surface, contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14), hintStyle: TextStyle(color: muted),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: edge)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: edge)),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: primary, width: 2))),
    segmentedButtonTheme: SegmentedButtonThemeData(style: ButtonStyle(minimumSize: const WidgetStatePropertyAll(Size(44, 42)), side: WidgetStatePropertyAll(BorderSide(color: edge)), shape: const WidgetStatePropertyAll(round),
        backgroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? pill : surface), foregroundColor: WidgetStatePropertyAll(text))),
    chipTheme: ChipThemeData(backgroundColor: surface, selectedColor: scheme.primaryContainer, side: BorderSide(color: edge), showCheckmark: false, padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(8))), labelStyle: TextStyle(fontFamily: 'Barlow', fontSize: 14, fontWeight: FontWeight.w500, color: text)),
    bottomSheetTheme: BottomSheetThemeData(backgroundColor: surface, surfaceTintColor: Colors.transparent, showDragHandle: true, shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(14)))),
    dialogTheme: DialogThemeData(backgroundColor: surface, surfaceTintColor: Colors.transparent, shape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(14))), titleTextStyle: title(19)),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating, shape: round),
    listTileTheme: ListTileThemeData(iconColor: muted, contentPadding: const EdgeInsets.symmetric(horizontal: 16), titleTextStyle: TextStyle(fontFamily: 'Barlow', fontSize: 16, fontWeight: FontWeight.w500, color: text),
        subtitleTextStyle: TextStyle(fontFamily: 'Barlow', fontSize: 13.5, color: muted, height: 1.35)),
    dividerTheme: DividerThemeData(color: line, space: 1),
    sliderTheme: SliderThemeData(activeTrackColor: primary, thumbColor: primary, inactiveTrackColor: scheme.surfaceContainerHighest),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: primary, linearTrackColor: scheme.surfaceContainerHighest),
  );
}
