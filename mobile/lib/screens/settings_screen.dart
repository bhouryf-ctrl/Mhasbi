import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/document_widgets.dart';
import '../ui/pastrami.dart';
import '../ui/push_card.dart';
import '../ui/widgets.dart';
import 'accounts_screen.dart';
import 'catalog_screen.dart';
import 'reset_section.dart';
import 'subscription_screen.dart';
import 'evening_summary.dart';
import 'tables_screen.dart';
import '../core/format.dart';
import '../core/trade.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  static Map<String, String> get _methods => {
    'fifo': tr('Premier acheté, premier vendu (conseillé)'),
    'wavg': tr('Prix moyen d\'achat'),
    'lifo': tr('Dernier acheté, premier vendu (pour la gestion seulement)'),
  };

  /// Matricule fiscal imprimé sur les tickets, avec ou sans tables.
  static Future<void> _setTaxId(BuildContext context, Me me) async {
    final c = TextEditingController(text: me.taxId ?? '');
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Matricule fiscal')),
        content: TextField(
          controller: c,
          autofocus: true,
          maxLength: 30,
          decoration: InputDecoration(labelText: tr('Imprimé sur les tickets'), hintText: '1234567/A/M/000'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Annuler'))),
          FilledButton(onPressed: () => Navigator.pop(context, c.text), child: Text(tr('Enregistrer'))),
        ],
      ),
    );
    if (value != null && context.mounted) await _patch(context, {'taxId': value});
  }

  static Future<void> _patch(BuildContext context, Json body) async {
    final session = SessionScope.of(context);
    try {
      await session.api.patch('/api/settings', body);
      await session.refreshMe();
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    final me = session.me!;
    final p = Palette.current;
    void push(Widget screen) => Navigator.push(context, MaterialPageRoute(builder: (_) => screen));

    final account = Surface(
      child: Row(
        children: [
          CircleAvatar(
            radius: 26,
            backgroundColor: p.accentSoft,
            child: Text(me.cafe.isEmpty ? '?' : me.cafe.characters.first.toUpperCase(), style: TypeScale.bricolage(22, weight: 700).copyWith(color: p.accentInk)),
          ),
          const SizedBox(width: Space.m),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(me.cafe, style: TypeScale.h3, maxLines: 1, overflow: TextOverflow.ellipsis),
                Text(me.businessTypeLabel, style: TypeScale.small),
                const SizedBox(height: Space.xs),
                Wrap(
                  spacing: Space.xs,
                  runSpacing: Space.xxs,
                  children: [
                    StatusPill(me.roleLabel, tone: PillTone.primary, icon: Symbols.badge_rounded, dense: true),
                    if (me.isOwner && me.subscription != null)
                      StatusPill(
                        me.subscription!.active ? (me.subscription!.trial ? tr('Essai gratuit') : trServer(me.subscription!.planName)) : tr('Aucune formule'),
                        tone: me.subscription!.active ? PillTone.success : PillTone.warning,
                        dense: true,
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );

    return Scaffold(
      body: PageBody(
        children: [
          PageHeader(
            title: tr('Réglages'),
            subtitle: tr('Votre établissement, votre compte et vos préférences'),
            actions: [
              OutlinedButton.icon(
                icon: const Icon(Symbols.logout_rounded, size: 18),
                label: Text(tr('Se déconnecter')),
                onPressed: () async {
                  Navigator.of(context).popUntil((r) => r.isFirst);
                  await session.logout();
                },
              ),
            ],
          ),
          TwoPane(
            main: [
              account,
              _Group(
                title: tr('Établissement'),
                children: [
                  _LinkRow(
                    icon: Symbols.person_rounded,
                    label: tr('Mon compte'),
                    // Compte sans nom : le serveur renvoie le rôle comme nom, on ne l'écrit qu'une fois
                    sub: {me.displayName, me.roleLabel, me.email}.join(' · '),
                    onTap: () => push(const MyAccountScreen()),
                  ),
                  if (me.canManage)
                    GuideTarget(
                      'settings.team',
                      child: _LinkRow(
                        icon: Symbols.group_rounded,
                        label: tr('Comptes et accès'),
                        sub: me.isOwner ? tr('Gérant, employés : qui peut faire quoi') : tr('Activer ou désactiver les comptes des employés'),
                        onTap: () => push(const AccountsScreen()),
                      ),
                    ),
                  if (me.isOwner)
                    _LinkRow(
                      icon: Symbols.nights_stay_rounded,
                      label: tr('Résumé du soir'),
                      sub: me.has('evening_summary') ? tr('Sur WhatsApp, chaque soir à l\'heure choisie') : tr('Disponible dans la formule {0}', ['Pro']),
                      onTap: () => push(const EveningSummarySettingsScreen()),
                    ),
                  if (me.isOwner) _LinkRow(icon: Symbols.workspace_premium_rounded, label: tr('Abonnement'), sub: _subscriptionText(me.subscription), onTap: () => push(const SubscriptionScreen())),
                  if (me.canManage && me.managesTables)
                    _LinkRow(
                      icon: Symbols.table_restaurant_rounded,
                      label: tr('Tables et QR codes'),
                      sub: tr('Nombre de tables, plan de salle, QR codes à imprimer'),
                      onTap: () => push(const TablesScreen()),
                    ),
                  if (me.canManage)
                    _LinkRow(icon: Symbols.badge_rounded, label: tr('Matricule fiscal'), sub: me.taxId ?? tr('Imprimé sur les tickets : à indiquer'), onTap: () => _setTaxId(context, me)),
                ],
              ),
              if (me.canManage) const PushCard(),
              if (me.isOwner)
                _Group(
                  title: tr('Équipe et accès'),
                  children: [
                    SwitchListTile(
                      value: me.managerSeesMoney,
                      onChanged: (v) => _patch(context, {'managerSeesMoney': v}),
                      secondary: const _IconBox(Symbols.account_balance_rounded),
                      title: Text(tr('Montants visibles par le gérant'), style: TypeScale.plex(15, weight: FontWeight.w600)),
                      subtitle: Text(
                        tr(
                          'Bilan du mois, banque et caisse, comptabilité, analyses des ventes, export pour le comptable. Sans cela, il garde les ventes et les sorties du jour, utiles à son travail.',
                        ),
                        style: TypeScale.small,
                      ),
                    ),
                    if (me.has('handover'))
                      SwitchListTile(
                        value: me.staffHandover,
                        onChanged: (v) => _patch(context, {'staffHandover': v}),
                        secondary: const _IconBox(Symbols.swap_horiz_rounded),
                        title: Text(tr('Les employés font la fin de service'), style: TypeScale.plex(15, weight: FontWeight.w600)),
                        subtitle: Text(tr('Ils comptent les restants et la casse, sans voir le stock.'), style: TypeScale.small),
                      ),
                  ],
                ),
              if (me.isOwner)
                _Group(
                  title: tr('Pourboires'),
                  padded: true,
                  children: [
                    Text(tr('Notés à la fermeture de la caisse.'), style: TypeScale.small),
                    const SizedBox(height: 10),
                    Text(tr('Répartition des pourboires'), style: TypeScale.plex(14, weight: FontWeight.w600)),
                    const SizedBox(height: 6),
                    SegmentedButton<String>(
                      segments: [
                        ButtonSegment(value: 'server', label: Text(tr('La personne qui ferme la caisse'))),
                        ButtonSegment(value: 'team', label: Text(tr('Partagés entre l\'équipe du jour'))),
                      ],
                      selected: {me.tipsTo},
                      onSelectionChanged: (v) => _patch(context, {'tipsTo': v.first}),
                    ),
                    const SizedBox(height: 12),
                    Text(tr('Mode de versement'), style: TypeScale.plex(14, weight: FontWeight.w600)),
                    const SizedBox(height: 6),
                    SegmentedButton<String>(
                      segments: [
                        ButtonSegment(value: 'cash', label: Text(tr('En espèces, à la fermeture'))),
                        ButtonSegment(value: 'payslip', label: Text(tr('Ajoutés à la paie du mois'))),
                      ],
                      selected: {me.tipsPayout},
                      onSelectionChanged: (v) => _patch(context, {'tipsPayout': v.first}),
                    ),
                  ],
                ),
              if (me.isOwner) ...[const SizedBox(height: Space.m), const _SalesModeSection()],
              if (me.isOwner && me.has('sales_count')) ...[const SizedBox(height: Space.m), const _SalesCountSection()],
              if (me.isOwner && me.has('register')) ...[const SizedBox(height: Space.m), const _TillSection()],
              if (me.isOwner) ...[const SizedBox(height: Space.m), const _DayEndSection()],
              _Group(
                title: tr('Préférences'),
                padded: true,
                children: [
                  _PrefRow(
                    icon: Symbols.translate_rounded,
                    label: tr('Langue'),
                    child: const GuideTarget('settings.language', child: LanguageSwitch()),
                  ),
                  _PrefRow(
                    icon: Symbols.contrast_rounded,
                    label: tr('Apparence'),
                    child: const GuideTarget('settings.theme', child: AppearanceSwitch()),
                  ),
                ],
              ),
              const SizedBox(height: Space.m),
              Text('Pastrami', style: TypeScale.h3),
              const SizedBox(height: Space.xs),
              _PastramiSection(owner: me.isOwner),
              if (me.isOwner) ...[
                const SizedBox(height: Space.m),
                // Réglages rares : repliés, pour ne pas encombrer
                Surface(
                  padding: EdgeInsets.zero,
                  child: ExpansionTile(
                    shape: const Border(),
                    collapsedShape: const Border(),
                    leading: const _IconBox(Symbols.tune_rounded),
                    title: Text(tr('Avancé'), style: TypeScale.plex(15, weight: FontWeight.w600)),
                    subtitle: Text(tr('Calcul de la valeur du stock, remise à zéro'), style: TypeScale.small),
                    childrenPadding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
                    children: [
                      ListTile(title: Text(tr('Calcul de la valeur du stock')), subtitle: Text(tr('Laissez « Premier acheté, premier vendu » si vous ne savez pas.'))),
                      RadioGroup<String>(
                        groupValue: me.valuationMethod,
                        onChanged: (method) {
                          if (method != null) _patch(context, {'valuationMethod': method});
                        },
                        child: Column(
                          children: [for (final entry in _methods.entries) RadioListTile<String>(value: entry.key, title: Text(entry.value))],
                        ),
                      ),
                      if (me.valuationWarning != null) Notice(me.valuationWarning!),
                      const SizedBox(height: 8),
                      const ResetSection(),
                    ],
                  ),
                ),
              ],
            ],
            side: [
              if (me.has('public_menu'))
                SideCard(
                  title: '${trade['onlineList']} · ${tr('QR code')}',
                  icon: Symbols.qr_code_2_rounded,
                  children: [
                    Text(tr('À afficher en salle, en vitrine ou au comptoir : vos clients voient vos articles et vos prix à jour.'), style: TypeScale.small),
                    const SizedBox(height: Space.s),
                    Center(
                      child: Container(
                        width: 180,
                        height: 180,
                        padding: const EdgeInsets.all(Space.xs),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(Radii.field),
                          border: Border.all(color: p.border),
                        ),
                        child: PageImage(path: '/api/menu/qr', fit: BoxFit.contain, label: tr('QR code à imprimer')),
                      ),
                    ),
                    if (me.menuUrl != null) ...[
                      const SizedBox(height: Space.xs),
                      SelectableText(me.menuUrl!, textAlign: TextAlign.center, style: TypeScale.small),
                      Center(
                        child: TextButton.icon(
                          icon: const Icon(Symbols.content_copy_rounded, size: 18),
                          label: Text(tr('Copier le lien')),
                          onPressed: () {
                            Clipboard.setData(ClipboardData(text: me.menuUrl!));
                            showDone(context, tr('Lien copié'));
                          },
                        ),
                      ),
                    ],
                    const SizedBox(height: Space.xs),
                    OutlinedButton.icon(icon: const Icon(Symbols.edit_rounded, size: 18), label: Text(tr('Modifier les articles et les prix')), onPressed: () => push(const CatalogScreen())),
                  ],
                ),
              InfoHint(tr('Les changements sont enregistrés tout de suite, sans bouton à valider.'), icon: Symbols.check_circle_rounded),
            ],
          ),
        ],
      ),
    );
  }
}

/// Petit carré d'icône des lignes de réglages.
class _IconBox extends StatelessWidget {
  const _IconBox(this.icon);

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    return Container(
      width: 38,
      height: 38,
      decoration: BoxDecoration(color: p.primarySoft, borderRadius: BorderRadius.circular(Radii.field)),
      child: Icon(icon, size: 20, color: p.primary),
    );
  }
}

/// Un groupe de réglages : un titre puis une carte, lignes séparées par un trait.
class _Group extends StatelessWidget {
  const _Group({required this.title, required this.children, this.padded = false});

  final String title;
  final List<Widget> children;
  final bool padded;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: Space.m),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: TypeScale.h3),
        const SizedBox(height: Space.xs),
        Surface(
          padding: EdgeInsets.symmetric(horizontal: padded ? Space.m : Space.xs, vertical: padded ? Space.s : Space.xxs),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < children.length; i++) ...[if (i > 0) const Divider(height: 1), children[i]],
            ],
          ),
        ),
      ],
    ),
  );
}

/// Ligne qui ouvre un autre écran.
class _LinkRow extends StatelessWidget {
  const _LinkRow({required this.icon, required this.label, required this.sub, required this.onTap});

  final IconData icon;
  final String label;
  final String sub;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(Radii.field),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: Space.s, vertical: Space.s),
      child: Row(
        children: [
          _IconBox(icon),
          const SizedBox(width: Space.s),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: TypeScale.plex(15, weight: FontWeight.w600)),
                Text(sub, style: TypeScale.small, maxLines: 2, overflow: TextOverflow.ellipsis),
              ],
            ),
          ),
          Icon(Symbols.chevron_right_rounded, size: 20, color: Palette.current.inkMuted),
        ],
      ),
    ),
  );
}

/// Préférence : libellé puis son choix en dessous.
class _PrefRow extends StatelessWidget {
  const _PrefRow({required this.icon, required this.label, required this.child});

  final IconData icon;
  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final title = Row(
      children: [
        _IconBox(icon),
        const SizedBox(width: Space.s),
        Text(label, style: TypeScale.plex(15, weight: FontWeight.w600)),
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.s),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          title,
          const SizedBox(height: Space.s),
          child,
        ],
      ),
    );
  }
}

/// Mode de vente : un seul à la fois (comptage, tables et QR code, ou caisse). Les autres sont masqués.
class _SalesModeSection extends StatefulWidget {
  const _SalesModeSection();

  @override
  State<_SalesModeSection> createState() => _SalesModeSectionState();
}

class _SalesModeSectionState extends State<_SalesModeSection> {
  bool _busy = false;

  Future<void> _choose(String mode) async {
    final session = SessionScope.of(context);
    setState(() => _busy = true);
    try {
      await session.api.patch('/api/settings', {'salesMode': mode});
      await session.refreshMe();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final me = SessionScope.of(context).me!;
    final current = me.salesMode ?? '';
    final modes = [
      ('count', Symbols.calculate_rounded, tr('Comptage des ventes'), tr('Sans caisse : on compte les articles vendus à la fin de chaque service.')),
      ('ticket', Symbols.receipt_long_rounded, tr('J\'ai déjà une caisse'), tr('On compte les ventes, puis on photographie le ticket final de la caisse : Mhasbi compare les deux.')),
      ('tables', Symbols.qr_code_2_rounded, tr('Tables et QR code'), tr('Le client commande depuis sa table, l\'équipe valide et encaisse.')),
      ('register', Symbols.point_of_sale_rounded, tr('Caisse'), tr('L\'équipe saisit chaque vente : ticket, espèces ou carte, monnaie à rendre.')),
      (
        'room',
        Symbols.table_restaurant_rounded,
        tr('Salle et caisse'),
        tr('L\'équipe prend la commande à la table et la prépare. L\'addition se règle par table et peut se partager. La caisse reste ouverte pour la vente au comptoir.'),
      ),
    ];
    return Surface(
      padding: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
              child: Text(tr('Mode de vente'), style: TypeScale.plex(15, weight: FontWeight.w600)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
              child: Text(tr('Comment les ventes sont enregistrées. Un seul mode à la fois : les autres sont masqués dans le menu.'), style: TypeScale.small),
            ),
            RadioGroup<String>(
              groupValue: current,
              onChanged: (v) {
                if (!_busy && v != null && me.salesModes[v] != false) _choose(v);
              },
              child: Column(
                children: [
                  for (final (id, icon, label, sub) in modes)
                    // Une activité sans tables ne voit pas les modes de vente avec tables
                    if (me.tablesExist || !const ['tables', 'room'].contains(id))
                      RadioListTile<String>(
                        value: id,
                        enabled: !_busy && me.salesModes[id] != false,
                        secondary: Icon(icon),
                        title: Text(label),
                        subtitle: Text(me.salesModes[id] == false ? '$sub ${tr('(pas dans votre formule)')}' : sub),
                      ),
                ],
              ),
            ),
            if (current.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                child: Notice(tr('Aucun mode choisi : tous les écrans de vente restent visibles.'), tone: Tone.info),
              )
            else
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
                  child: TextButton(onPressed: _busy ? null : () => _choose(''), child: Text(tr('Tout montrer (aucun mode choisi)'))),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Extension « Comptage des ventes » : le propriétaire l'active et choisit qui la remplit
/// (le gérant, un ou plusieurs employés). Le propriétaire peut toujours compter.
class _SalesCountSection extends StatefulWidget {
  const _SalesCountSection();

  @override
  State<_SalesCountSection> createState() => _SalesCountSectionState();
}

class _SalesCountSectionState extends State<_SalesCountSection> {
  List<Json>? _accounts;

  @override
  void initState() {
    super.initState();
    SessionScope.api(context)
        .get('/api/accounts')
        .then(
          (v) {
            if (mounted) setState(() => _accounts = (v as List).cast<Json>().where((a) => a['role'] != 'owner').toList());
          },
          onError: (_) {
            if (mounted) setState(() => _accounts = const []);
          },
        );
  }

  Future<void> _save({bool? enabled, List<int>? ids}) async {
    final session = SessionScope.of(context);
    try {
      await session.api.patch('/api/settings', {'salesCountEnabled': ?enabled, 'salesCountAccountIds': ?ids});
      await session.refreshMe();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final me = SessionScope.of(context).me!;
    final chosen = me.salesCountAccountIds.toSet();
    return Surface(
      padding: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SwitchListTile(
              value: me.salesCountEnabled,
              onChanged: (v) => _save(enabled: v),
              secondary: const Icon(Symbols.calculate_rounded),
              title: Text(tr('Comptage des ventes')),
              subtitle: Text(tr('Feuille de comptage par service : le nombre d\'articles vendus, catégorie par catégorie.')),
            ),
            if (me.salesCountEnabled) ...[
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Text(tr('Qui remplit la feuille ? (vous, toujours)'), style: const TextStyle(fontWeight: FontWeight.w600)),
              ),
              if (_accounts == null)
                const Padding(padding: EdgeInsets.all(16), child: LinearProgressIndicator())
              else if (_accounts!.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                  child: Text(tr('Créez d\'abord le compte du gérant ou des employés (Comptes et accès).'), style: TextStyle(color: AppColors.muted)),
                )
              else
                for (final a in _accounts!)
                  CheckboxListTile(
                    value: chosen.contains(a['id']),
                    onChanged: (v) => _save(ids: [...chosen.where((id) => id != a['id']), if (v == true) a['id'] as int]),
                    title: Text((a['name'] as String?) ?? (a['email'] as String)),
                    subtitle: Text('${trServer(a['roleLabel'] as String? ?? '')} · ${a['email']}'),
                  ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Caisse : quels employés encaissent (l'annulation d'un ticket reste au gérant).
class _TillSection extends StatefulWidget {
  const _TillSection();

  @override
  State<_TillSection> createState() => _TillSectionState();
}

class _TillSectionState extends State<_TillSection> {
  List<Json>? _accounts;

  @override
  void initState() {
    super.initState();
    SessionScope.api(context)
        .get('/api/accounts')
        .then(
          (v) {
            if (mounted) setState(() => _accounts = (v as List).cast<Json>().where((a) => a['role'] == 'employee').toList());
          },
          onError: (_) {
            if (mounted) setState(() => _accounts = const []);
          },
        );
  }

  Future<void> _save(List<int>? ids) async {
    final session = SessionScope.of(context);
    try {
      await session.api.patch('/api/settings', {'tillAccountIds': ids});
      await session.refreshMe();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final me = SessionScope.of(context).me!;
    final everyone = me.tillAccountIds == null;
    final chosen = (me.tillAccountIds ?? const []).toSet();
    return Surface(
      padding: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SwitchListTile(
              value: everyone,
              onChanged: (v) => _save(v ? null : [for (final a in _accounts ?? const <Json>[]) a['id'] as int]),
              secondary: const Icon(Symbols.point_of_sale_rounded),
              title: Text(tr('Toute l\'équipe encaisse à la caisse')),
              subtitle: Text(tr('Sinon, choisissez les employés. Vous et le gérant encaissez toujours ; seul le gérant annule un ticket.')),
            ),
            if (!everyone) ...[
              const Divider(height: 1),
              if (_accounts == null)
                const Padding(padding: EdgeInsets.all(16), child: LinearProgressIndicator())
              else if (_accounts!.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: Text(tr('Aucun compte employé pour l\'instant.'), style: TextStyle(color: AppColors.muted)),
                )
              else
                for (final a in _accounts!)
                  CheckboxListTile(
                    value: chosen.contains(a['id']),
                    onChanged: (v) => _save([...chosen.where((id) => id != a['id']), if (v == true) a['id'] as int]),
                    title: Text((a['name'] as String?) ?? (a['email'] as String)),
                  ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Fin de la journée de vente (soirées, Ramadan) et fond de caisse habituel.
class _DayEndSection extends StatelessWidget {
  const _DayEndSection();

  Future<void> _save(BuildContext context, Json body) async {
    final session = SessionScope.of(context);
    try {
      await session.api.patch('/api/settings', body);
      await session.refreshMe();
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final me = SessionScope.of(context).me!;
    return Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(tr('Fin de la journée'), style: TypeScale.plex(15, weight: FontWeight.w600)),
          const SizedBox(height: 4),
          Text(tr('Les ventes faites avant cette heure comptent pour la veille : utile pour les soirées et le Ramadan.'), style: TypeScale.small),
          const SizedBox(height: 10),
          SegmentedButton<int>(
            showSelectedIcon: false,
            segments: [
              ButtonSegment(value: 0, label: Text(tr('Minuit'))),
              for (final h in const [2, 3, 4, 5]) ButtonSegment(value: h, label: Text(tr('{0} h', ['$h']))),
            ],
            selected: {me.dayEndsAt},
            onSelectionChanged: (v) => _save(context, {'dayEndsAt': v.first}),
          ),
          const SizedBox(height: 16),
          Text(tr('Fond de caisse habituel'), style: TypeScale.plex(15, weight: FontWeight.w600)),
          const SizedBox(height: 4),
          Text(tr('La monnaie laissée dans le tiroir le matin : elle est retirée du comptage du soir, ce n\'est pas une vente.'), style: TypeScale.small),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final v in const [0, 20000, 50000, 100000, 200000])
                ChoiceChip(label: Text(v == 0 ? tr('Aucun') : dt(v)), selected: me.cashFloat == v, onSelected: (_) => _save(context, {'cashFloat': v})),
            ],
          ),
        ],
      ),
    );
  }
}

/// Résumé de l'abonnement pour la ligne des réglages.
String _subscriptionText(Subscription? s) {
  if (s == null) return tr('Formules et paiement');
  if (!s.active) return tr('Aucune formule en cours · choisir une formule');
  final now = s.trial ? tr('Essai gratuit jusqu\'au {0}', [date(s.endsOn)]) : tr('Formule {0} jusqu\'au {1}', [trServer(s.planName), date(s.endsOn)]);
  return s.nextText == null ? now : '$now · ${s.nextText}';
}

/// Pastrami : l'aide qu'il propose de lui-même, et (propriétaire) les questions auxquelles il n'a pas su répondre.
class _PastramiSection extends StatefulWidget {
  const _PastramiSection({required this.owner});

  final bool owner;

  @override
  State<_PastramiSection> createState() => _PastramiSectionState();
}

class _PastramiSectionState extends State<_PastramiSection> {
  bool? _proactive;
  Json? _briefing;

  @override
  void initState() {
    super.initState();
    PastramiPrefs.proactive().then((v) => mounted ? setState(() => _proactive = v) : null);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        final s = await SessionScope.api(context).get('/api/pastrami') as Json;
        if (mounted) setState(() => _briefing = s['briefing'] as Json?);
      } catch (_) {}
    });
  }

  Future<void> _saveBriefing(Json patch) async {
    setState(() => _briefing = {...?_briefing, ...patch});
    try {
      final r = await SessionScope.api(context).put('/api/pastrami/briefing', patch) as Json;
      if (mounted) setState(() => _briefing = r);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _questions() async {
    final api = SessionScope.api(context);
    List<Json> list;
    try {
      list = ((await api.get('/api/pastrami/questions')) as List).cast<Json>();
    } catch (e) {
      if (mounted) showError(context, e);
      return;
    }
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(tr('Questions sans réponse')),
        content: SizedBox(
          width: 420,
          child: list.isEmpty
              ? Text(tr('Pastrami a su répondre à toutes les questions pour l\'instant.'))
              : ListView(
                  shrinkWrap: true,
                  children: [
                    for (final q in list) ListTile(dense: true, title: Text(q['question'] as String), subtitle: Text([date(q['at'] as String), if (q['screen'] != null) q['screen']].join(' · '))),
                  ],
                ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(d), child: Text(tr('Fermer')))],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Surface(
    padding: const EdgeInsets.symmetric(vertical: Space.xxs),
    child: Column(
      children: [
        SwitchListTile(
          value: _proactive ?? true,
          onChanged: _proactive == null
              ? null
              : (v) {
                  setState(() => _proactive = v);
                  PastramiPrefs.setProactive(v);
                },
          secondary: const PastramiFace(size: 30, still: true),
          title: Text(tr('Pastrami propose de l\'aide')),
          subtitle: Text(tr('Un petit point sur la boule quand une visite guidée existe pour l\'écran ouvert.')),
        ),
        if (_briefing != null) ...[
          const Divider(height: 1),
          SwitchListTile(
            value: _briefing!['enabled'] == true,
            onChanged: (v) => _saveBriefing({'enabled': v}),
            secondary: const Icon(Symbols.wb_sunny_rounded),
            title: Text(tr('Briefing du matin')),
            subtitle: Text(tr('Chaque jour, à la première ouverture : ce qu\'il faut savoir en quelques lignes.')),
          ),
          if (_briefing!['enabled'] == true)
            ListTile(
              leading: const Icon(Symbols.schedule_rounded),
              title: Text(tr('À partir de')),
              trailing: DropdownButton<int>(
                value: _briefing!['from'] as int,
                underline: const SizedBox.shrink(),
                items: [
                  DropdownMenuItem(value: 0, child: Text(tr('Dès l\'ouverture'))),
                  for (final h in [6, 7, 8, 9, 10, 11, 12]) DropdownMenuItem(value: h, child: Text('${h.toString().padLeft(2, '0')}:00')),
                ],
                onChanged: (v) => v == null ? null : _saveBriefing({'from': v}),
              ),
            ),
        ],
        if (widget.owner) ...[
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Symbols.help_rounded),
            title: Text(tr('Questions sans réponse')),
            subtitle: Text(tr('Ce que l\'équipe a demandé et que Pastrami n\'a pas su expliquer')),
            trailing: const Icon(Symbols.chevron_right_rounded),
            onTap: _questions,
          ),
        ],
      ],
    ),
  );
}
