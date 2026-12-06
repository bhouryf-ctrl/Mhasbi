import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/i18n.dart';
import '../core/session.dart';
import '../ui/document_widgets.dart';
import '../ui/widgets.dart';
import 'accounts_screen.dart';
import 'catalog_screen.dart';
import 'reset_section.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  static Map<String, String> get _methods => {
    'fifo': tr('PEPS : premier entré, premier sorti'),
    'wavg': tr('CMUP : coût moyen pondéré'),
    'lifo': tr('DEPS : dernier entré, premier sorti'),
  };

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    final me = session.me!;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Réglages'))),
      body: ScreenList(children: [
        SectionTitle(tr('Établissement')),
        RowsCard(children: [
          InfoRow(label: me.cafe, sub: me.businessTypeLabel),
          InfoRow(
            label: tr('Mon compte'),
            sub: '${me.displayName} · ${me.roleLabel} · ${me.email}',
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const MyAccountScreen())),
          ),
          if (me.canManage)
            InfoRow(
              label: tr('Comptes et accès'),
              sub: me.isOwner ? tr('Gérant, employés : qui peut faire quoi') : tr('Activer ou désactiver les comptes des employés'),
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const AccountsScreen())),
            ),
        ]),
        SectionTitle(me.transformsProducts ? tr('Carte et prix · QR code') : tr('Articles et prix · QR code')),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(children: [
              Text(tr('À afficher en salle, en vitrine ou au comptoir : vos clients voient vos articles et vos prix à jour.'),
                  style: TextStyle(color: AppColors.muted)),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                icon: const Icon(Icons.edit_outlined),
                label: Text(tr('Modifier les articles et les prix')),
                onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const CatalogScreen())),
              ),
              const SizedBox(height: 12),
              SizedBox(width: 200, height: 200, child: PageImage(path: '/api/menu/qr', fit: BoxFit.contain, label: tr('QR code du menu'))),
              if (me.menuUrl != null) ...[
                const SizedBox(height: 8),
                SelectableText(me.menuUrl!, textAlign: TextAlign.center, style: const TextStyle(fontSize: 13)),
                TextButton.icon(
                  icon: const Icon(Icons.copy, size: 18),
                  label: Text(tr('Copier le lien')),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: me.menuUrl!));
                    showDone(context, tr('Lien du menu copié'));
                  },
                ),
              ],
            ]),
          ),
        ),
        SectionTitle(tr('Langue')),
        const LanguageSwitch(),
        if (me.isOwner) ...[
        SectionTitle(tr('Valorisation du stock')),
        Card(
          child: RadioGroup<String>(
            groupValue: me.valuationMethod,
            onChanged: (method) async {
              if (method == null) return;
              try {
                await session.api.patch('/api/settings', {'valuationMethod': method});
                await session.refreshMe();
              } catch (e) {
                if (context.mounted) showError(context, e);
              }
            },
            child: Column(children: [
              for (final entry in _methods.entries) RadioListTile<String>(value: entry.key, title: Text(entry.value)),
            ]),
          ),
        ),
        if (me.valuationWarning != null) Notice(me.valuationWarning!),
        const ResetSection(),
        ],
        const SizedBox(height: 12),
        ActionButton(label: tr('Se déconnecter'), icon: Icons.logout, secondary: true, onPressed: () async {
          Navigator.of(context).popUntil((r) => r.isFirst);
          await session.logout();
        }),
      ]),
    );
  }
}
