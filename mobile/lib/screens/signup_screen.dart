import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/i18n.dart';
import '../core/api.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../core/trade.dart';
import '../ui/widgets.dart';

/// Inscription : le gérant choisit son activité, nomme son établissement et crée son accès.
class SignupScreen extends StatefulWidget {
  const SignupScreen({super.key});

  static const icons = {
    'cafe': Symbols.local_cafe_rounded,
    'restaurant': Symbols.restaurant_rounded,
    'tea_room': Symbols.cake_rounded,
    'bakery': Symbols.bakery_dining_rounded,
    'grocery': Symbols.local_grocery_store_rounded,
    'shop': Symbols.storefront_rounded,
    'other': Symbols.category_rounded,
  };

  @override
  State<SignupScreen> createState() => _SignupScreenState();
}

class _SignupScreenState extends State<SignupScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _firstName = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  String? _type;
  bool _hidden = true;

  @override
  void dispose() {
    _name.dispose();
    _firstName.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_type == null) throw ApiException(0, [tr('Choisissez votre activité.')]);
    if (!_form.currentState!.validate()) return;
    final session = SessionScope.of(context);
    final navigator = Navigator.of(context);
    await session.register(name: _name.text, businessType: _type!, email: _email.text, password: _password.text, firstName: _firstName.text);
    navigator.popUntil((r) => r.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    return Scaffold(
      body: Loader<List<Json>>(
        load: () async => (await api.get('/api/business-types') as List).cast<Json>(),
        builder: (context, types, reload) {
          final chosen = types.where((t) => t['value'] == _type).firstOrNull;
          final words = Trade(chosen?['words'] as Json? ?? const {});
          return Form(
            key: _form,
            child: ScreenList(
              maxWidth: 640,
              children: [
                PageHeader(title: tr('Créer un compte')),
                SectionTitle(tr('Votre activité')),
                GridView(
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 200, mainAxisSpacing: Space.s, crossAxisSpacing: Space.s, mainAxisExtent: 104),
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  children: [
                    for (final t in types)
                      _TypeCard(
                        icon: SignupScreen.icons[t['value']] ?? Symbols.category_rounded,
                        label: trServer(t['label'] as String),
                        selected: _type == t['value'],
                        onTap: () => setState(() => _type = t['value'] as String),
                      ),
                  ],
                ),
                if (chosen != null) _Promises(activity: chosen),
                SectionTitle(tr('Votre établissement')),
                TextFormField(
                  controller: _name,
                  textCapitalization: TextCapitalization.words,
                  decoration: InputDecoration(labelText: tr('Nom de l\'établissement'), hintText: tr('Ex. : {0}', [words['exampleName']])),
                  validator: (v) => (v ?? '').trim().isEmpty ? tr('Nom obligatoire') : null,
                ),
                SectionTitle(tr('Vous')),
                TextFormField(
                  controller: _firstName,
                  textCapitalization: TextCapitalization.words,
                  autofillHints: const [AutofillHints.givenName],
                  decoration: InputDecoration(labelText: tr('Votre prénom'), helperText: tr('Pour que l\'application vous appelle par votre prénom')),
                ),
                SectionTitle(tr('Votre accès')),
                TextFormField(
                  controller: _email,
                  keyboardType: TextInputType.emailAddress,
                  autofillHints: const [AutofillHints.email],
                  decoration: InputDecoration(labelText: tr('Adresse e-mail'), prefixIcon: Icon(Symbols.mail_rounded)),
                  validator: (v) => (v ?? '').contains('@') ? null : tr('Adresse e-mail attendue'),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _password,
                  obscureText: _hidden,
                  autofillHints: const [AutofillHints.newPassword],
                  decoration: InputDecoration(
                    labelText: tr('Mot de passe'),
                    helperText: tr('12 caractères minimum'),
                    prefixIcon: const Icon(Symbols.lock_rounded),
                    suffixIcon: IconButton(
                      tooltip: _hidden ? tr('Afficher') : tr('Masquer'),
                      icon: Icon(_hidden ? Symbols.visibility_rounded : Symbols.visibility_off_rounded),
                      onPressed: () => setState(() => _hidden = !_hidden),
                    ),
                  ),
                  validator: (v) => (v ?? '').length >= 12 ? null : tr('12 caractères minimum'),
                ),
                const SizedBox(height: 24),
                ActionButton(label: tr('Créer mon compte'), onPressed: _submit),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Ce que l'activité choisie reçoit, avec ses mots à elle (le serveur les donne).
class _Promises extends StatelessWidget {
  const _Promises({required this.activity});

  final Json activity;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final words = Trade(activity['words'] as Json? ?? const {});
    final plan = activity['trialPlan'] as String?;
    return Padding(
      padding: const EdgeInsets.only(top: Space.m),
      child: Surface(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('Ce que Mhasbi prépare pour vous'), style: TypeScale.h3),
            const SizedBox(height: Space.s),
            for (final promise in [...words.list('promises'), words['starter']])
              Padding(
                padding: const EdgeInsets.only(bottom: Space.xs),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Symbols.check_circle_rounded, size: 20, color: p.success),
                    const SizedBox(width: Space.s),
                    Expanded(child: Text(promise, style: TypeScale.body)),
                  ],
                ),
              ),
            if (plan != null) ...[
              const SizedBox(height: Space.xs),
              Text(tr('Pendant 30 jours, vous essayez gratuitement la formule {0}.', [trServer(plan)]), style: TypeScale.small),
            ],
          ],
        ),
      ),
    );
  }
}

class _TypeCard extends StatelessWidget {
  const _TypeCard({required this.icon, required this.label, required this.selected, required this.onTap});

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    button: true,
    child: Material(
      color: selected ? AppColors.accentSoft : AppColors.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Radii.card),
        side: BorderSide(color: selected ? AppColors.accent : AppColors.line, width: selected ? 2 : 1),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(Radii.card),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 30, color: selected ? AppColors.accent : AppColors.muted),
              const SizedBox(height: 6),
              Text(
                label,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13, color: selected ? AppColors.accent : AppColors.text),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
