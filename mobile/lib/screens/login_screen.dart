import 'package:material_ui/material_ui.dart';

import '../core/i18n.dart';
import '../core/session.dart';
import '../ui/widgets.dart';
import 'signup_screen.dart';

const _navy = AppColors.navy;
const _gold = AppColors.gold;

/// Connexion : à gauche (ou en haut sur téléphone) l'accroche et ce que fait Mhasbi,
/// à droite le formulaire.
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _form = GlobalKey<FormState>();
  // Démo en ligne (--dart-define=DEMO=true) : accès pré-rempli
  static const _demo = bool.fromEnvironment('DEMO');
  final _email = TextEditingController(text: _demo ? 'demo@mhasbi.test' : null);
  final _password = TextEditingController(text: _demo ? 'demo-mhasbi-2026' : null);
  bool _hidden = true;
  bool _waiting = false;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _waiting = true);
    try {
      await SessionScope.of(context).login(_email.text, _password.text);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _waiting = false);
    }
  }

  /// Pas d'envoi par e-mail : le propriétaire redonne un mot de passe provisoire à son équipe.
  void _forgot() => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(tr('Mot de passe oublié')),
      content: Text(
        tr(
          'Gérant ou employé : demandez au propriétaire un mot de passe provisoire (Réglages > Comptes et accès).\n\nPropriétaire : contactez l\'assistance Mhasbi, nous vous aidons à retrouver l\'accès.',
        ),
      ),
      actions: [FilledButton(onPressed: () => Navigator.pop(context), child: Text(tr('Compris')))],
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: AppColors.bg,
    body: SafeArea(
      child: Stack(
        children: [
          LayoutBuilder(
            builder: (context, box) {
              if (box.maxWidth >= 900) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Expanded(flex: 5, child: _Showcase()),
                    Expanded(flex: 6, child: _formSide()),
                  ],
                );
              }
              // Téléphone : un en-tête fin, le formulaire tout de suite, les atouts ensuite
              return SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
                child: Column(
                  children: [
                    Row(children: [const _Brand(light: false), const Spacer(), const _LanguageMenu()]),
                    const SizedBox(height: 18),
                    _card(_formBody()),
                    const SizedBox(height: 22),
                    const _Benefits(dark: false),
                    const SizedBox(height: 18),
                    const _Footer(),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    ),
  );

  /// Carte blanche autour du formulaire.
  Widget _card(Widget child) => Container(
    constraints: const BoxConstraints(maxWidth: 440),
    padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 14),
    decoration: BoxDecoration(
      color: AppColors.card,
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: AppColors.line),
      boxShadow: const [BoxShadow(color: Color(0x0F000000), blurRadius: 16, offset: Offset(0, 6))],
    ),
    child: child,
  );

  /// Colonne de droite sur grand écran : langue en haut à droite, formulaire centré, pied de page.
  Widget _formSide() => Column(
    children: [
      const Padding(
        padding: EdgeInsets.fromLTRB(0, 10, 18, 0),
        child: Align(alignment: AlignmentDirectional.centerEnd, child: _LanguageMenu()),
      ),
      Expanded(
        child: Center(
          child: SingleChildScrollView(padding: const EdgeInsets.all(16), child: _card(_formBody())),
        ),
      ),
      const Padding(padding: EdgeInsets.only(bottom: 16), child: _Footer()),
    ],
  );

  Widget _formBody() {
    InputDecoration field(String hint, IconData icon, {Widget? suffix}) => InputDecoration(hintText: hint, prefixIcon: Icon(icon, size: 20), suffixIcon: suffix);
    Widget label(String text) => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        text,
        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14, color: AppColors.text),
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Form(
        key: _form,
        child: AutofillGroup(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  // Sur téléphone, le logo est déjà dans l'en-tête
                  if (MediaQuery.sizeOf(context).width >= 900) ...[Image.asset('assets/logo.png', width: 40, height: 40, semanticLabel: 'Logo Mhasbi'), const SizedBox(width: 12)],
                  Expanded(
                    child: Text(
                      tr('Bon retour'),
                      style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: _navy),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(tr('Connectez-vous pour retrouver votre établissement.'), style: const TextStyle(color: AppColors.muted, fontSize: 14.5, height: 1.45)),
              const SizedBox(height: 24),
              label(tr('Adresse e-mail')),
              TextFormField(
                controller: _email,
                keyboardType: TextInputType.emailAddress,
                autofillHints: const [AutofillHints.email],
                textInputAction: TextInputAction.next,
                decoration: field('vous@moncafe.tn', Icons.mail_outline),
                validator: (v) => (v ?? '').contains('@') ? null : tr('Adresse e-mail attendue'),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(child: label(tr('Mot de passe'))),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: InkWell(
                      onTap: _forgot,
                      child: Text(
                        tr('Mot de passe oublié ?'),
                        style: const TextStyle(color: AppColors.navySoft, fontWeight: FontWeight.w600, fontSize: 13.5),
                      ),
                    ),
                  ),
                ],
              ),
              TextFormField(
                controller: _password,
                obscureText: _hidden,
                autofillHints: const [AutofillHints.password],
                onFieldSubmitted: (_) => _submit(),
                decoration: field(
                  tr('Votre mot de passe'),
                  Icons.lock_outline,
                  suffix: IconButton(
                    tooltip: _hidden ? tr('Afficher') : tr('Masquer'),
                    icon: Icon(_hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                    onPressed: () => setState(() => _hidden = !_hidden),
                  ),
                ),
                validator: (v) => (v ?? '').isEmpty ? tr('Mot de passe obligatoire') : null,
              ),
              const SizedBox(height: 24),
              SizedBox(
                height: 50,
                child: FilledButton(
                  style: FilledButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8))),
                  onPressed: _waiting ? null : _submit,
                  child: _waiting ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white)) : Text(tr('Se connecter')),
                ),
              ),
              if (_waiting) const SlowHint(),
              const SizedBox(height: 20),
              const Divider(height: 1, color: AppColors.line),
              const SizedBox(height: 16),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(tr('Nouveau sur Mhasbi ?'), style: const TextStyle(color: AppColors.text, fontSize: 14)),
                  const SizedBox(width: 4),
                  InkWell(
                    onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SignupScreen())),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Text(
                        tr('Créer un compte'),
                        style: const TextStyle(color: AppColors.navySoft, fontWeight: FontWeight.w700, fontSize: 14, decoration: TextDecoration.underline, decorationColor: AppColors.navySoft),
                      ),
                    ),
                  ),
                ],
              ),
              Text(tr('Gérant ou salarié ? Utilisez l\'e-mail donné par le propriétaire.'), style: const TextStyle(color: AppColors.muted, fontSize: 13.5)),
              if (_demo) ...[
                const SizedBox(height: 16),
                Text(tr('Essayer avec un autre rôle :'), style: const TextStyle(color: AppColors.muted, fontSize: 13)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final (label, email) in [(tr('Propriétaire'), 'demo@mhasbi.test'), (tr('Gérante'), 'gerante@mhasbi.test'), (tr('Employée'), 'caisse@mhasbi.test')])
                      ChoiceChip(label: Text(label), selected: _email.text == email, onSelected: (_) => setState(() => _email.text = email)),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Accroche, sur deux lignes en grand écran.
Widget _tagline({required Color color, required double size, bool oneLine = false, TextAlign? align}) => Text.rich(
  TextSpan(
    children: [
      TextSpan(text: '${tr('Café, salon de thé, restaurant :')}${oneLine ? ' ' : '\n'}'),
      TextSpan(
        text: tr('Mhasbi tient les comptes.'),
        style: const TextStyle(color: _gold),
      ),
    ],
  ),
  textAlign: align,
  style: TextStyle(color: color, fontSize: size, fontWeight: FontWeight.w800, height: 1.2),
);

/// Panneau sombre : accroche et les trois atouts.
class _Showcase extends StatelessWidget {
  const _Showcase();

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: const BoxDecoration(
      gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [AppColors.slate, AppColors.slateDark]),
    ),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(40, 32, 40, 32),
      child: Column(
        children: [
          // Le logo en grand, au centre : c'est lui qu'on retient.
          const Spacer(flex: 3),
          const _BigBrand(),
          const Spacer(flex: 2),
          _tagline(color: Colors.white, size: 24, align: TextAlign.center),
          const SizedBox(height: 22),
          const _Benefits(dark: true),
          const Spacer(flex: 2),
          Text(tr('Données sauvegardées chaque jour · En français et en tounsi'), style: const TextStyle(color: Color(0xFFB9C8F0), fontSize: 12.5)),
        ],
      ),
    ),
  );
}

/// Les trois choses que fait Mhasbi, avec leur pictogramme.
class _Benefits extends StatelessWidget {
  const _Benefits({required this.dark});

  final bool dark;

  @override
  Widget build(BuildContext context) {
    final items = [
      (Icons.photo_camera_outlined, tr('Factures lues en photo'), tr('Prenez la facture en photo : Mhasbi la lit et la range.')),
      (Icons.point_of_sale_outlined, tr('Stock et caisse à jour'), tr('Les ventes sortent du stock, la caisse est comptée chaque soir.')),
      (Icons.schedule_outlined, tr('Matin, soir : tout est compté'), tr('Planning par poste, présence et ventes de chaque service.')),
    ];
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: dark ? 420 : 460),
      child: Column(
        children: [
          for (final (icon, title, sub) in items)
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(color: dark ? const Color(0x22FFC432) : AppColors.accentSoft, borderRadius: BorderRadius.circular(8)),
                    child: Icon(icon, size: 21, color: dark ? _gold : AppColors.accent),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: TextStyle(fontWeight: FontWeight.w700, fontSize: dark ? 14 : 15, color: dark ? Colors.white : _navy),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          sub,
                          style: TextStyle(fontSize: dark ? 12.5 : 13.5, height: 1.35, color: dark ? const Color(0xFFC9D4EC) : AppColors.muted),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _Brand extends StatelessWidget {
  const _Brand({required this.light});

  final bool light;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Image.asset('assets/logo.png', width: 40, height: 40, semanticLabel: 'Logo Mhasbi'),
      const SizedBox(width: 10),
      Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Mhasbi',
            style: TextStyle(fontFamily: 'Audiowide', fontSize: 20, height: 1.1, color: light ? Colors.white : _navy, letterSpacing: .6),
          ),
          // Le nom en arabe, toujours affiché : c'est une partie du logo, pas une traduction.
          Text(
            'محاسبي',
            textDirection: TextDirection.rtl,
            style: TextStyle(fontFamily: 'NotoSansArabic', fontWeight: FontWeight.w700, fontSize: 17, height: 1.25, color: light ? _gold : AppColors.goldDark),
          ),
        ],
      ),
    ],
  );
}

/// Le logo en grand pour le panneau sombre : la caisse, Mhasbi et محاسبي.
class _BigBrand extends StatelessWidget {
  const _BigBrand();

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Image.asset('assets/logo.png', width: 112, height: 112, semanticLabel: 'Logo Mhasbi'),
      const SizedBox(height: 16),
      const Text(
        'Mhasbi',
        style: TextStyle(fontFamily: 'Audiowide', fontSize: 38, height: 1.1, color: Colors.white, letterSpacing: 1),
      ),
      const Text(
        'محاسبي',
        textDirection: TextDirection.rtl,
        style: TextStyle(fontFamily: 'NotoSansArabic', fontWeight: FontWeight.w700, fontSize: 30, height: 1.3, color: _gold),
      ),
    ],
  );
}

/// Choix de la langue, discret : un petit menu en haut à droite.
class _LanguageMenu extends StatelessWidget {
  const _LanguageMenu();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: lang,
    builder: (context, _) => PopupMenuButton<String>(
      tooltip: tr('Langue'),
      onSelected: lang.set,
      itemBuilder: (context) => [for (final e in Lang.supported.entries) CheckedPopupMenuItem(value: e.key, checked: e.key == lang.code, child: Text(e.value))],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AppColors.line),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.language, size: 17, color: AppColors.muted),
            const SizedBox(width: 6),
            Text(Lang.supported[lang.code] ?? lang.code, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
            const Icon(Icons.arrow_drop_down, size: 18, color: AppColors.muted),
          ],
        ),
      ),
    ),
  );
}

class _Footer extends StatelessWidget {
  const _Footer();

  @override
  Widget build(BuildContext context) => Text(
    tr('Mhasbi · le comptable de poche des cafés et restaurants'),
    textAlign: TextAlign.center,
    style: const TextStyle(color: AppColors.muted, fontSize: 12),
  );
}
