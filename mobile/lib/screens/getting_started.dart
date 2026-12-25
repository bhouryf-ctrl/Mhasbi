import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';
import 'accounts_screen.dart';
import 'catalog_screen.dart';
import 'finish_day_screen.dart';
import 'settings_screen.dart';
import 'user_guide.dart';

/// « Pour bien démarrer » (propriétaire) : prénom, prix des articles de départ (à 0 DT),
/// mode de vente, équipe, première journée. La carte disparaît quand tout est fait, ou si on la masque.
class GettingStartedCard extends StatefulWidget {
  const GettingStartedCard({super.key});

  @override
  State<GettingStartedCard> createState() => _GettingStartedCardState();
}

class _GettingStartedCardState extends State<GettingStartedCard> {
  static const _hiddenKey = 'getting_started_hidden';
  Json? _data;
  bool _hidden = true;
  bool _open = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final hidden = (await SharedPreferences.getInstance()).getBool(_hiddenKey) ?? false;
    if (hidden || !mounted) return;
    try {
      final data = await SessionScope.api(context).get('/api/getting-started') as Json;
      if (mounted) setState(() => (_data = data, _hidden = data['done'] == data['total']));
    } catch (_) {
      // La carte est un plus : sans réponse, l'accueil reste comme avant
    }
  }

  Future<void> _hide() async {
    await (await SharedPreferences.getInstance()).setBool(_hiddenKey, true);
    if (mounted) setState(() => _hidden = true);
  }

  Future<void> _openStep(String key) async {
    final Widget screen = switch (key) {
      'name' => const MyAccountScreen(),
      'prices' => const CatalogScreen(),
      'team' => const AccountsScreen(),
      'firstSale' => const FinishDayScreen(),
      _ => const SettingsScreen(),
    };
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));
    if (key == 'name' && mounted) await SessionScope.of(context).refreshMe();
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    if (_hidden || data == null) return const SizedBox.shrink();
    final steps = (data['steps'] as List).cast<Json>();
    final next = steps.where((s) => s['done'] != true).firstOrNull;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.l),
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: Palette.current.border),
            bottom: BorderSide(color: Palette.current.border),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              onTap: () => setState(() => _open = !_open),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Row(
                  children: [
                    Expanded(
                      child: Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: tr('Pour bien démarrer'),
                              style: const TextStyle(fontWeight: FontWeight.w500),
                            ),
                            TextSpan(text: '  ${ltr('${data['done']} / ${data['total']}')}'),
                            if (next != null && !TypeScale.phone)
                              TextSpan(
                                text: '  ·  ${trServer(next['title'] as String)}',
                                style: TextStyle(color: AppColors.muted),
                              ),
                          ],
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TypeScale.table,
                      ),
                    ),
                    Icon(_open ? Symbols.expand_less_rounded : Symbols.expand_more_rounded, size: 20),
                  ],
                ),
              ),
            ),
            if (_open) ...[
              for (final s in steps)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  onTap: s['done'] == true ? null : () => _openStep(s['key'] as String),
                  leading: Icon(s['done'] == true ? Symbols.check_circle_rounded : Symbols.radio_button_unchecked_rounded, color: s['done'] == true ? AppColors.ok : AppColors.accent),
                  title: Text(
                    trServer(s['title'] as String),
                    style: TextStyle(fontWeight: FontWeight.w600, decoration: s['done'] == true ? TextDecoration.lineThrough : null),
                  ),
                  subtitle: Text(trServer(s['detail'] as String)),
                  trailing: s['done'] == true ? null : const Icon(Symbols.chevron_right_rounded),
                ),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                children: [
                  TextButton.icon(
                    onPressed: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const UserGuideScreen())),
                    icon: const Icon(Symbols.menu_book_rounded, size: 18),
                    label: Text(tr('Guide d\'utilisation')),
                  ),
                  TextButton(onPressed: _hide, child: Text(tr('Masquer cette liste'))),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
