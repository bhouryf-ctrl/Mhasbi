import 'package:material_ui/material_ui.dart';

import '../core/i18n.dart';
import '../core/session.dart';
import '../ui/widgets.dart';
import 'signup_screen.dart';

const _navy = AppColors.navy;
const _gold = AppColors.gold;

/// Connexion : à gauche (ou en haut sur téléphone) un visuel avec l'accroche et un exemple
/// de journée, à droite un formulaire épuré.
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

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: AppColors.bg,
    body: SafeArea(
      child: LayoutBuilder(
        builder: (context, box) {
          final wide = box.maxWidth >= 900;
          if (wide) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Expanded(flex: 5, child: _Showcase(compact: false)),
                Expanded(flex: 6, child: _formSide()),
              ],
            );
          }
          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
            child: Column(
              children: [
                const SizedBox(height: 200, child: _Showcase(compact: true)),
                _formBody(),
                const SizedBox(height: 24),
                const _Footer(),
              ],
            ),
          );
        },
      ),
    ),
  );

  /// Colonne de droite sur grand écran : langue en haut, formulaire centré, pied de page.
  Widget _formSide() => Column(
    children: [
      const Padding(
        padding: EdgeInsets.fromLTRB(0, 6, 16, 0),
        child: Align(alignment: AlignmentDirectional.centerEnd, child: LanguageSwitch()),
      ),
      Expanded(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Container(
              constraints: const BoxConstraints(maxWidth: 460),
              padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 20),
              decoration: BoxDecoration(
                color: AppColors.card,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppColors.line),
                boxShadow: const [BoxShadow(color: Color(0x0F000000), blurRadius: 16, offset: Offset(0, 4))],
              ),
              child: _formBody(),
            ),
          ),
        ),
      ),
      const Padding(padding: EdgeInsets.only(bottom: 16), child: _Footer()),
    ],
  );

  Widget _formBody() {
    final wide = MediaQuery.sizeOf(context).width >= 900;
    InputDecoration field(String hint, IconData icon, {Widget? suffix}) => InputDecoration(hintText: hint, prefixIcon: Icon(icon, size: 20), suffixIcon: suffix);
    Widget label(String text) => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        text,
        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14, color: AppColors.text),
      ),
    );
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 400),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Form(
          key: _form,
          child: AutofillGroup(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!wide)
                  const Padding(
                    padding: EdgeInsets.only(top: 12),
                    child: Align(alignment: AlignmentDirectional.centerEnd, child: LanguageSwitch()),
                  ),
                SizedBox(height: wide ? 0 : 16),
                Text(
                  tr('Connexion'),
                  style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: _navy),
                ),
                const SizedBox(height: 8),
                Text(tr('Le stock, la caisse et les comptes de votre restaurant, au même endroit.'), style: const TextStyle(color: AppColors.muted, fontSize: 14.5, height: 1.45)),
                const SizedBox(height: 24),
                label(tr('Adresse e-mail')),
                TextFormField(
                  controller: _email,
                  keyboardType: TextInputType.emailAddress,
                  autofillHints: const [AutofillHints.email],
                  textInputAction: TextInputAction.next,
                  decoration: field('vous@restaurant.tn', Icons.mail_outline),
                  validator: (v) => (v ?? '').contains('@') ? null : tr('Adresse e-mail attendue'),
                ),
                const SizedBox(height: 18),
                label(tr('Mot de passe')),
                TextFormField(
                  controller: _password,
                  obscureText: _hidden,
                  autofillHints: const [AutofillHints.password],
                  onFieldSubmitted: (_) => _submit(),
                  decoration: field(
                    '••••••••••••',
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
                  height: 48,
                  child: FilledButton(
                    onPressed: _waiting ? null : _submit,
                    child: _waiting ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white)) : Text(tr('Se connecter')),
                  ),
                ),
                if (_waiting) const SlowHint(),
                const SizedBox(height: 22),
                const Divider(height: 1, color: AppColors.line),
                const SizedBox(height: 18),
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
                Text(tr('Gérant ou salarié ? Utilisez l\'e-mail donné par le propriétaire.'), style: const TextStyle(color: AppColors.muted, fontSize: 14)),
                if (_demo) ...[
                  const SizedBox(height: 18),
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
      ),
    );
  }
}

/// Visuel de marque : logo, accroche et exemple de journée.
class _Showcase extends StatelessWidget {
  const _Showcase({required this.compact});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    final tagline = Text.rich(
      TextSpan(
        children: [
          TextSpan(text: '${tr('Votre restaurant tourne,')}${compact ? ' ' : '\n'}'),
          TextSpan(
            text: tr('Mhasbi tient les comptes.'),
            style: const TextStyle(color: _gold),
          ),
        ],
      ),
      style: TextStyle(color: Colors.white, fontSize: compact ? 21 : 30, fontWeight: FontWeight.w700, height: 1.15),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(compact ? 8 : 0),
      child: Stack(
        fit: StackFit.expand,
        children: [
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [AppColors.slate, AppColors.slateDark]),
            ),
          ),
          Padding(
            padding: EdgeInsets.all(compact ? 16 : 36),
            child: compact
                // Bandeau : texte à gauche, téléphone à droite, sans chevauchement.
                ? Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Align(alignment: Alignment.centerLeft, child: _Brand()),
                            const Spacer(),
                            Flexible(
                              flex: 6,
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: AlignmentDirectional.bottomStart,
                                child: SizedBox(width: 260, child: tagline),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      Image.asset('assets/login_phone.png', fit: BoxFit.contain),
                    ],
                  )
                // Panneau large : le téléphone occupe l'espace libre au-dessus du texte.
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Align(alignment: Alignment.centerLeft, child: _Brand()), // visuel non inversé en arabe
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          child: Center(child: Image.asset('assets/login_phone.png', fit: BoxFit.contain)),
                        ),
                      ),
                      tagline,
                      const SizedBox(height: 22),
                      const _DayCard(),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

class _Brand extends StatelessWidget {
  const _Brand();

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Image.asset('assets/logo.png', width: 36, height: 36, semanticLabel: 'Logo Mhasbi'),
      const SizedBox(width: 10),
      const Text(
        'Mhasbi',
        style: TextStyle(fontFamily: 'Audiowide', fontSize: 20, color: Colors.white, letterSpacing: .6),
      ),
    ],
  );
}

/// Exemple de ce que Mhasbi fait dans une journée (données d'illustration).
class _DayCard extends StatelessWidget {
  const _DayCard();

  @override
  Widget build(BuildContext context) {
    final rows = [('08:40', tr('Facture lue et rangée'), tr('Marché de gros')), ('15:10', tr('Commande prête à envoyer'), tr('Riz, pain')), ('23:05', tr('Clôture validée'), ltr('725,000 DT'))];
    return Container(
      constraints: const BoxConstraints(maxWidth: 440),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
      decoration: BoxDecoration(
        color: const Color(0x14FFFFFF),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0x26FFFFFF)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: const BoxDecoration(color: _gold, shape: BoxShape.circle),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  tr('Aujourd\'hui dans votre restaurant'),
                  style: const TextStyle(color: Color(0xFFDCE5FF), fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: const Color(0x66FFFFFF)),
                ),
                child: Text(
                  tr('Exemple'),
                  style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          for (final (i, (time, what, detail)) in rows.indexed) ...[
            if (i > 0) const Divider(height: 1, color: Color(0x26FFFFFF)),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(
                children: [
                  SizedBox(
                    width: 52,
                    child: Text(
                      ltr(time),
                      style: const TextStyle(color: _gold, fontWeight: FontWeight.w700, fontSize: 14),
                    ),
                  ),
                  Expanded(
                    child: Text(what, style: const TextStyle(color: Colors.white, fontSize: 14)),
                  ),
                  Text(detail, style: const TextStyle(color: Color(0xFFB9C8F0), fontSize: 13)),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Footer extends StatelessWidget {
  const _Footer();

  @override
  Widget build(BuildContext context) => Text(
    tr('Mhasbi · le comptable de poche des restaurants'),
    textAlign: TextAlign.center,
    style: const TextStyle(color: AppColors.muted, fontSize: 12),
  );
}
