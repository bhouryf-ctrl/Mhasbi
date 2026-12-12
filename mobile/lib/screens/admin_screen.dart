import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';

/// Back-office de l'éditeur : les établissements inscrits et, pour chacun,
/// les fonctionnalités ouvertes. Le propriétaire ne voit que ce qui est ouvert ici.
class AdminScreen extends StatefulWidget {
  const AdminScreen({super.key});

  @override
  State<AdminScreen> createState() => _AdminScreenState();
}

class _AdminScreenState extends State<AdminScreen> {
  List<Json> _features = const [];
  List<Json>? _cafes;
  String _search = '';
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final data = await SessionScope.api(context).get('/api/admin/cafes') as Json;
      if (!mounted) return;
      setState(() {
        _features = (data['features'] as List).cast<Json>();
        _cafes = (data['cafes'] as List).cast<Json>();
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _toggle(Json cafe, String key, bool open) async {
    final features = (cafe['features'] as Map).cast<String, bool>();
    setState(() => features[key] = open);
    try {
      final result = await SessionScope.api(context).patch('/api/admin/cafes/${cafe['id']}', {
        'features': {key: open},
      }) as Json;
      if (mounted) setState(() => cafe['features'] = Map<String, bool>.from(result['features'] as Map));
    } catch (e) {
      if (!mounted) return;
      setState(() => features[key] = !open);
      showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    final cafes = (_cafes ?? const <Json>[]).where((c) {
      final q = _search.trim().toLowerCase();
      return q.isEmpty || '${c['name']} ${c['owner'] ?? ''}'.toLowerCase().contains(q);
    }).toList();
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            Image.asset('assets/logo.png', width: 30, height: 30, semanticLabel: 'Logo Mhasbi'),
            const SizedBox(width: 10),
            Text(tr('Back-office Mhasbi')),
          ],
        ),
        actions: [
          IconButton(tooltip: tr('Actualiser'), onPressed: _load, icon: const Icon(Icons.refresh)),
          IconButton(tooltip: tr('Se déconnecter'), onPressed: session.logout, icon: const Icon(Icons.logout)),
        ],
      ),
      body: _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(tr('Impossible de charger les établissements.')),
                    const SizedBox(height: 12),
                    FilledButton(onPressed: _load, child: Text(tr('Réessayer'))),
                  ],
                ),
              ),
            )
          : _cafes == null
          ? const Center(child: CircularProgressIndicator())
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 980),
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    Text(tr('Ouvrez ou fermez les fonctionnalités de chaque établissement. Une fonction fermée disparaît de son application.'), style: const TextStyle(color: AppColors.muted)),
                    const SizedBox(height: 12),
                    TextField(
                      decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: tr('Rechercher un établissement ou un e-mail')),
                      onChanged: (v) => setState(() => _search = v),
                    ),
                    const SizedBox(height: 12),
                    Text(tr('{0} établissement(s)', [cafes.length]), style: const TextStyle(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 8),
                    for (final cafe in cafes) _CafeCard(cafe: cafe, features: _features, onToggle: (key, open) => _toggle(cafe, key, open)),
                  ],
                ),
              ),
            ),
    );
  }
}

class _CafeCard extends StatelessWidget {
  const _CafeCard({required this.cafe, required this.features, required this.onToggle});

  final Json cafe;
  final List<Json> features;
  final void Function(String key, bool open) onToggle;

  @override
  Widget build(BuildContext context) {
    final open = (cafe['features'] as Map).cast<String, bool>();
    final count = open.values.where((v) => v).length;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: ExpansionTile(
        leading: const Icon(Icons.storefront_outlined),
        title: Text(cafe['name'] as String, style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(
          '${trServer(cafe['businessTypeLabel'] as String? ?? '')} · ${cafe['owner'] ?? tr('sans propriétaire')} · '
          '${tr('{0} compte(s)', [cafe['accounts']])} · ${tr('depuis le {0}', [date(cafe['createdAt'] as String?)])}',
        ),
        trailing: Chip(label: Text('$count/${features.length}')),
        childrenPadding: const EdgeInsets.only(bottom: 8),
        children: [
          for (final f in features)
            SwitchListTile(
              value: open[f['key']] ?? true,
              onChanged: (v) => onToggle(f['key'] as String, v),
              title: Text(trServer(f['label'] as String)),
              subtitle: Text(trServer(f['description'] as String)),
            ),
        ],
      ),
    );
  }
}
