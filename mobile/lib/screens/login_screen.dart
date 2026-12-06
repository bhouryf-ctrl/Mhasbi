import 'package:material_ui/material_ui.dart';

import '../core/i18n.dart';
import '../core/session.dart';
import '../ui/widgets.dart';
import 'signup_screen.dart';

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
    } finally {
      if (mounted) setState(() => _waiting = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Form(
                  key: _form,
                  child: AutofillGroup(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(18),
                        child: Image.asset('assets/logo.png', width: 84, height: 84, semanticLabel: 'Logo Mhasbi'),
                      ),
                      const SizedBox(height: 12),
                      const Text('Mhasbi', textAlign: TextAlign.center, style: TextStyle(fontFamily: 'Audiowide', fontSize: 34, color: Color(0xFF123C8C), letterSpacing: .5)),
                      Text(tr('Le stock, la caisse et les comptes de votre commerce'), textAlign: TextAlign.center, style: const TextStyle(color: AppColors.muted)),
                      const SizedBox(height: 16),
                      const LanguageSwitch(),
                      const SizedBox(height: 24),
                      TextFormField(
                        controller: _email,
                        keyboardType: TextInputType.emailAddress,
                        autofillHints: const [AutofillHints.email],
                        textInputAction: TextInputAction.next,
                        decoration: InputDecoration(labelText: tr('Adresse e-mail'), prefixIcon: Icon(Icons.mail_outline)),
                        validator: (v) => (v ?? '').contains('@') ? null : tr('Adresse e-mail attendue'),
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _password,
                        obscureText: _hidden,
                        autofillHints: const [AutofillHints.password],
                        onFieldSubmitted: (_) => _submit(),
                        decoration: InputDecoration(
                          labelText: tr('Mot de passe'),
                          prefixIcon: const Icon(Icons.lock_outline),
                          suffixIcon: IconButton(
                            tooltip: _hidden ? tr('Afficher') : tr('Masquer'),
                            icon: Icon(_hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                            onPressed: () => setState(() => _hidden = !_hidden),
                          ),
                        ),
                        validator: (v) => (v ?? '').isEmpty ? tr('Mot de passe obligatoire') : null,
                      ),
                      const SizedBox(height: 24),
                      ActionButton(label: tr('Se connecter'), onPressed: _submit),
                      if (_waiting) const SlowHint(),
                      const SizedBox(height: 12),
                      TextButton(
                        onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SignupScreen())),
                        child: Text(tr('Nouveau sur Mhasbi ? Créer un compte')),
                      ),
                      if (_demo) ...[
                        const SizedBox(height: 8),
                        Text(tr('Essayer avec un autre rôle :'), textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted, fontSize: 13)),
                        const SizedBox(height: 6),
                        Wrap(alignment: WrapAlignment.center, spacing: 8, children: [
                          for (final (label, email) in [(tr('Propriétaire'), 'demo@mhasbi.test'), (tr('Gérante'), 'gerante@mhasbi.test'), (tr('Employée'), 'caisse@mhasbi.test')])
                            ChoiceChip(label: Text(label), selected: _email.text == email, onSelected: (_) => setState(() => _email.text = email)),
                        ]),
                      ],
                    ]),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
}
