import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

/// Relie une carte rangée par catégories à sa liste de catégories : [active] suit le défilement,
/// et [jump] amène une catégorie en haut de la page.
class MenuSpy {
  MenuSpy() {
    scroll.addListener(_follow);
  }

  final scroll = ScrollController();

  /// Catégorie en haut de l'écran ; null avant le premier défilement.
  final active = ValueNotifier<String?>(null);

  final _keys = <String, GlobalKey>{};

  /// Une catégorie devient la catégorie en cours quand son titre passe dans ce premier tiers de l'écran
  static const _reach = .3;

  /// Catégorie touchée : elle reste choisie jusqu'au prochain défilement, même trop courte pour monter en haut.
  String? _held;
  double? _heldAt;
  int _turn = 0;

  GlobalKey keyOf(String category) => _keys.putIfAbsent(category, () => GlobalKey(debugLabel: 'cat $category'));

  /// Défilement qui met la catégorie tout en haut (sous la zone fixe), ou null si elle n'est pas affichée.
  double? _offsetOf(String category) {
    final box = _keys[category]?.currentContext?.findRenderObject();
    if (box == null || !box.attached) return null;
    return RenderAbstractViewport.maybeOf(box)?.getOffsetToReveal(box, 0).offset;
  }

  void _follow() {
    if (!scroll.hasClients) return;
    final at = scroll.position;
    if (_held != null) {
      if (_heldAt == null || (at.pixels - _heldAt!).abs() < 1) return;
      _held = _heldAt = null;
    }
    final tops = [
      for (final c in _keys.keys)
        if (_offsetOf(c) case final top?) (c, top),
    ]..sort((a, b) => a.$2.compareTo(b.$2));
    if (tops.isEmpty) return;
    // Sur le dernier écran, plus rien ne monte jusqu'en haut : le repère descend vers le bas de l'écran,
    // et les petites catégories de la fin passent une par une
    final screen = at.viewportDimension;
    final ramp = math.min(screen, at.maxScrollExtent);
    final down = ramp <= 0 ? 0.0 : ((at.pixels - at.maxScrollExtent + ramp) / ramp).clamp(0.0, 1.0);
    // En haut de page, la première catégorie reste choisie même si elle est courte
    final reach = math.min(screen * _reach, at.pixels) + 1;
    final line = at.pixels + reach + down * (screen - reach);
    final row = (tops.where((t) => t.$2 <= line).lastOrNull ?? tops.first).$2;
    // Deux catégories sur la même ligne : la première, sauf tout en bas de la carte
    final same = [
      for (final c in _keys.keys)
        if (tops.any((t) => t.$1 == c && (t.$2 - row).abs() < 1)) c,
    ];
    active.value = at.pixels >= at.maxScrollExtent - 1 && at.maxScrollExtent > 0 ? same.last : same.first;
  }

  Future<void> jump(String category, {bool still = false}) async {
    final top = _offsetOf(category);
    if (top == null || !scroll.hasClients) return;
    final turn = ++_turn;
    _held = category;
    _heldAt = null;
    active.value = category;
    final to = (top - 12).clamp(0.0, scroll.position.maxScrollExtent).toDouble();
    if (still) {
      scroll.jumpTo(to);
    } else {
      await scroll.animateTo(to, duration: const Duration(milliseconds: 380), curve: Curves.easeInOutCubic);
    }
    if (turn == _turn && scroll.hasClients) _heldAt = scroll.offset;
  }

  void dispose() {
    _turn++;
    scroll.dispose();
    active.dispose();
  }
}
