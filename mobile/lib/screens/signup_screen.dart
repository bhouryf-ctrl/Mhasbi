import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';

/// Inscription : le gérant choisit son activité, nomme son établissement et crée son accès.
class SignupScreen extends StatefulWidget {
  const SignupScreen({super.key});

  static const icons = {
    'cafe': Icons.local_cafe_outlined,
    'restaurant': Icons.restaurant_outlined,
    'bakery': Icons.bakery_dining_outlined,
    'grocery': Icons.local_grocery_store_outlined,
    'shop': Icons.storefront_outlined,
    'other': Icons.category_outlined,
  };

  /// Ce que l'application prépare au départ, selon l'activité.
  static const starters = {
    'cafe': 'Boissons chaudes et fraîches avec leurs recettes (café, lait, thé…).',
    'restaurant': 'Quelques plats types avec leurs ingrédients, à adapter à votre carte.',
    'bakery': 'Pains, viennoiseries et pâtisseries avec farine, beurre, sucre…',
    'grocery': 'Produits courants revendus à l\'unité (eau, lait, huile, pâtes…).',
    'shop': 'Catalogue vide : ajoutez vos propres articles.',
    'other': 'Catalogue vide : ajoutez vos propres articles.',
  };

  @override
  State<SignupScreen> createState() => _SignupScreenState();
}

class _SignupScreenState extends State<SignupScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  String? _type;
  bool _hidden = true;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_type == null) throw ApiException(0, ['Choisissez votre activité.']);
    if (!_form.currentState!.validate()) return;
    final session = SessionScope.of(context);
    final navigator = Navigator.of(context);
    await session.register(name: _name.text, businessType: _type!, email: _email.text, password: _password.text);
    navigator.popUntil((r) => r.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Créer un compte')),
      body: Loader<List<Json>>(
        load: () async => (await api.get('/api/business-types') as List).cast<Json>(),
        builder: (context, types, reload) => Form(
          key: _form,
          child: ScreenList(children: [
            const SectionTitle('Votre activité'),
            GridView(
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 2, mainAxisSpacing: 10, crossAxisSpacing: 10, mainAxisExtent: 108),
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              children: [
                for (final t in types)
                  _TypeCard(
                    icon: SignupScreen.icons[t['value']] ?? Icons.category_outlined,
                    label: t['label'] as String,
                    selected: _type == t['value'],
                    onTap: () => setState(() => _type = t['value'] as String),
                  ),
              ],
            ),
            if (_type != null) ...[
              const SizedBox(height: 10),
              Notice(SignupScreen.starters[_type] ?? '', tone: Tone.info, icon: Icons.auto_awesome_outlined),
            ],
            const SectionTitle('Votre établissement'),
            TextFormField(
              controller: _name,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Nom de l\'établissement', hintText: 'Ex. : Café des Amis'),
              validator: (v) => (v ?? '').trim().isEmpty ? 'Nom obligatoire' : null,
            ),
            const SectionTitle('Votre accès'),
            TextFormField(
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [AutofillHints.email],
              decoration: const InputDecoration(labelText: 'Adresse e-mail', prefixIcon: Icon(Icons.mail_outline)),
              validator: (v) => (v ?? '').contains('@') ? null : 'Adresse e-mail attendue',
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _password,
              obscureText: _hidden,
              autofillHints: const [AutofillHints.newPassword],
              decoration: InputDecoration(
                labelText: 'Mot de passe',
                helperText: '12 caractères minimum',
                prefixIcon: const Icon(Icons.lock_outline),
                suffixIcon: IconButton(
                  tooltip: _hidden ? 'Afficher' : 'Masquer',
                  icon: Icon(_hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                  onPressed: () => setState(() => _hidden = !_hidden),
                ),
              ),
              validator: (v) => (v ?? '').length >= 12 ? null : '12 caractères minimum',
            ),
            const SizedBox(height: 24),
            ActionButton(label: 'Créer mon compte', onPressed: _submit),
          ]),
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
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: selected ? AppColors.accent : AppColors.line, width: selected ? 2 : 1),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(icon, size: 30, color: selected ? AppColors.accent : AppColors.muted),
                const SizedBox(height: 6),
                Text(label, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13, color: selected ? AppColors.accent : AppColors.text)),
              ]),
            ),
          ),
        ),
      );
}
