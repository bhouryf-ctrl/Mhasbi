import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';

/// Ouvre un écran de fonctionnalité, ou les formules quand elle n'est pas comprise dans l'abonnement.
Future<T?> openFeature<T>(BuildContext context, String feature, Widget screen) {
  final me = SessionScope.of(context).me;
  final target = (me?.has(feature) ?? true) ? screen : SubscriptionScreen(feature: feature);
  return Navigator.push<T>(context, MaterialPageRoute(builder: (_) => target));
}

/// L'écran demandé, ou les formules si la fonctionnalité n'est pas ouverte.
Widget gatedScreen(BuildContext context, String feature, Widget screen) => (SessionScope.of(context).me?.has(feature) ?? true) ? screen : SubscriptionScreen(feature: feature);

/// Petit cadenas à côté d'une fonction hors formule.
class LockMark extends StatelessWidget {
  const LockMark({super.key, this.color});

  final Color? color;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tr('Dans une autre formule'),
    child: Icon(Icons.lock_outline, size: 15, color: color ?? AppColors.goldDark),
  );
}

/// Bandeau du tableau de bord : essai ou abonnement qui se termine, demande en attente.
class SubscriptionBanner extends StatelessWidget {
  const SubscriptionBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final me = SessionScope.of(context).me;
    final s = me?.subscription;
    if (me == null || !me.isOwner || s == null || !s.needsAttention) return const SizedBox.shrink();
    final String text;
    final Tone tone;
    if (s.pendingRequest) {
      text = tr('Demande d\'abonnement envoyée : elle sera activée dès réception du paiement.');
      tone = Tone.info;
    } else if (!s.active) {
      text = s.trial
          ? tr('Votre essai gratuit est terminé. Choisissez une formule pour retrouver toutes les fonctionnalités.')
          : tr('Votre abonnement est terminé. Renouvelez-le pour retrouver toutes les fonctionnalités.');
      tone = Tone.danger;
    } else {
      text = s.trial
          ? tr('Essai gratuit : encore {0} jour(s). Choisissez votre formule.', [s.daysLeft])
          : tr('Votre formule {0} se termine dans {1} jour(s). Pensez à la renouveler.', [trServer(s.planName), s.daysLeft]);
      tone = Tone.warn;
    }
    return Notice(
      text,
      tone: tone,
      icon: Icons.workspace_premium_outlined,
      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SubscriptionScreen())),
    );
  }
}

/// Abonnement (propriétaire) : formule en cours, les trois formules, demande avec le moyen de paiement.
class SubscriptionScreen extends StatefulWidget {
  const SubscriptionScreen({super.key, this.feature});

  /// Fonctionnalité qui a amené ici (cadenas) : sa formule est mise en avant.
  final String? feature;

  @override
  State<SubscriptionScreen> createState() => _SubscriptionScreenState();
}

class _SubscriptionScreenState extends State<SubscriptionScreen> {
  final _loader = GlobalKey<LoaderState<Json>>();
  bool _yearly = false;

  Future<void> _reload() async {
    await _loader.currentState?.reload();
    if (mounted) await SessionScope.of(context).refreshMe();
  }

  Future<void> _choose(Json data, Json plan) async {
    final sent = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _RequestSheet(plan: plan, yearly: _yearly, methods: (data['methods'] as List).cast<Json>(), instructions: data['paymentInstructions'] as String? ?? ''),
    );
    if (sent == true) {
      await _reload();
      if (mounted) showDone(context, tr('Demande envoyée. Votre formule sera activée dès réception du paiement.'));
    }
  }

  Future<void> _cancel(Json request) async {
    try {
      await SessionScope.api(context).delete('/api/subscription/requests/${request['id']}');
      await _reload();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    final owner = SessionScope.of(context).me?.isOwner ?? false;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Abonnement'))),
      body: !owner
          ? ScreenList(
              children: [
                Notice(tr('Cette fonctionnalité n\'est pas comprise dans la formule de l\'établissement. Le propriétaire peut changer de formule.'), tone: Tone.info, icon: Icons.lock_outline),
              ],
            )
          : Loader<Json>(
              key: _loader,
              load: () async => await api.get('/api/subscription') as Json,
              builder: (context, data, reload) {
                final current = Subscription.fromJson(data['current'] as Json);
                final plans = (data['plans'] as List).cast<Json>();
                final labels = {for (final f in (data['features'] as List).cast<Json>()) f['key'] as String: f};
                final requests = (data['requests'] as List).cast<Json>();
                final pending = requests.where((r) => r['status'] == 'pending').firstOrNull;
                // Formule mise en avant : celle qui ouvre la fonction demandée, sinon celle du milieu
                final highlighted = widget.feature != null
                    ? plans.firstWhere((p) => (p['features'] as List).contains(widget.feature), orElse: () => plans.last)['code']
                    : plans[plans.length ~/ 2]['code'];
                final wide = isWide(context);
                final cards = [
                  for (final p in plans)
                    _PlanCard(
                      plan: p,
                      labels: labels,
                      yearly: _yearly,
                      current: current.active && !current.trial && current.plan == p['code'],
                      highlighted: p['code'] == highlighted,
                      onChoose: pending == null ? () => _choose(data, p) : null,
                    ),
                ];
                return ScreenList(
                  maxWidth: 1100,
                  children: [
                    if (widget.feature != null && labels[widget.feature] != null)
                      Notice(
                        tr('« {0} » est comprise dans la formule {1}.', [
                          trServer(labels[widget.feature]!['label'] as String),
                          trServer(plans.firstWhere((p) => p['code'] == highlighted)['name'] as String),
                        ]),
                        tone: Tone.info,
                        icon: Icons.lock_open_outlined,
                      ),
                    _CurrentCard(current: current),
                    if (pending != null) _PendingCard(request: pending, instructions: data['paymentInstructions'] as String? ?? '', onCancel: () => _cancel(pending)),
                    SectionTitle(
                      tr('Les formules'),
                      trailing: SegmentedButton<bool>(
                        showSelectedIcon: false,
                        segments: [
                          ButtonSegment(value: false, label: Text(tr('Au mois'))),
                          ButtonSegment(value: true, label: Text(tr('À l\'année'))),
                        ],
                        selected: {_yearly},
                        onSelectionChanged: (v) => setState(() => _yearly = v.first),
                      ),
                    ),
                    if (_yearly)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                          tr('À l\'année : deux mois offerts.'),
                          style: TextStyle(color: AppColors.ok, fontWeight: FontWeight.w600),
                        ),
                      ),
                    if (wide)
                      IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final (i, c) in cards.indexed) ...[if (i > 0) const SizedBox(width: 12), Expanded(child: c)],
                          ],
                        ),
                      )
                    else
                      for (final c in cards) Padding(padding: const EdgeInsets.only(bottom: 12), child: c),
                    const SizedBox(height: 8),
                    Text(
                      tr('Stock, factures, clôtures et tableau de bord sont compris dans toutes les formules. Paiement par virement, D17 ou en espèces : la formule est activée dès réception.'),
                      style: TextStyle(color: AppColors.muted, fontSize: 13),
                    ),
                    if (requests.any((r) => r['status'] != 'pending')) ...[SectionTitle(tr('Historique')), for (final r in requests.where((r) => r['status'] != 'pending')) _HistoryRow(request: r)],
                  ],
                );
              },
            ),
    );
  }
}

class _CurrentCard extends StatelessWidget {
  const _CurrentCard({required this.current});

  final Subscription current;

  @override
  Widget build(BuildContext context) {
    final String title;
    final String sub;
    if (!current.active) {
      title = current.trial ? tr('Essai gratuit terminé') : tr('Aucune formule en cours');
      sub = tr('Seuls le stock, les factures, les clôtures et le tableau de bord restent ouverts.');
    } else if (current.trial) {
      title = tr('Essai gratuit · toutes les fonctionnalités');
      sub = tr('Jusqu\'au {0} · encore {1} jour(s)', [date(current.endsOn), current.daysLeft]);
    } else {
      title = tr('Formule {0}', [trServer(current.planName)]);
      sub = tr('Jusqu\'au {0} · encore {1} jour(s)', [date(current.endsOn), current.daysLeft]);
    }
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: AppColors.navy, borderRadius: BorderRadius.circular(10)),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(color: AppColors.gold, borderRadius: BorderRadius.circular(10)),
            child: const Icon(Icons.workspace_premium_outlined, color: AppColors.navy),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 16),
                ),
                const SizedBox(height: 4),
                Text(sub, style: const TextStyle(color: Color(0xD9FFFFFF), fontSize: 13)),
                if (current.nextText != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    current.nextText!,
                    style: const TextStyle(color: AppColors.gold, fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PlanCard extends StatelessWidget {
  const _PlanCard({required this.plan, required this.labels, required this.yearly, required this.current, required this.highlighted, required this.onChoose});

  final Json plan;
  final Map<String, Json> labels;
  final bool yearly;
  final bool current;
  final bool highlighted;
  final VoidCallback? onChoose;

  @override
  Widget build(BuildContext context) {
    final included = (plan['features'] as List).cast<String>().toSet();
    final price = (yearly ? plan['yearlyPrice'] : plan['monthlyPrice']) as int;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: highlighted ? AppColors.gold : AppColors.line, width: highlighted ? 2 : 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  trServer(plan['name'] as String),
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppColors.navy),
                ),
              ),
              if (current) Badge2(tr('Formule actuelle'), tone: Tone.ok) else if (highlighted) Badge2(tr('Recommandée'), tone: Tone.warn),
            ],
          ),
          const SizedBox(height: 6),
          Text(trServer(plan['tagline'] as String), style: TextStyle(color: AppColors.muted, fontSize: 13)),
          const SizedBox(height: 12),
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: dt(price),
                  style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: AppColors.text),
                ),
                TextSpan(
                  text: yearly ? tr(' / an') : tr(' / mois'),
                  style: TextStyle(color: AppColors.muted),
                ),
              ],
            ),
          ),
          if (yearly) Text(tr('soit {0} par mois', [dt((price / 12).round())]), style: TextStyle(color: AppColors.muted, fontSize: 12)),
          const SizedBox(height: 12),
          for (final entry in labels.entries)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  Icon(included.contains(entry.key) ? Icons.check_circle : Icons.remove_circle_outline, size: 18, color: included.contains(entry.key) ? AppColors.ok : AppColors.line),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(trServer(entry.value['label'] as String), style: TextStyle(fontSize: 13.5, color: included.contains(entry.key) ? AppColors.text : AppColors.muted)),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: highlighted
                ? FilledButton(onPressed: onChoose, child: Text(current ? tr('Renouveler') : tr('Choisir {0}', [trServer(plan['name'] as String)])))
                : OutlinedButton(onPressed: onChoose, child: Text(current ? tr('Renouveler') : tr('Choisir {0}', [trServer(plan['name'] as String)]))),
          ),
        ],
      ),
    );
  }
}

class _PendingCard extends StatelessWidget {
  const _PendingCard({required this.request, required this.instructions, required this.onCancel});

  final Json request;
  final String instructions;
  final Future<void> Function() onCancel;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(top: 12),
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(color: AppColors.accentSoft, borderRadius: BorderRadius.circular(10)),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.hourglass_top, color: AppColors.accent, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                tr('Demande en attente du paiement'),
                style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.accent),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          tr('Formule {0} · {1} · {2} à régler par {3}', [
            trServer(request['planName'] as String),
            request['period'] == 'year' ? tr('un an') : tr('un mois'),
            dt(request['amount'] as int),
            trServer(request['methodLabel'] as String),
          ]),
        ),
        if (instructions.trim().isNotEmpty) ...[const SizedBox(height: 10), _Instructions(text: instructions)],
        const SizedBox(height: 8),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: TextButton(onPressed: onCancel, child: Text(tr('Annuler la demande'))),
        ),
      ],
    ),
  );
}

class _Instructions extends StatelessWidget {
  const _Instructions({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: AppColors.card,
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: AppColors.line),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: SelectableText(text, style: const TextStyle(height: 1.4))),
        IconButton(
          tooltip: tr('Copier'),
          icon: const Icon(Icons.copy, size: 18),
          onPressed: () {
            Clipboard.setData(ClipboardData(text: text));
            showDone(context, tr('Copié.'));
          },
        ),
      ],
    ),
  );
}

class _HistoryRow extends StatelessWidget {
  const _HistoryRow({required this.request});

  final Json request;

  @override
  Widget build(BuildContext context) {
    final (label, tone) = switch (request['status']) {
      'confirmed' => (tr('Activée'), Tone.ok),
      'rejected' => (tr('Refusée'), Tone.danger),
      _ => (tr('Annulée'), Tone.info),
    };
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.line),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tr('Formule {0} · {1}', [trServer(request['planName'] as String), request['period'] == 'year' ? tr('un an') : tr('un mois')]),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                Text(
                  '${date((request['createdAt'] as String).substring(0, 10))} · ${dt(request['amount'] as int)} · ${trServer(request['methodLabel'] as String)}',
                  style: TextStyle(color: AppColors.muted, fontSize: 12.5),
                ),
                if (request['note'] != null) Text(request['note'] as String, style: TextStyle(color: AppColors.danger, fontSize: 12.5)),
              ],
            ),
          ),
          Badge2(label, tone: tone),
        ],
      ),
    );
  }
}

/// Choix du moyen de paiement et envoi de la demande.
class _RequestSheet extends StatefulWidget {
  const _RequestSheet({required this.plan, required this.yearly, required this.methods, required this.instructions});

  final Json plan;
  final bool yearly;
  final List<Json> methods;
  final String instructions;

  @override
  State<_RequestSheet> createState() => _RequestSheetState();
}

class _RequestSheetState extends State<_RequestSheet> {
  late String _method = widget.methods.first['key'] as String;
  final _reference = TextEditingController();

  @override
  void dispose() {
    _reference.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    try {
      await SessionScope.api(context)
          .post('/api/subscription/requests', {'plan': widget.plan['code'], 'period': widget.yearly ? 'year' : 'month', 'method': _method, 'reference': _reference.text.trim()});
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final price = (widget.yearly ? widget.plan['yearlyPrice'] : widget.plan['monthlyPrice']) as int;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr('Formule {0}', [trServer(widget.plan['name'] as String)]),
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: AppColors.navy),
            ),
            const SizedBox(height: 4),
            Text(tr('{0} pour {1}', [dt(price), widget.yearly ? tr('un an') : tr('un mois')]), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            SectionTitle(tr('Moyen de paiement')),
            RadioGroup<String>(
              groupValue: _method,
              onChanged: (v) => setState(() => _method = v ?? _method),
              child: Column(
                children: [for (final m in widget.methods) RadioListTile<String>(value: m['key'] as String, title: Text(trServer(m['label'] as String)), contentPadding: EdgeInsets.zero, dense: true)],
              ),
            ),
            if (widget.instructions.trim().isNotEmpty) ...[const SizedBox(height: 8), _Instructions(text: widget.instructions)],
            const SizedBox(height: 12),
            TextField(
              controller: _reference,
              maxLength: 200,
              decoration: InputDecoration(labelText: tr('Référence du paiement (facultatif)'), helperText: tr('Numéro du virement ou de la transaction D17, si vous avez déjà payé')),
            ),
            const SizedBox(height: 12),
            ActionButton(label: tr('Envoyer la demande'), icon: Icons.send, onPressed: _send),
            const SizedBox(height: 8),
            Text(tr('La formule est activée dès réception du paiement. Vous gardez l\'accès actuel en attendant.'), style: TextStyle(color: AppColors.muted, fontSize: 12.5)),
          ],
        ),
      ),
    );
  }
}
