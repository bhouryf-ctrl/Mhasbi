import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/i18n.dart';
import '../core/api.dart';
import '../core/models.dart';
import '../core/session.dart';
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

  /// Ce que l'application prépare au départ, selon l'activité.
  static Map<String, String> get starters => {
    'cafe': tr('Boissons chaudes et fraîches avec leurs recettes (café, lait, thé…).'),
    'restaurant': tr('Quelques plats types avec leurs ingrédients, à adapter à votre carte.'),
    'tea_room': tr('Thés, cafés et pâtisseries (millefeuille, baklawa au kilo…), production du jour et commandes de gâteaux.'),
    'bakery': tr('Pains, viennoiseries et pâtisseries avec farine, beurre, sucre…'),
    'grocery': tr('Produits courants revendus à l\'unité (eau, lait, huile, pâtes…).'),
    'shop': tr('Catalogue vide : ajoutez vos propres articles.'),
    'other': tr('Catalogue vide : ajoutez vos propres articles.'),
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
      appBar: backBar(context),
      body: Loader<List<Json>>(
        load: () async => (await api.get('/api/business-types') as List).cast<Json>(),
        builder: (context, types, reload) => Form(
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
              if (_type != null) ...[const SizedBox(height: 10), Notice(SignupScreen.starters[_type] ?? '', tone: Tone.info, icon: Symbols.auto_awesome_rounded)],
              SectionTitle(tr('Votre établissement')),
              TextFormField(
                controller: _name,
                textCapitalization: TextCapitalization.words,
                decoration: InputDecoration(labelText: tr('Nom de l\'établissement'), hintText: tr('Ex. : Café des Amis')),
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
