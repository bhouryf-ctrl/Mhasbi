import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'i18n.dart';
import 'models.dart';
import 'session.dart';

/// Commandes des tables en attente de validation, suivies depuis n'importe quel écran :
/// un son, une vibration et un message à chaque nouvelle commande, et le nombre affiché
/// en badge dans le menu. L'écran « Commandes » s'annonce pour ne pas sonner deux fois.
class PendingOrders extends ChangeNotifier {
  int count = 0;

  /// Écrans « Commandes » ouverts : ils sonnent eux-mêmes.
  int _screens = 0;
  bool get ordersScreenOpen => _screens > 0;
  void screenOpened() => _screens++;
  void screenClosed() => _screens = _screens > 0 ? _screens - 1 : 0;

  void _set(int value) {
    if (value == count) return;
    count = value;
    notifyListeners();
  }

  /// Après une validation ou un refus : l'écran donne le nouveau nombre sans attendre la relecture.
  void update(int value) => _set(value);

  static PendingOrders? of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_PendingScope>()?.notifier;

  static PendingOrders? read(BuildContext context) => context.getInheritedWidgetOfExactType<_PendingScope>()?.notifier;
}

class _PendingScope extends InheritedNotifier<PendingOrders> {
  const _PendingScope({required PendingOrders orders, required super.child}) : super(notifier: orders);
}

/// Relit les commandes en attente toutes les quelques secondes, tant que la commande express est ouverte.
class PendingOrdersWatcher extends StatefulWidget {
  const PendingOrdersWatcher({super.key, required this.child, this.onOpen});

  final Widget child;

  /// « Voir » dans le message d'une nouvelle commande.
  final VoidCallback? onOpen;

  @override
  State<PendingOrdersWatcher> createState() => _PendingOrdersWatcherState();
}

class _PendingOrdersWatcherState extends State<PendingOrdersWatcher> with WidgetsBindingObserver {
  static const _every = Duration(seconds: 12);

  final _orders = PendingOrders();
  final _known = <int>{};
  Timer? _timer;
  bool _first = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _poll());
    _timer = Timer.periodic(_every, (_) => _poll());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _poll();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _orders.dispose();
    super.dispose();
  }

  Future<void> _poll() async {
    if (!mounted || _busy) return;
    final session = SessionScope.of(context);
    if (!(session.me?.has('express_order') ?? false)) return;
    _busy = true;
    try {
      final pending = ((await session.api.get('/api/orders', {'status': 'pending'})) as List).cast<Json>();
      if (!mounted) return;
      final fresh = pending.where((o) => !_known.contains(o['id'])).toList();
      _known.addAll(pending.map((o) => o['id'] as int));
      if (fresh.isNotEmpty && !_first && !_orders.ordersScreenOpen) {
        unawaited(SystemSound.play(SystemSoundType.alert));
        unawaited(HapticFeedback.heavyImpact());
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 8),
            content: Text(fresh.length == 1 ? tr('Nouvelle commande : {0}', [fresh.first['table']]) : tr('{0} nouvelles commandes', [fresh.length])),
            action: widget.onOpen == null ? null : SnackBarAction(label: tr('Voir'), onPressed: widget.onOpen!),
          ),
        );
      }
      _first = false;
      _orders._set(pending.length);
    } catch (_) {
      // Hors ligne : on réessaie au prochain tour
    } finally {
      _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) => _PendingScope(orders: _orders, child: widget.child);
}
