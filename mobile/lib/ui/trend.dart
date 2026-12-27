import 'package:flutter/widgets.dart';

/// Flèches de hausse et de baisse. Elles suivent le sens du temps des courbes, de gauche à droite,
/// et ne sont donc jamais retournées en arabe (celles de la bibliothèque le sont).
abstract final class Trend {
  static const up = IconData(0xe8e5, fontFamily: 'MaterialSymbolsRounded', fontPackage: 'material_symbols_icons');
  static const down = IconData(0xe8e3, fontFamily: 'MaterialSymbolsRounded', fontPackage: 'material_symbols_icons');
  /// Icône d'Analyses : une courbe qui monte.
  static const board = IconData(0xf190, fontFamily: 'MaterialSymbolsRounded', fontPackage: 'material_symbols_icons');
  static const flat = IconData(0xe8e4, fontFamily: 'MaterialSymbolsRounded', fontPackage: 'material_symbols_icons');
}
