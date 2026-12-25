import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/trade.dart';
import '../ui/widgets.dart';

/// « Marges » : ce que rapporte chaque produit, chaque jour et chaque famille (cuisine, boissons, autres),
/// et ce qui reste du mois une fois les charges payées.
class ProfitView extends StatefulWidget {
  const ProfitView({super.key});

  @override
  State<ProfitView> createState() => _ProfitViewState();
}

class _ProfitViewState extends State<ProfitView> {
  String _month = currentMonth();
  String _by = 'products';
  String? _family;

  static String family(String f) => trade.family(f);

  Widget _line(String label, int? amount, {bool bold = false, String? sub}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: bold ? const TextStyle(fontWeight: FontWeight.w600) : null),
              if (sub != null) Text(sub, style: TypeScale.small),
            ],
          ),
        ),
        Text(
          amount == null ? '—' : dt(amount),
          style: TextStyle(fontWeight: bold ? FontWeight.w600 : FontWeight.w500, color: (amount ?? 0) < 0 ? Theme.of(context).colorScheme.error : null),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton(tooltip: tr('Mois précédent'), onPressed: () => setState(() => _month = shiftMonth(_month, -1)), icon: const Icon(Symbols.chevron_left_rounded)),
            Text(monthLabel(_month), style: TypeScale.h2),
            IconButton(tooltip: tr('Mois suivant'), onPressed: _month == currentMonth() ? null : () => setState(() => _month = shiftMonth(_month, 1)), icon: const Icon(Symbols.chevron_right_rounded)),
          ],
        ),
        Loader<Json>(
          key: ValueKey(_month),
          load: () async => await api.get('/api/reports/profit', {'month': _month}) as Json,
          builder: (context, r, reload) {
            final m = r['month'] as Json;
            final families = (r['families'] as List).cast<Json>();
            final products = (r['products'] as List).cast<Json>().where((p) => _family == null || p['family'] == _family).toList();
            final days = (r['days'] as List).cast<Json>().reversed.toList();
            final projected = m['projectedResult'] as int?;
            // Aucune recette : pas de marge ni de résultat (ils seraient faux)
            if (r['noRecipe'] == true) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final w in (r['warnings'] as List? ?? const []).cast<String>())
                    Padding(
                      padding: const EdgeInsets.only(bottom: Space.s),
                      child: Notice(trServer(w), tone: Tone.info),
                    ),
                  Surface(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(tr('Le mois'), style: TypeScale.h2),
                        const SizedBox(height: Space.xs),
                        _line(tr('Ventes (hors TVA)'), m['revenueExclTax'] as int),
                        _line(tr('Charges du mois'), -(m['charges'] as int), sub: tr('Loyer, salaires, électricité, factures de frais…')),
                        const Divider(),
                        Text((trade.hasRecipes ? tr('Vos produits les plus vendus, à mettre en recette :') : tr('Vos produits les plus vendus, à suivre en stock :')), style: const TextStyle(fontWeight: FontWeight.w600)),
                        for (final n in (r['topWithoutRecipe'] as List).cast<String>()) Text('• $n'),
                      ],
                    ),
                  ),
                ],
              );
            }
            final result = m['result'] as int;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Ce qui rend les chiffres moins sûrs, en premier
                for (final w in (r['warnings'] as List? ?? const []).cast<String>())
                  Padding(
                    padding: const EdgeInsets.only(bottom: Space.s),
                    child: Notice(trServer(w), tone: Tone.warn),
                  ),
                // Le mois : gain des produits − pertes − charges = ce qui reste
                Surface(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(tr('Le mois'), style: TypeScale.h2),
                      const SizedBox(height: Space.xs),
                      _line(tr('Ventes (hors TVA)'), m['revenueExclTax'] as int),
                      _line(tr('Coût des produits vendus'), -(m['cost'] as int)),
                      _line(tr('Marge sur les produits'), m['productMargin'] as int, bold: true),
                      if ((m['losses'] as int) != 0) _line(tr('Pertes et écarts d\'inventaire'), -(m['losses'] as int)),
                      _line(tr('Charges du mois'), -(m['charges'] as int), sub: tr('Loyer, salaires, électricité, factures de frais…')),
                      const Divider(),
                      _line(
                        r['current'] == true ? (result >= 0 ? tr('Il reste pour l\'instant') : tr('Il manque pour l\'instant')) : (result >= 0 ? tr('Il reste') : tr('Il manque')),
                        result,
                        bold: true,
                      ),
                      if (projected != null)
                        _line(
                          tr('Solde prévu en fin de mois'),
                          projected,
                          bold: true,
                          sub: tr('Si vous continuez au même rythme pendant {0} jours de vente.', [m['expectedOpenDays']]),
                        ),
                      if ((m['openDays'] as int) > 0) ...[
                        const SizedBox(height: Space.xs),
                        Text(
                          m['breakEvenSalesPerDay'] != null
                              ? tr('Pour payer les charges, il faut vendre environ {0} hors TVA par jour de vente (soit {1} de marge). Vous êtes à {2} par jour.', [
                                  dt(m['breakEvenSalesPerDay'] as int),
                                  dt(m['breakEvenPerDay'] as int),
                                  dt(m['salesPerDay'] as int),
                                ])
                              : tr('Pour payer les charges, il faut faire environ {0} de marge par jour de vente.', [dt(m['breakEvenPerDay'] as int)]),
                          style: TypeScale.small,
                        ),
                      ],
                    ],
                  ),
                ),
                if ((m['chargesDetail'] as List).isNotEmpty) ...[
                  const SizedBox(height: Space.s),
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: Text(tr('Détail des charges')),
                    children: [for (final c in (m['chargesDetail'] as List).cast<Json>()) _line(trServer(c['category'] as String), c['amount'] as int)],
                  ),
                ],
                const SizedBox(height: Space.m),
                Wrap(
                  spacing: Space.xs,
                  runSpacing: Space.xs,
                  children: [
                    FilterPill(label: tr('Par produit'), icon: Symbols.local_cafe_rounded, selected: _by == 'products', onTap: () => setState(() => _by = 'products')),
                    FilterPill(label: tr('Par jour'), icon: Symbols.today_rounded, selected: _by == 'days', onTap: () => setState(() => _by = 'days')),
                    if (trade.splitsByFamily) FilterPill(label: tr('Par famille'), icon: Symbols.category_rounded, selected: _by == 'families', onTap: () => setState(() => _by = 'families')),
                  ],
                ),
                const SizedBox(height: Space.s),
                if (_by == 'families')
                  Surface(
                    child: Column(
                      children: [
                        for (final f in families)
                          _line(
                            family(f['family'] as String),
                            f['margin'] as int,
                            bold: true,
                            sub: tr('Ventes {0} · coût {1} · marge {2} %', [dt(f['revenueExclTax'] as int), dt(f['cost'] as int), f['marginRate'] ?? '—']),
                          ),
                        if (families.isEmpty) Text(tr('Aucune vente ce mois-ci.'), style: TypeScale.small),
                      ],
                    ),
                  )
                else if (_by == 'days')
                  Surface(
                    child: Column(
                      children: [
                        for (final d in days)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 3),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(date(d['date'] as String, weekday: true), style: const TextStyle(fontWeight: FontWeight.w600)),
                                      Text(tr('Ventes {0} · marge {1}', [dt(d['revenueExclTax'] as int), dt(d['margin'] as int)]), style: TypeScale.small),
                                    ],
                                  ),
                                ),
                                StatusPill(tr('{0} après charges', [dt(d['afterCharges'] as int)]), tone: (d['afterCharges'] as int) >= 0 ? PillTone.success : PillTone.danger, dense: true),
                              ],
                            ),
                          ),
                        if (days.isEmpty) Text(tr('Aucune vente ce mois-ci.'), style: TypeScale.small),
                      ],
                    ),
                  )
                else ...[
                  if (families.length > 1 && trade.splitsByFamily)
                    Padding(
                      padding: const EdgeInsets.only(bottom: Space.s),
                      child: Wrap(
                        spacing: Space.xs,
                        children: [
                          FilterPill(label: tr('Tout'), selected: _family == null, onTap: () => setState(() => _family = null)),
                          for (final f in families) FilterPill(label: family(f['family'] as String), selected: _family == f['family'], onTap: () => setState(() => _family = f['family'] as String)),
                        ],
                      ),
                    ),
                  Surface(
                    child: Column(
                      children: [
                        for (final p in products)
                          _line(
                            p['name'] as String,
                            p['margin'] as int?,
                            sub:
                                (p['marginPerSale'] != null
                                    ? tr('{0} vendus · marge {1} par vente · {2} %', [p['quantity'], dt(p['marginPerSale'] as int), p['marginRate'] ?? '—'])
                                    : (p['soldByWeight'] == true ? tr('Vendu au poids · marge {0} %', [p['marginRate'] ?? '—']) : tr('{0} vendus', [p['quantity']]))) +
                                (p['estimated'] == true ? (trade.hasRecipes ? tr(' · sans recette : marge estimée') : tr(' · stock non suivi : marge estimée')) : ''),
                          ),
                        if (products.isEmpty) Text(tr('Aucune vente ce mois-ci.'), style: TypeScale.small),
                      ],
                    ),
                  ),
                ],
                if ((r['withoutRecipe'] as List).isNotEmpty) ...[
                  const SizedBox(height: Space.s),
                  Notice((trade.hasRecipes ? tr('Sans recette, marge estimée : {0}. Ajoutez leur recette pour un chiffre sûr.', [(r['withoutRecipe'] as List).join(', ')]) : tr('Stock non suivi, marge estimée : {0}. Activez leur suivi pour un chiffre sûr.', [(r['withoutRecipe'] as List).join(', ')])), tone: Tone.info),
                ],
                const SizedBox(height: Space.s),
                Text(trServer(r['notice'] as String), style: TypeScale.small),
              ],
            );
          },
        ),
      ],
    );
  }
}
