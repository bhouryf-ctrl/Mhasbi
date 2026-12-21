import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/document_widgets.dart';
import '../ui/pastrami.dart';
import '../ui/widgets.dart';
import 'accounts_screen.dart';
import 'catalog_screen.dart';
import 'reset_section.dart';
import 'subscription_screen.dart';
import 'tables_screen.dart';
import '../core/format.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  static Map<String, String> get _methods => {
    'fifo': tr('Premier acheté, premier vendu (conseillé)'),
    'wavg': tr('Prix moyen d\'achat'),
    'lifo': tr('Dernier acheté, premier vendu (pour la gestion seulement)'),
  };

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
    return Scaffold(
      appBar: AppBar(title: Text(tr('Réglages'))),
      body: ScreenList(
        children: [
          SectionTitle(tr('Établissement')),
          RowsCard(
            children: [
              InfoRow(label: me.cafe, sub: me.businessTypeLabel),
              InfoRow(
                label: tr('Mon compte'),
                // Compte sans nom : le serveur renvoie le rôle comme nom, on ne l'écrit qu'une fois
                sub: {me.displayName, me.roleLabel, me.email}.join(' · '),
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const MyAccountScreen())),
              ),
              if (me.canManage)
                GuideTarget(
                  'settings.team',
                  child: InfoRow(
                    label: tr('Comptes et accès'),
                    sub: me.isOwner ? tr('Gérant, employés : qui peut faire quoi') : tr('Activer ou désactiver les comptes des employés'),
                    onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const AccountsScreen())),
                  ),
                ),
              if (me.isOwner)
                InfoRow(
                  label: tr('Abonnement'),
                  sub: _subscriptionText(me.subscription),
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SubscriptionScreen())),
                ),
            ],
          ),
          if (me.isOwner) ...[
            SectionTitle(tr('Équipe et accès')),
            Card(
              child: Column(
                children: [
                  SwitchListTile(
                    value: me.managerSeesMoney,
                    onChanged: (v) => _patch(context, {'managerSeesMoney': v}),
                    secondary: const Icon(Symbols.account_balance_rounded),
                    title: Text(tr('Le gérant voit l\'argent')),
                    subtitle: Text(tr('Bilan du mois, banque et caisse, export pour le comptable.')),
                  ),
                  if (me.has('handover')) ...[
                    const Divider(height: 1),
                    SwitchListTile(
                      value: me.staffHandover,
                      onChanged: (v) => _patch(context, {'staffHandover': v}),
                      secondary: const Icon(Symbols.swap_horiz_rounded),
                      title: Text(tr('Les employés font la fin de service')),
                      subtitle: Text(tr('Ils comptent ce qui reste et la casse, sans voir le stock.')),
                    ),
                  ],
                ],
              ),
            ),
            if (me.has('sales_count')) const _SalesCountSection(),
          ],
          if (me.canManage && me.has('express_order')) ...[
            SectionTitle(tr('Carte et salle')),
            RowsCard(
              children: [
                InfoRow(
                  label: tr('Tables et QR codes'),
                  sub: tr('Nombre de tables, plan de salle, QR codes à imprimer'),
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const TablesScreen())),
                ),
              ],
            ),
          ],
          if (me.has('public_menu')) SectionTitle(me.transformsProducts ? tr('Carte et prix · QR code') : tr('Articles et prix · QR code')),
          if (me.has('public_menu'))
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    Text(tr('À afficher en salle, en vitrine ou au comptoir : vos clients voient vos articles et vos prix à jour.'), style: TextStyle(color: AppColors.muted)),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      icon: const Icon(Symbols.edit_rounded),
                      label: Text(tr('Modifier les articles et les prix')),
                      onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const CatalogScreen())),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: 200,
                      height: 200,
                      child: PageImage(path: '/api/menu/qr', fit: BoxFit.contain, label: tr('QR code du menu')),
                    ),
                    if (me.menuUrl != null) ...[
                      const SizedBox(height: 8),
                      SelectableText(me.menuUrl!, textAlign: TextAlign.center, style: const TextStyle(fontSize: 13)),
                      TextButton.icon(
                        icon: const Icon(Symbols.content_copy_rounded, size: 20),
                        label: Text(tr('Copier le lien')),
                        onPressed: () {
                          Clipboard.setData(ClipboardData(text: me.menuUrl!));
                          showDone(context, tr('Lien du menu copié'));
                        },
                      ),
                    ],
                  ],
                ),
              ),
            ),
          SectionTitle(tr('Langue')),
          const GuideTarget('settings.language', child: LanguageSwitch()),
          SectionTitle(tr('Apparence')),
          const GuideTarget('settings.theme', child: AppearanceSwitch()),
          SectionTitle('Pastrami'),
          _PastramiSection(owner: me.isOwner),
          if (me.isOwner) ...[
            const SizedBox(height: 12),
            // Réglages rares : repliés, pour ne pas encombrer
            Card(
              child: ExpansionTile(
                leading: const Icon(Symbols.tune_rounded),
                title: Text(tr('Avancé')),
                subtitle: Text(tr('Calcul de la valeur du stock, remise à zéro')),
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
          const SizedBox(height: 12),
          ActionButton(
            label: tr('Se déconnecter'),
            icon: Symbols.logout_rounded,
            secondary: true,
            onPressed: () async {
              Navigator.of(context).popUntil((r) => r.isFirst);
              await session.logout();
            },
          ),
        ],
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
    return Card(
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

  @override
  void initState() {
    super.initState();
    PastramiPrefs.proactive().then((v) => mounted ? setState(() => _proactive = v) : null);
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
  Widget build(BuildContext context) => Card(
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
