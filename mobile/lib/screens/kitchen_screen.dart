import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:share_plus/share_plus.dart';

import '../core/download.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';

/// Écran de la cuisine et du bar : les plats à préparer, la commande la plus ancienne d'abord.
/// À laisser ouvert sur une tablette ; un son prévient à chaque nouvelle commande.
class KitchenScreen extends StatefulWidget {
  const KitchenScreen({super.key, this.full = false});

  /// Écran de cuisine : sans menu, textes agrandis.
  final bool full;

  @override
  State<KitchenScreen> createState() => _KitchenScreenState();
}

class _KitchenScreenState extends State<KitchenScreen> {
  static const _refresh = Duration(seconds: 6);

  List<Json>? _orders;
  Object? _error;
  Timer? _timer;

  /// '' : cuisine et bar
  String _station = '';
  final _known = <String>{};
  bool _first = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    _timer = Timer.periodic(_refresh, (_) => _load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final station = _station;
    try {
      final list = (await SessionScope.api(context).get('/api/orders/kitchen', {if (station.isNotEmpty) 'station': station}) as List).cast<Json>();
      if (!mounted || station != _station) return;
      final fresh = list.where((o) => !_known.contains('${o['id']}')).isNotEmpty;
      if (fresh && !_first) {
        unawaited(SystemSound.play(SystemSoundType.alert));
        unawaited(HapticFeedback.heavyImpact());
      }
      _known.addAll(list.map((o) => '${o['id']}'));
      _first = false;
      setState(() => (_orders = list, _error = null));
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  void _show(String station) {
    setState(() {
      _station = station;
      _first = true;
      _orders = null;
    });
    _load();
  }

  Future<void> _ready(Json order, String station, {bool ready = true}) async {
    try {
      await SessionScope.api(context).post('/api/orders/${order['id']}/ready', {'station': station, 'ready': ready});
      if (!mounted) return;
      if (ready) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(tr('{0} : prêt à servir', [order['table']])),
            action: SnackBarAction(label: tr('Annuler'), onPressed: () => _ready(order, station, ready: false)),
          ),
        );
      }
      await _load();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _print(Json order) async {
    try {
      final suffix = _station.isEmpty ? '' : '?station=$_station';
      final bytes = await SessionScope.api(context).bytes('/api/orders/${order['id']}/kitchen-ticket$suffix');
      if (printHtml(bytes)) return;
      final name = 'cuisine-${order['ticketNumber']}.html';
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile.fromData(bytes, mimeType: 'text/html', name: name)],
          fileNameOverrides: [name],
          subject: tr('Bon de cuisine'),
        ),
      );
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final orders = _orders;
    return Scaffold(
      appBar: widget.full ? null : backBar(context),
      body: orders == null
          ? (_error == null
                ? const PageSkeleton()
                : Center(
                    child: EmptyState(title: tr('Commandes indisponibles'), message: '$_error', art: EmptyArt.cup, action: tr('Réessayer'), onAction: _load),
                  ))
          : RefreshIndicator(
              onRefresh: _load,
              child: PageBody(
                children: [
                  PageHeader(
                    title: tr('Cuisine et bar'),
                    subtitle: tr('Les plats à préparer, la commande la plus ancienne d\'abord'),
                    actions: [
                      widget.full
                          ? OutlinedButton.icon(onPressed: () => Navigator.pop(context), icon: const Icon(Symbols.fullscreen_exit_rounded, size: 20), label: Text(tr('Quitter le plein écran')))
                          : FilledButton.icon(
                              onPressed: () => Navigator.of(context, rootNavigator: true).push(MaterialPageRoute<void>(builder: (_) => const KitchenScreen(full: true))),
                              icon: const Icon(Symbols.fullscreen_rounded, size: 20),
                              label: Text(tr('Plein écran')),
                            ),
                    ],
                  ),
                  const SizedBox(height: Space.s),
                  Wrap(
                    runSpacing: Space.xs,
                    children: [
                      FilterPill(label: tr('Tout'), selected: _station == '', onTap: () => _show('')),
                      FilterPill(label: tr('Cuisine'), icon: Symbols.skillet_rounded, selected: _station == 'kitchen', onTap: () => _show('kitchen')),
                      FilterPill(label: tr('Bar'), icon: Symbols.local_cafe_rounded, selected: _station == 'bar', onTap: () => _show('bar')),
                    ],
                  ),
                  const SizedBox(height: Space.m),
                  // Réseau coupé : dire que la liste n'est plus à jour, sans l'effacer
                  if (_error != null) Notice(tr('Pas de réseau : la liste n\'est plus à jour.'), tone: Tone.danger),
                  if (orders.isEmpty)
                    EmptyState(title: tr('Rien à préparer'), message: tr('Les commandes acceptées arrivent ici toutes seules.'), art: EmptyArt.cup)
                  else
                    ResponsiveGrid(phone: 1, tablet: 2, desktop: 3, gap: Space.m, fill: true, children: [for (final o in orders) _card(o)]),
                ],
              ),
            ),
    );
  }

  Widget _card(Json o) {
    final p = Palette.current;
    final lines = (o['lines'] as List).cast<Json>();
    final at = DateTime.tryParse(o['validatedAt'] as String? ?? '')?.toLocal();
    final minutes = at == null ? 0 : DateTime.now().difference(at).inMinutes;
    final late = minutes >= 15;
    final waiting = {
      for (final l in lines)
        if (l['ready'] != true) l['station'] as String,
    };
    final size = widget.full ? 24.0 : 20.0;
    return Surface(
      framed: true,
      border: late ? p.danger : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text(o['table'] as String, style: TypeScale.h1)),
              IconButton(tooltip: tr('Imprimer le bon'), onPressed: () => _print(o), icon: const Icon(Symbols.print_rounded)),
            ],
          ),
          Row(
            children: [
              Icon(Symbols.schedule_rounded, size: 24, color: late ? p.dangerInk : (minutes >= 8 ? p.warningInk : p.inkSecondary)),
              const SizedBox(width: Space.xxs),
              Expanded(
                child: Text(
                  late ? tr('{0} min, en retard', [minutes]) : tr('{0} min', [minutes]),
                  style: TypeScale.plex(size - 2, weight: FontWeight.w600).copyWith(color: late ? p.dangerInk : (minutes >= 8 ? p.warningInk : p.inkSecondary)),
                ),
              ),
            ],
          ),
          const SizedBox(height: Space.xxs),
          Text(
            [
              tr('n° {0}', [o['ticketNumber']]),
              if (o['takenBy'] != null) o['takenBy'],
            ].join(' · '),
            style: TypeScale.small,
          ),
          const SizedBox(height: Space.s),
          for (final l in lines)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: size * 2,
                    child: Text('${l['quantity']}×', style: TypeScale.plex(size, weight: FontWeight.w600)),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l['label'] as String,
                          style: TypeScale.plex(
                            size,
                            weight: FontWeight.w600,
                          ).copyWith(decoration: l['ready'] == true ? TextDecoration.lineThrough : null, color: l['ready'] == true ? p.inkMuted : null),
                        ),
                        if ((l['detail'] as String? ?? '').isNotEmpty)
                          Text(
                            l['detail'] as String,
                            style: TypeScale.plex(size - 2, weight: FontWeight.w600).copyWith(color: p.warningInk),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          if (o['note'] != null) Notice('« ${o['note']} »', icon: Symbols.chat_rounded),
          for (final c in (o['changes'] as List).cast<String>())
            Text(
              trServer(c),
              style: TypeScale.small.copyWith(color: p.dangerInk, fontWeight: FontWeight.w600),
            ),
          const SizedBox(height: Space.s),
          for (final s in ['kitchen', 'bar'])
            if (waiting.contains(s))
              Padding(
                padding: const EdgeInsets.only(top: Space.xs),
                child: FilledButton.icon(
                  onPressed: () => _ready(o, s),
                  icon: const Icon(Symbols.done_all_rounded, size: 20),
                  label: Text(waiting.length == 1 ? tr('C\'est prêt') : (s == 'kitchen' ? tr('Cuisine : prêt') : tr('Bar : prêt'))),
                ),
              ),
        ],
      ),
    );
  }
}
