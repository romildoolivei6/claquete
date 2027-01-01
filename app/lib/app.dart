import 'package:flutter_localizations/flutter_localizations.dart' show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'data/state.dart';
import 'ui/models_ui.dart';
import 'ui/shell.dart';
import 'ui/theme.dart';

class ClaqueteApp extends ConsumerWidget {
  const ClaqueteApp({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    return MaterialApp(
      title: 'Claquete', debugShowCheckedModeBanner: false, theme: claqueteTheme(Brightness.light), darkTheme: claqueteTheme(Brightness.dark),
      themeMode: switch (s['theme']) { 'light' => ThemeMode.light, 'dark' => ThemeMode.dark, _ => ThemeMode.system },
      locale: const Locale('pt', 'BR'), supportedLocales: const [Locale('pt', 'BR')], localizationsDelegates: const [...GlobalMaterialLocalizations.delegates, GlobalWidgetsLocalizations.delegate],
      home: s['ready'] != '1' ? const SetupScreen() : const Shell(),
      builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(double.tryParse(s['zoom'] ?? '') ?? 1)), child: child!),
    );
  }
}
