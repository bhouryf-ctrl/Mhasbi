import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';
import 'hr_screen.dart' show openHtmlDocument;

/// Journal de caisse et clôture Z : ce qui s'est vendu depuis la dernière clôture, les clôtures passées,
/// et chaque opération, qui ne se modifie ni ne s'efface.
class FiscalScreen extends StatefulWidget {
  const FiscalScreen({super.key});

  @override
  State<FiscalScreen> createState() => _FiscalScreenState();
}

class _FiscalScreenState extends State<FiscalScreen> {
  final _loader = GlobalKey<LoaderState<Json>>();
  Json? _check;
  final _older = <Json>[];
  bool? _more;

  static String method(String m) => switch (m) {
    'cash' => tr('Espèces'),
    'card' => tr('Carte'),
    'd17' => 'D17',
    'credit' => tr('Crédit client'),
    'partner' => tr('Facturé au partenaire'),
    _ => tr('Impayé'),
  };

  Future<void> _reload() async {
    _older.clear();
    _more = null;
    await _loader.currentState?.reload();
  }

  Future<void> _close(Json now) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Faire la clôture Z n° {0} ?', [now['number']])),
        content: Text(tr('{0} de ventes. Après la clôture, le paiement de ces tickets ne change plus ; un ticket faux s\'annule avec un motif.', [dt(now['net'] as int)])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Pas maintenant'))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Clôturer'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      final z = await SessionScope.api(context).post('/api/fiscal/close', {}) as Json;
      if (!mounted) return;
      await _reload();
      if (mounted) await _print(z);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _print(Json z) async {
    try {
      final bytes = await SessionScope.api(context).bytes('/api/fiscal/closings/${z['seq']}/ticket');
      await openHtmlDocument(bytes, 'cloture-z-${z['number']}.html');
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _verify() async {
    try {
      final r = await SessionScope.api(context).get('/api/fiscal/verify') as Json;
      if (mounted) setState(() => _check = r);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _loadOlder(int before) async {
    try {
      final r = await SessionScope.api(context).get('/api/fiscal', {'before': '$before'}) as Json;
      if (mounted) {
        setState(() {
          _older.addAll((r['entries'] as List).cast<Json>());
          _more = r['more'] == true;
        });
      }
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    return Scaffold(
      appBar: backBar(context),
      body: Loader<Json>(
        key: _loader,
        load: () async => await SessionScope.api(context).get('/api/fiscal') as Json,
        builder: (context, d, reload) {
          final now = d['current'] as Json;
          final closings = (d['closings'] as List).cast<Json>();
          final entries = [...(d['entries'] as List).cast<Json>(), ..._older];
          final methods = now['methods'] is Json ? now['methods'] as Json : const <String, dynamic>{};
          final open = (now['entries'] as int) > 0;
          final check = _check;
          return PageBody(
            children: [
              PageHeader(
                title: tr('Journal de caisse (Z)'),
                subtitle: tr('Chaque vente, annulation et correction reste écrite, dans l\'ordre'),
                actions: [
                  OutlinedButton.icon(onPressed: _verify, icon: const Icon(Symbols.verified_user_rounded, size: 18), label: Text(tr('Vérifier le journal'))),
                  FilledButton.icon(onPressed: open ? () => _close(now) : null, icon: const Icon(Symbols.lock_clock_rounded, size: 18), label: Text(tr('Clôture Z'))),
                ],
              ),
              const SizedBox(height: Space.s),
              Notice(tr('Rapport de gestion : Mhasbi n\'est pas encore une caisse homologuée NACEF, ses tickets restent non fiscaux.'), tone: Tone.info, icon: Symbols.info_rounded),
              if (check != null)
                Notice(
                  check['ok'] == true ? tr('Journal intact : {0} opérations vérifiées, aucune modifiée.', [check['count']]) : (check['problems'] as List).cast<String>().map(trServer).join(' '),
                  tone: check['ok'] == true ? Tone.ok : Tone.danger,
                  icon: check['ok'] == true ? Symbols.verified_rounded : Symbols.gpp_bad_rounded,
                ),
              KpiStrip(
                items: [
                  Kpi(
                    label: tr('Depuis la dernière clôture'),
                    money: now['net'] as int,
                    big: true,
                    icon: Symbols.point_of_sale_rounded,
                    note: now['from'] == null ? tr('aucune vente') : tr('depuis le {0}', [dateTime(now['from'] as String)]),
                  ),
                  Kpi(label: tr('Tickets'), value: '${now['salesCount']}', icon: Symbols.receipt_rounded, note: tr('{0} de ventes', [dt(now['sales'] as int)])),
                  Kpi(
                    label: tr('Annulations'),
                    value: '${now['cancelledCount']}',
                    icon: Symbols.cancel_rounded,
                    tone: (now['cancelledCount'] as int) > 0 ? PillTone.warning : PillTone.neutral,
                    note: dt(now['cancelled'] as int),
                  ),
                ],
              ),
              TwoPane(
                main: [
                  Text(tr('Journal'), style: TypeScale.h2),
                  const SizedBox(height: Space.s),
                  RowsCard(
                    empty: tr('Les ventes de la caisse et des tables s\'écrivent ici toutes seules.'),
                    children: [
                      for (final e in entries)
                        InfoRow(
                          label: [trServer(e['label'] as String), if (e['document'] != null) ltr(e['document'] as String)].join(' · '),
                          sub: [
                            '${tr('n° {0}', [e['seq']])} · ${dateTime(e['at'] as String)}',
                            if (e['by'] != null) e['by'],
                            if (e['reason'] != null) trServer(e['reason'] as String),
                          ].join(' · '),
                          value: e['amount'] == 0 ? null : dt(e['amount'] as int, sign: true),
                          valueColor: (e['amount'] as int) < 0 ? p.dangerInk : null,
                        ),
                    ],
                  ),
                  if (_more ?? d['more'] == true) TextButton(onPressed: () => _loadOlder(entries.last['seq'] as int), child: Text(tr('Opérations plus anciennes'))),
                ],
                side: [
                  if (methods.isNotEmpty)
                    SideCard(
                      title: tr('Par paiement'),
                      icon: Symbols.payments_rounded,
                      children: [for (final m in methods.entries) InfoRow(label: method(m.key), value: dt(m.value as int))],
                    ),
                  SideCard(
                    title: tr('Clôtures passées'),
                    icon: Symbols.lock_rounded,
                    children: [
                      if (closings.isEmpty) Text(tr('Aucune pour l\'instant. Faites-en une à la fin de chaque journée.'), style: TypeScale.small),
                      for (final z in closings.take(15)) InfoRow(label: tr('Z n° {0}', [z['number']]), sub: dateTime(z['closedAt'] as String), value: dt(z['net'] as int), onTap: () => _print(z)),
                    ],
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}
