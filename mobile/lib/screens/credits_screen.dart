import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';

/// Crédits clients (« kredi ») : qui doit combien, depuis quand, et « Il a payé ».
/// Les ventes à crédit se font à la caisse en choisissant « Crédit » et le nom du client.
class CreditsScreen extends StatefulWidget {
  const CreditsScreen({super.key});

  @override
  State<CreditsScreen> createState() => _CreditsScreenState();
}

class _CreditsScreenState extends State<CreditsScreen> {
  final _loader = GlobalKey<LoaderState<Json>>();
  bool _all = false;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: PageBar(title: Text(tr('Crédits clients'))),
    body: Loader<Json>(
      key: _loader,
      load: () async => await SessionScope.api(context).get('/api/till/credits') as Json,
      builder: (context, data, reload) {
        final all = (data['customers'] as List).cast<Json>();
        final owing = all.where((c) => (c['owed'] as int) > 0).toList();
        final shown = _all ? all : owing;
        return ScreenList(
          children: [
            StatCard(label: tr('Total à recevoir'), value: dt(data['total'] as int)),
            const SizedBox(height: Space.s),
            Text(tr('Pour vendre à crédit : à la caisse, choisissez « Crédit » et écrivez le nom du client.'), style: TypeScale.small),
            SectionTitle(
              _all ? tr('Tous les clients') : tr('Ils doivent ({0})', [owing.length]),
              trailing: all.length > owing.length ? TextButton(onPressed: () => setState(() => _all = !_all), child: Text(_all ? tr('Seulement ceux qui doivent') : tr('Voir tous'))) : null,
            ),
            if (shown.isEmpty) Text(tr('Personne ne doit d\'argent.'), style: TypeScale.small),
            for (final c in shown)
              Card(
                child: ListTile(
                  onTap: () => _open(c['id'] as int, reload),
                  leading: const CircleAvatar(child: Icon(Symbols.person_rounded)),
                  title: Text(c['name'] as String, style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text(
                    [
                      if (c['lastCredit'] != null) tr('dernier crédit le {0}', [date(c['lastCredit'] as String)]),
                      if (c['creditLimit'] != null) tr('plafond {0}', [dt(c['creditLimit'] as int)]),
                    ].join(' · '),
                  ),
                  trailing: Text(
                    dt(c['owed'] as int),
                    style: TextStyle(fontWeight: FontWeight.w600, color: (c['owed'] as int) > 0 ? AppColors.danger : null),
                  ),
                ),
              ),
          ],
        );
      },
    ),
  );

  Future<void> _open(int id, Future<void> Function() reload) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => _CustomerScreen(id: id)));
    await reload();
  }
}

class _CustomerScreen extends StatefulWidget {
  const _CustomerScreen({required this.id});

  final int id;

  @override
  State<_CustomerScreen> createState() => _CustomerScreenState();
}

class _CustomerScreenState extends State<_CustomerScreen> {
  final _loader = GlobalKey<LoaderState<Json>>();

  @override
  Widget build(BuildContext context) {
    final me = SessionScope.of(context).me;
    final manager = me != null && !me.isEmployee;
    return Scaffold(
      appBar: PageBar(title: Text(tr('Client'))),
      body: Loader<Json>(
        key: _loader,
        load: () async => await SessionScope.api(context).get('/api/till/credits/${widget.id}') as Json,
        builder: (context, c, reload) {
          final owed = c['owed'] as int;
          return ScreenList(
            children: [
              Text(c['name'] as String, style: AppText.h2),
              if (c['phone'] != null) Text(ltr(c['phone'] as String), style: TypeScale.small),
              const SizedBox(height: Space.m),
              StatCard(label: tr('Solde dû'), value: dt(owed)),
              const SizedBox(height: Space.m),
              FilledButton.icon(
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                onPressed: owed <= 0 ? null : () => _paid(c, reload),
                icon: const Icon(Symbols.check_circle_rounded),
                label: Text(tr('Paiement reçu')),
              ),
              if (manager) ...[
                const SizedBox(height: Space.s),
                OutlinedButton.icon(onPressed: () => _edit(c, reload), icon: const Icon(Symbols.edit_rounded), label: Text(tr('Téléphone et plafond'))),
              ],
              SectionTitle(tr('Historique')),
              for (final h in (c['history'] as List).cast<Json>())
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(h['kind'] == 'payment' ? Symbols.south_west_rounded : Symbols.north_east_rounded, color: h['kind'] == 'payment' ? AppColors.ok : AppColors.danger),
                  title: Text(h['label'] as String, style: TextStyle(decoration: h['cancelled'] == true ? TextDecoration.lineThrough : null)),
                  subtitle: Text([date(h['date'] as String), if (h['by'] != null) h['by'] as String, if (h['cancelled'] == true) tr('annulé')].join(' · ')),
                  trailing: Text(dt(h['kind'] == 'payment' ? -(h['amount'] as int) : h['amount'] as int, sign: true), style: const TextStyle(fontWeight: FontWeight.w600)),
                ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _paid(Json c, Future<void> Function() reload) async {
    final amount = TextEditingController(text: dtInput(c['owed'] as int));
    var method = 'cash';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text(tr('{0} a payé', [c['name']])),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              MoneyField(controller: amount, label: tr('Montant reçu')),
              const SizedBox(height: Space.m),
              SegmentedButton<String>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(value: 'cash', label: Text(tr('Espèces'))),
                  ButtonSegment(value: 'card', label: Text(tr('Carte'))),
                  ButtonSegment(value: 'd17', label: Text(tr('D17'))),
                ],
                selected: {method},
                onSelectionChanged: (s) => set(() => method = s.first),
              ),
              const SizedBox(height: Space.s),
              Text(method == 'cash' ? tr('Les espèces vont dans le tiroir de la caisse du jour.') : tr('L\'argent arrive sur le compte en banque.'), style: TypeScale.small),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Annuler'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Enregistrer'))),
          ],
        ),
      ),
    );
    final value = parseDt(amount.text);
    amount.dispose();
    if (ok != true || !mounted) return;
    if (value == null || value <= 0) {
      showError(context, tr('Montant illisible'));
      return;
    }
    try {
      await SessionScope.api(context).post('/api/till/credits/${widget.id}/payment', {'amount': value, 'payment': method});
      if (!mounted) return;
      showDone(context, tr('Paiement enregistré.'));
      await reload();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _edit(Json c, Future<void> Function() reload) async {
    final phone = TextEditingController(text: c['phone'] as String? ?? '');
    final limit = TextEditingController(text: c['creditLimit'] == null ? '' : dtInput(c['creditLimit'] as int));
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(c['name'] as String),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: phone,
              keyboardType: TextInputType.phone,
              decoration: InputDecoration(labelText: tr('Téléphone')),
            ),
            const SizedBox(height: Space.m),
            MoneyField(controller: limit, label: tr('Plafond de crédit (vide : sans plafond)'), required: false),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Annuler'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Enregistrer'))),
        ],
      ),
    );
    final body = {'phone': phone.text.trim().isEmpty ? null : phone.text.trim(), 'creditLimit': limit.text.trim().isEmpty ? null : parseDt(limit.text)};
    phone.dispose();
    limit.dispose();
    if (ok != true || !mounted) return;
    try {
      await SessionScope.api(context).patch('/api/till/credits/${widget.id}', body);
      await reload();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }
}
