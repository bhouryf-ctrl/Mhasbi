import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';

/// Back-office de l'éditeur : les établissements (formule, fonctionnalités), les demandes d'abonnement
/// à valider une fois le paiement reçu, les formules et les coordonnées de paiement.
class AdminScreen extends StatefulWidget {
  const AdminScreen({super.key});

  @override
  State<AdminScreen> createState() => _AdminScreenState();
}

class _AdminScreenState extends State<AdminScreen> {
  Json? _data;
  List<Json> _requests = const [];
  String _search = '';
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final api = SessionScope.api(context);
      final data = await api.get('/api/admin/cafes') as Json;
      final requests = (await api.get('/api/admin/requests') as List).cast<Json>();
      if (!mounted) return;
      setState(() => (_data = data, _requests = requests, _error = null));
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  List<Json> get _features => (_data!['features'] as List).cast<Json>();
  List<Json> get _plans => (_data!['plans'] as List).cast<Json>();

  Future<void> _patch(Json cafe, Json body) async {
    try {
      final result = await SessionScope.api(context).patch('/api/admin/cafes/${cafe['id']}', body) as Json;
      if (mounted) setState(() => (cafe['features'] = result['features'], cafe['subscription'] = result['subscription']));
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  /// Aide client : mot de passe provisoire pour un propriétaire qui a oublié le sien.
  Future<void> _ownerPassword(Json cafe) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Nouveau mot de passe pour {0} ?', [cafe['name']])),
        content: Text(tr('Un mot de passe provisoire est créé, à dicter au propriétaire. Il en choisira un autre à la connexion. Ses appareils seront déconnectés.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Annuler'))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Créer'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      final result = await SessionScope.api(context).post('/api/admin/cafes/${cafe['id']}/owner-password') as Json;
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(tr('Mot de passe provisoire')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(result['email'] as String),
              const SizedBox(height: 12),
              SelectableText(result['temporaryPassword'] as String, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w600, letterSpacing: 1)),
            ],
          ),
          actions: [FilledButton(onPressed: () => Navigator.pop(context), child: Text(tr('Terminé')))],
        ),
      );
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  /// Changer l'activité : choisir, voir ce qui s'ouvre et ce qui se ferme, puis confirmer.
  Future<void> _changeActivity(Json cafe) async {
    final api = SessionScope.api(context);
    final to = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(tr('Changer l\'activité')),
        children: [
          for (final a in (_data!['businessTypes'] as List).cast<Json>())
            if (a['value'] != cafe['businessType'])
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, a['value'] as String),
                child: Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(trServer(a['label'] as String))),
              ),
        ],
      ),
    );
    if (to == null || !mounted) return;
    try {
      final preview = await api.get('/api/admin/cafes/${cafe['id']}/activity', {'to': to}) as Json;
      if (!mounted) return;
      final ok = await showDialog<bool>(
        context: context,
        builder: (_) => _ActivityPreview(name: cafe['name'] as String, preview: preview),
      );
      if (ok != true || !mounted) return;
      final result = await api.put('/api/admin/cafes/${cafe['id']}/activity', {'businessType': to, 'from': preview['from'], 'confirmed': true}) as Json;
      if (!mounted) return;
      setState(() => cafe.addAll(result['cafe'] as Json));
      showDone(context, tr('Activité changée.'));
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _toggle(Json cafe, String key, bool open) async {
    final closed = (cafe['closedFeatures'] as List).cast<String>().toList();
    setState(() => cafe['closedFeatures'] = open ? (closed..remove(key)) : [...closed, key]);
    await _patch(cafe, {
      'features': {key: open},
    });
  }

  Future<void> _editPlan(Json cafe) async {
    final s = cafe['subscription'] as Json;
    String? plan = s['plan'] as String?;
    String? endsOn = s['endsOn'] as String?;
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialog) => AlertDialog(
          title: Text(tr('Formule de {0}', [cafe['name']])),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String?>(
                  initialValue: plan,
                  decoration: InputDecoration(labelText: tr('Formule')),
                  items: [
                    DropdownMenuItem(value: null, child: Text(tr('Aucune'))),
                    for (final p in _plans) DropdownMenuItem(value: p['code'] as String, child: Text(trServer(p['name'] as String))),
                  ],
                  onChanged: (v) => setDialog(() => plan = v),
                ),
                const SizedBox(height: 12),
                DateField(label: tr('Dernier jour couvert'), value: endsOn, onChanged: (v) => setDialog(() => endsOn = v)),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Annuler'))),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Enregistrer'))),
          ],
        ),
      ),
    );
    if (saved == true) await _patch(cafe, {'plan': plan, 'planEndsOn': endsOn});
  }

  Future<void> _decide(Json request, bool confirm) async {
    String? note;
    if (!confirm) {
      final controller = TextEditingController();
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(tr('Refuser la demande')),
          content: TextField(
            controller: controller,
            maxLength: 200,
            decoration: InputDecoration(labelText: tr('Motif, montré au propriétaire (facultatif)')),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Annuler'))),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Refuser'))),
          ],
        ),
      );
      note = controller.text.trim();
      controller.dispose();
      if (ok != true) return;
    }
    if (!mounted) return;
    try {
      final api = SessionScope.api(context);
      await api.post('/api/admin/requests/${request['id']}/${confirm ? 'confirm' : 'reject'}', confirm ? null : {'note': note});
      await _load();
      if (mounted) showDone(context, confirm ? tr('Paiement confirmé : la formule est activée.') : tr('Demande refusée.'));
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    final pending = _requests.where((r) => r['status'] == 'pending').length;
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: Row(
            children: [
              Image.asset('assets/logo.png', width: 30, height: 30, semanticLabel: 'Logo Mhasbi'),
              const SizedBox(width: 10),
              Flexible(child: Text(tr('Back-office Mhasbi'), overflow: TextOverflow.ellipsis)),
            ],
          ),
          actions: [
            IconButton(tooltip: tr('Actualiser'), onPressed: _load, icon: const Icon(Symbols.refresh_rounded)),
            IconButton(tooltip: tr('Se déconnecter'), onPressed: session.logout, icon: const Icon(Symbols.logout_rounded)),
          ],
          bottom: TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              Tab(text: tr('Établissements')),
              Tab(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(tr('Demandes')),
                    if (pending > 0) ...[const SizedBox(width: 6), Badge(label: Text('$pending'))],
                  ],
                ),
              ),
              Tab(text: tr('Formules et paiement')),
            ],
          ),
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
            : _data == null
            ? const Center(child: CircularProgressIndicator())
            : TabBarView(
                children: [
                  _cafesTab(),
                  _requestsTab(),
                  _PlansTab(
                    plans: _plans,
                    features: _features,
                    activities: (_data!['businessTypes'] as List? ?? const []).cast<Json>(),
                    instructions: _data!['paymentInstructions'] as String? ?? '',
                    planReading: _data!['floorPlanReading'] as Json? ?? const {},
                    onSaved: _load,
                  ),
                ],
              ),
      ),
    );
  }

  Widget _cafesTab() {
    final cafes = (_data!['cafes'] as List).cast<Json>().where((c) {
      final q = _search.trim().toLowerCase();
      return q.isEmpty || '${c['name']} ${c['owner'] ?? ''}'.toLowerCase().contains(q);
    }).toList();
    return ScreenList(
      maxWidth: 980,
      children: [
        Text(
          tr('Formule de chaque établissement, et fonctionnalités à fermer quelle que soit la formule. Une fonction fermée disparaît de son application.'),
          style: TextStyle(color: AppColors.muted),
        ),
        const SizedBox(height: 12),
        TextField(
          decoration: InputDecoration(prefixIcon: const Icon(Symbols.search_rounded), hintText: tr('Rechercher un établissement ou un e-mail')),
          onChanged: (v) => setState(() => _search = v),
        ),
        const SizedBox(height: 12),
        Text(tr('{0} établissement(s)', [cafes.length]), style: const TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        for (final cafe in cafes)
          _CafeCard(
            cafe: cafe,
            features: _features,
            onToggle: (key, open) => _toggle(cafe, key, open),
            onEditPlan: () => _editPlan(cafe),
            onOwnerPassword: () => _ownerPassword(cafe),
            onChangeActivity: () => _changeActivity(cafe),
          ),
      ],
    );
  }

  Widget _requestsTab() {
    final pending = _requests.where((r) => r['status'] == 'pending').toList();
    final done = _requests.where((r) => r['status'] != 'pending').toList();
    return ScreenList(
      maxWidth: 980,
      children: [
        Text(tr('Quand le paiement est reçu, confirmez la demande : la formule est activée pour la durée payée.'), style: TextStyle(color: AppColors.muted)),
        SectionTitle(tr('À traiter')),
        if (pending.isEmpty) Notice(tr('Aucune demande en attente.'), tone: Tone.ok),
        for (final r in pending) _RequestCard(request: r, onConfirm: () => _decide(r, true), onReject: () => _decide(r, false)),
        if (done.isNotEmpty) ...[SectionTitle(tr('Historique')), for (final r in done) _RequestCard(request: r)],
      ],
    );
  }
}

/// Résumé d'abonnement d'un établissement : texte et couleur du badge.
(String, Tone) _status(Json s) {
  if (s['plan'] == null) return (tr('Aucune formule'), Tone.danger);
  if (s['active'] != true) return (tr('{0} · terminée', [trServer(s['planName'] as String?)]), Tone.danger);
  final label = s['trial'] == true ? tr('Essai') : trServer(s['planName'] as String?);
  final next = s['next'] as Json?;
  final now = tr('{0} · jusqu\'au {1}', [label, date(s['endsOn'] as String?)]);
  if (next != null) return ('$now · ${tr('puis {0}', [trServer(next['planName'] as String?)])}', Tone.ok);
  return (now, (s['daysLeft'] as int? ?? 0) <= 7 ? Tone.warn : Tone.ok);
}

class _CafeCard extends StatelessWidget {
  const _CafeCard({required this.cafe, required this.features, required this.onToggle, required this.onEditPlan, required this.onOwnerPassword, required this.onChangeActivity});

  final Json cafe;
  final List<Json> features;
  final void Function(String key, bool open) onToggle;
  final VoidCallback onEditPlan;
  final VoidCallback onOwnerPassword;
  final VoidCallback onChangeActivity;

  @override
  Widget build(BuildContext context) {
    final effective = (cafe['features'] as Map).cast<String, bool>();
    final closed = (cafe['closedFeatures'] as List).cast<String>().toSet();
    final subscription = cafe['subscription'] as Json;
    final (status, tone) = _status(subscription);
    // Une fonction qui n'existe pas pour cette activité n'est ni montrée ni ouvrable
    final existing = [
      for (final f in features)
        if ((f['activities'] as List).contains(cafe['businessType'])) f,
    ];
    final count = existing.where((f) => effective[f['key']] == true).length;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: ExpansionTile(
        leading: const Icon(Symbols.storefront_rounded),
        title: Text(cafe['name'] as String, style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${trServer(cafe['businessTypeLabel'] as String? ?? '')} · ${breakableEmail(cafe['owner'] as String? ?? tr('sans propriétaire'))} · '
              '${tr('{0} compte(s)', [cafe['accounts']])} · ${tr('depuis le {0}', [date(cafe['createdAt'] as String?)])}',
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                Badge2(status, tone: tone),
                if (subscription['pendingRequest'] == true) Badge2(tr('Demande en attente'), tone: Tone.info),
              ],
            ),
          ],
        ),
        trailing: Chip(label: Text(tr('{0} fonctions sur {1}', [count, existing.length]))),
        childrenPadding: const EdgeInsets.only(bottom: 8),
        children: [
          ListTile(
            leading: const Icon(Symbols.workspace_premium_rounded),
            title: Text(tr('Formule')),
            subtitle: Text(status),
            // Taille fixe : le thème donne aux boutons toute la largeur, ce qui écraserait le texte
            trailing: OutlinedButton(
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 40)),
              onPressed: onEditPlan,
              child: Text(tr('Modifier')),
            ),
          ),
          ListTile(
            leading: const Icon(Symbols.category_rounded),
            title: Text(tr('Activité')),
            subtitle: Text(trServer(cafe['businessTypeLabel'] as String? ?? '')),
            trailing: OutlinedButton(
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 40)),
              onPressed: onChangeActivity,
              child: Text(tr('Changer')),
            ),
          ),
          ListTile(
            leading: const Icon(Symbols.support_agent_rounded),
            title: Text(tr('Aide client')),
            subtitle: Text(tr('Le propriétaire a oublié son mot de passe')),
            trailing: OutlinedButton(
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 40)),
              onPressed: cafe['owner'] == null ? null : onOwnerPassword,
              child: Text(tr('Nouveau mot de passe')),
            ),
          ),
          const Divider(height: 1),
          for (final f in existing)
            SwitchListTile(
              value: !closed.contains(f['key']),
              onChanged: (v) => onToggle(f['key'] as String, v),
              title: Text(trServer(f['label'] as String)),
              subtitle: Text(!closed.contains(f['key']) && effective[f['key']] != true ? '${trServer(f['description'] as String)} · ${tr('hors formule')}' : trServer(f['description'] as String)),
            ),
        ],
      ),
    );
  }
}

/// Ce que le changement d'activité ouvre, ferme et coûte, avant de confirmer.
class _ActivityPreview extends StatelessWidget {
  const _ActivityPreview({required this.name, required this.preview});

  final String name;
  final Json preview;

  @override
  Widget build(BuildContext context) {
    final opens = (preview['opens'] as List).cast<String>();
    final closes = (preview['closes'] as List).cast<String>();
    final before = preview['priceBefore'] as Json?;
    final after = preview['priceAfter'] as Json?;
    final upcoming = preview['upcomingReservations'] as int? ?? 0;
    String price(Json p) => tr('{0} par mois, {1} par an', [dt(p['month'] as int), dt(p['year'] as int)]);
    Widget block(String title, List<String> lines) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionTitle(title),
        for (final line in lines) Padding(padding: const EdgeInsets.only(bottom: 4), child: Text(line)),
      ],
    );
    return AlertDialog(
      title: Text(tr('Changer l\'activité de {0} ?', [name])),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('${tr('Avant : {0}', [trServer(preview['fromLabel'] as String)])}\n${tr('Après : {0}', [trServer(preview['toLabel'] as String)])}'),
              block(tr('Fonctions ouvertes'), [if (opens.isEmpty) tr('Aucune') else for (final f in opens) trServer(f)]),
              block(tr('Fonctions fermées'), [if (closes.isEmpty) tr('Aucune') else for (final f in closes) trServer(f)]),
              if (after != null)
                block(tr('Prix de la formule'), [
                  if (before != null) tr('Avant : {0}', [price(before)]),
                  tr('Après : {0}', [price(after)]),
                  if (preview['planOffered'] == false) tr('Cette formule n\'est pas proposée pour la nouvelle activité.'),
                  tr('La période déjà payée ne change pas. Le nouveau prix s\'applique au prochain paiement.'),
                ]),
              if (upcoming > 0) ...[
                const SizedBox(height: 12),
                Notice(tr('Réservations à venir : {0}. Elles restent enregistrées.', [upcoming]), tone: Tone.warn),
              ],
              const SizedBox(height: 12),
              Text(tr('Les articles, les catégories et les ventes ne changent pas.'), style: TextStyle(color: AppColors.muted)),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Annuler'))),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Changer l\'activité'))),
      ],
    );
  }
}

class _RequestCard extends StatelessWidget {
  const _RequestCard({required this.request, this.onConfirm, this.onReject});

  final Json request;
  final Future<void> Function()? onConfirm;
  final VoidCallback? onReject;

  @override
  Widget build(BuildContext context) {
    final (label, tone) = switch (request['status']) {
      'pending' => (tr('En attente'), Tone.warn),
      'confirmed' => (tr('Activée'), Tone.ok),
      'rejected' => (tr('Refusée'), Tone.danger),
      _ => (tr('Annulée'), Tone.info),
    };
    final reference = request['reference'] as String?;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(request['cafe'] as String, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
                ),
                Badge2(label, tone: tone),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              tr('Formule {0} · {1} · {2} par {3}', [
                trServer(request['planName'] as String),
                request['period'] == 'year' ? tr('un an') : tr('un mois'),
                dt(request['amount'] as int),
                trServer(request['methodLabel'] as String),
              ]),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            Text(
              '${date((request['createdAt'] as String).substring(0, 10))} · ${breakableEmail(request['requestedBy'] as String)}${reference == null ? '' : ' · ${tr('Réf. {0}', [reference])}'}',
              style: TextStyle(color: AppColors.muted, fontSize: 13),
            ),
            if (request['note'] != null) Text(request['note'] as String, style: TextStyle(color: AppColors.danger, fontSize: 13)),
            if (onConfirm != null) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  // Bouton grisé pendant l'envoi : un double appui ne relance pas l'activation
                  ActionButton(label: tr('Paiement reçu : activer'), icon: Symbols.check_rounded, onPressed: onConfirm),
                  OutlinedButton(onPressed: onReject, child: Text(tr('Refuser'))),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Formules (prix, fonctionnalités) et coordonnées de paiement montrées aux propriétaires.
class _PlansTab extends StatefulWidget {
  const _PlansTab({required this.plans, required this.features, required this.activities, required this.instructions, required this.planReading, required this.onSaved});

  final List<Json> plans;
  final List<Json> features;

  /// Activités : { value, label }
  final List<Json> activities;
  final String instructions;

  /// Lecture des plans de salle en photo : { on, connected }
  final Json planReading;
  final Future<void> Function() onSaved;

  @override
  State<_PlansTab> createState() => _PlansTabState();
}

class _PlansTabState extends State<_PlansTab> {
  late final _instructions = TextEditingController(text: widget.instructions);
  late bool _planReading = widget.planReading['on'] == true;

  @override
  void dispose() {
    _instructions.dispose();
    super.dispose();
  }

  Future<void> _edit(Json plan) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _PlanDialog(plan: plan, features: widget.features, activities: widget.activities),
    );
    if (saved == true) await widget.onSaved();
  }

  @override
  Widget build(BuildContext context) => ScreenList(
    maxWidth: 980,
    children: [
      SectionTitle(tr('Coordonnées de paiement')),
      Text(tr('Montrées au propriétaire quand il choisit une formule : RIB, numéro D17, adresse pour les espèces.'), style: TextStyle(color: AppColors.muted)),
      const SizedBox(height: 8),
      TextField(controller: _instructions, minLines: 4, maxLines: 10, maxLength: 2000),
      ActionButton(
        label: tr('Enregistrer les coordonnées'),
        icon: Symbols.save_rounded,
        onPressed: () async {
          await SessionScope.api(context).put('/api/admin/settings', {'paymentInstructions': _instructions.text.trim()});
          if (context.mounted) showDone(context, tr('Enregistré.'));
        },
      ),
      SectionTitle(tr('Lecture par l\'IA')),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        value: _planReading,
        onChanged: (on) async {
          try {
            await SessionScope.api(context).put('/api/admin/settings', {'floorPlanReading': on});
            if (mounted) setState(() => _planReading = on);
          } catch (e) {
            if (context.mounted) showError(context, e);
          }
        },
        title: Text(tr('Lecture des plans de salle en photo')),
        subtitle: Text(
          widget.planReading['connected'] == true
              ? tr('Pour les formules avec lecture des photos : 5 plans par mois et par établissement. Chaque lecture est payante pour vous.')
              : tr('Aucune clé d\'IA sur le serveur : même allumée, la lecture reste fermée.'),
        ),
      ),
      SectionTitle(tr('Formules')),
      for (final p in widget.plans) _PlanCard(plan: p, features: widget.features, activities: widget.activities, onEdit: () => _edit(p)),
    ],
  );
}

/// Une formule : nom, accroche, prix au mois et à l'an, fonctionnalités comprises.
class _PlanCard extends StatelessWidget {
  const _PlanCard({required this.plan, required this.features, required this.activities, required this.onEdit});

  final Json plan;
  final List<Json> features;
  final List<Json> activities;
  final VoidCallback onEdit;

  /// « Café : 25 fonctions, sans Réservations » : ce que l'activité reçoit vraiment.
  String _content(Json activity) {
    final received = ((plan['activityFeatures'] as Json)[activity['value']] as List).cast<String>();
    final missing = [
      for (final f in features)
        if ((plan['features'] as List).contains(f['key']) && !received.contains(f['key'])) trServer(f['label'] as String),
    ];
    final name = trServer(activity['label'] as String);
    final extra = [
      for (final f in features)
        if (received.contains(f['key']) && !(plan['features'] as List).contains(f['key'])) trServer(f['label'] as String),
    ];
    return [
      tr('{0} : {1} fonctions', [name, received.length]),
      if (extra.isNotEmpty) tr('en plus : {0}', [extra.join(', ')]),
      if (missing.isNotEmpty) tr('sans : {0}', [missing.join(', ')]),
    ].join(', ');
  }

  @override
  Widget build(BuildContext context) {
    final included = (plan['features'] as List).cast<String>().toSet();
    final tagline = (plan['tagline'] as String?) ?? '';
    final own = plan['activityPrices'] as Json? ?? const {};
    Widget price(int amount, String per) => Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: dt(amount),
            style: TextStyle(fontWeight: FontWeight.w600, fontSize: 18, color: AppColors.navy),
          ),
          TextSpan(
            text: ' $per',
            style: TextStyle(color: AppColors.muted, fontSize: 13),
          ),
        ],
      ),
    );
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        trServer(plan['name'] as String),
                        style: TextStyle(fontWeight: FontWeight.w600, fontSize: 17, color: AppColors.navy),
                      ),
                      if (tagline.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(trServer(tagline), style: TextStyle(color: AppColors.muted)),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 40), padding: const EdgeInsets.symmetric(horizontal: 12)),
                  icon: const Icon(Symbols.edit_rounded, size: 20),
                  label: Text(tr('Modifier')),
                  onPressed: onEdit,
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(spacing: 18, runSpacing: 4, children: [price(plan['monthlyPrice'] as int, tr('/ mois')), price(plan['yearlyPrice'] as int, tr('/ an'))]),
            Text(tr('Prix général TTC, pour les activités sans prix propre'), style: TextStyle(color: AppColors.muted, fontSize: 13)),
            const SizedBox(height: 10),
            for (final a in activities)
              if (own[a['value']] case final Json p)
                Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Row(
                    children: [
                      Expanded(child: Text(trServer(a['label'] as String))),
                      Text(
                        p['offered'] == false ? tr('Pas proposée') : tr('{0} / mois', [dt((p['monthlyPrice'] ?? plan['monthlyPrice']) as int)]),
                        style: TextStyle(fontWeight: FontWeight.w600, color: p['offered'] == false ? AppColors.muted : AppColors.navy),
                      ),
                    ],
                  ),
                ),
            if (plan['photosPerMonth'] != null) ...[
              const SizedBox(height: 6),
              Text(tr('Photos lues par mois : {0}', [plan['photosPerMonth']])),
            ],
            if (plan['ticketsPerMonth'] != null) ...[
              const SizedBox(height: 6),
              Text(tr('Tickets lus par mois, sans les factures : {0}', [plan['ticketsPerMonth']])),
            ],
            const SizedBox(height: 10),
            Text(
              tr('{0} fonctionnalité(s) sur {1}', [included.length, features.length]),
              style: TextStyle(color: AppColors.muted, fontSize: 13, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final f in features)
                  if (included.contains(f['key'])) Badge2(trServer(f['label'] as String), tone: Tone.info),
              ],
            ),
            const SizedBox(height: 10),
            Text(tr('Contenu réel par activité'), style: const TextStyle(fontWeight: FontWeight.w600)),
            for (final a in activities)
              if (own[a['value']] case {'offered': false}) ...[] else Padding(padding: const EdgeInsets.only(top: 4), child: Text(_content(a))),
          ],
        ),
      ),
    );
  }
}

/// Prix d'une formule pour une activité, en cours de modification.
class _ActivityPrice {
  _ActivityPrice(this.label, Json? saved)
    : offered = saved?['offered'] as bool? ?? true,
      monthly = TextEditingController(text: _text(saved?['monthlyPrice'] as int?)),
      yearly = TextEditingController(text: _text(saved?['yearlyPrice'] as int?));

  final String label;
  bool offered;
  final TextEditingController monthly;
  final TextEditingController yearly;

  static String _text(int? amount) => amount == null ? '' : dtInput(amount);

  /// null : un montant est illisible
  Json? toJson() {
    final m = monthly.text.trim().isEmpty ? null : parseDt(monthly.text);
    final y = yearly.text.trim().isEmpty ? null : parseDt(yearly.text);
    if ((m == null && monthly.text.trim().isNotEmpty) || (y == null && yearly.text.trim().isNotEmpty)) return null;
    return {'offered': offered, 'monthlyPrice': m, 'yearlyPrice': y};
  }
}

class _PlanDialog extends StatefulWidget {
  const _PlanDialog({required this.plan, required this.features, required this.activities});

  final Json plan;
  final List<Json> features;
  final List<Json> activities;

  @override
  State<_PlanDialog> createState() => _PlanDialogState();
}

class _PlanDialogState extends State<_PlanDialog> {
  late final _name = TextEditingController(text: widget.plan['name'] as String);
  late final _tagline = TextEditingController(text: widget.plan['tagline'] as String);
  late final _monthly = TextEditingController(text: dtInput(widget.plan['monthlyPrice'] as int));
  late final _yearly = TextEditingController(text: dtInput(widget.plan['yearlyPrice'] as int));
  late final _photos = TextEditingController(text: '${widget.plan['photosPerMonth'] ?? ''}');
  late final _tickets = TextEditingController(text: '${widget.plan['ticketsPerMonth'] ?? ''}');
  late final Set<String> _included = (widget.plan['features'] as List).cast<String>().toSet();

  /// Activités qui ont la caisse en plus dans cette formule ; leurs autres fonctions en plus sont gardées.
  late final Map<String, List<String>> _extra = {
    for (final a in widget.activities) a['value'] as String: ((widget.plan['extraFeatures'] as Json? ?? const {})[a['value']] as List? ?? const []).cast<String>().toList(),
  };

  /// Activités privées d'une fonction de cette formule (la comptabilité d'un café commence en Premium).
  late final Map<String, List<String>> _without = {
    for (final a in widget.activities) a['value'] as String: ((widget.plan['withoutFeatures'] as Json? ?? const {})[a['value']] as List? ?? const []).cast<String>().toList(),
  };

  /// Prix par activité : proposée ou non, prix au mois et à l'année (vides : le prix général).
  late final _activities = {for (final a in widget.activities) a['value'] as String: _ActivityPrice(a['label'] as String, (widget.plan['activityPrices'] as Json? ?? const {})[a['value']] as Json?)};

  @override
  void dispose() {
    for (final c in [
      _name,
      _tagline,
      _monthly,
      _yearly,
      _photos,
      _tickets,
      for (final a in _activities.values) ...[a.monthly, a.yearly],
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final monthly = parseDt(_monthly.text);
    final yearly = parseDt(_yearly.text);
    final photos = int.tryParse(_photos.text.trim());
    final own = {for (final e in _activities.entries) e.key: e.value.toJson()};
    if (monthly == null || yearly == null || own.containsValue(null)) {
      showError(context, ApiException(0, [tr('Montant illisible')]));
      return;
    }
    try {
      await SessionScope.api(context).put('/api/admin/plans/${widget.plan['code']}', {
        'name': _name.text.trim(),
        'tagline': _tagline.text.trim(),
        'monthlyPrice': monthly,
        'yearlyPrice': yearly,
        'photosPerMonth': photos,
        'ticketsPerMonth': int.tryParse(_tickets.text.trim()),
        'activityPrices': own,
        'extraFeatures': _extra,
        'withoutFeatures': _without,
        'features': [
          for (final f in widget.features)
            if (_included.contains(f['key'])) f['key'],
        ],
      });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('Formule {0}', [trServer(widget.plan['name'] as String)])),
    content: SizedBox(
      width: 460,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _name,
              maxLength: 40,
              decoration: InputDecoration(labelText: tr('Nom'), counterText: ''),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _tagline,
              maxLength: 160,
              maxLines: 2,
              decoration: InputDecoration(labelText: tr('Description courte'), counterText: ''),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: MoneyField(controller: _monthly, label: tr('Prix au mois')),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: MoneyField(controller: _yearly, label: tr('Prix à l\'année')),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _photos,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
              decoration: InputDecoration(labelText: tr('Photos lues par mois'), helperText: tr('Vide : pas de limite')),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _tickets,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
              decoration: InputDecoration(labelText: tr('Tickets de caisse lus par mois'), helperText: tr('Si la formule ne lit pas les factures. Vide : comme les photos'), helperMaxLines: 2),
            ),
            SectionTitle(tr('Prix par activité')),
            Text(tr('Prix TTC. Vide : le prix général ci-dessus.'), style: TextStyle(color: AppColors.muted, fontSize: 13)),
            for (final a in _activities.values) ...[
              SwitchListTile(
                value: a.offered,
                onChanged: (v) => setState(() => a.offered = v),
                title: Text(trServer(a.label)),
                subtitle: a.offered ? null : Text(tr('Pas proposée')),
                dense: true,
                contentPadding: EdgeInsets.zero,
              ),
              if (a.offered)
                Row(
                  children: [
                    Expanded(
                      child: MoneyField(controller: a.monthly, label: tr('Prix au mois'), required: false),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: MoneyField(controller: a.yearly, label: tr('Prix à l\'année'), required: false),
                    ),
                  ],
                ),
            ],
            SectionTitle(tr('Fonctionnalités')),
            const SizedBox(height: 8),
            for (final f in widget.features)
              CheckboxListTile(
                value: _included.contains(f['key']),
                onChanged: (v) => setState(() => v == true ? _included.add(f['key'] as String) : _included.remove(f['key'])),
                title: Text(trServer(f['label'] as String)),
                dense: true,
                contentPadding: EdgeInsets.zero,
              ),
            // Certaines fonctions s'ouvrent, ou se ferment, à une activité seulement : la caisse d'un commerce de comptoir,
            // le ticket d'un café qui a déjà sa caisse
            for (final (key, title) in [('register', tr('Caisse en plus pour')), ('ticket_reading', tr('Lecture du ticket en plus pour')), ('planning', tr('Planning en plus pour')), ('accounting', tr('Comptabilité absente pour'))])
              if (_included.contains(key) == (key == 'accounting')) ...[
                SectionTitle(title),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    for (final a in widget.activities)
                      FilterChip(
                        label: Text(trServer(a['label'] as String)),
                        selected: (key == 'accounting' ? _without : _extra)[a['value']]!.contains(key),
                        onSelected: (on) => setState(() {
                          final list = (key == 'accounting' ? _without : _extra)[a['value']]!;
                          on ? list.add(key) : list.remove(key);
                        }),
                      ),
                  ],
                ),
              ],
          ],
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Annuler'))),
      FilledButton(onPressed: _save, child: Text(tr('Enregistrer'))),
    ],
  );
}
