import 'package:material_ui/material_ui.dart';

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

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    await SessionScope.of(context).login(_email.text, _password.text);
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
                      const Text('Le stock, la caisse et les comptes de votre commerce', textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted)),
                      const SizedBox(height: 32),
                      TextFormField(
                        controller: _email,
                        keyboardType: TextInputType.emailAddress,
                        autofillHints: const [AutofillHints.email],
                        textInputAction: TextInputAction.next,
                        decoration: const InputDecoration(labelText: 'Adresse e-mail', prefixIcon: Icon(Icons.mail_outline)),
                        validator: (v) => (v ?? '').contains('@') ? null : 'Adresse e-mail attendue',
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _password,
                        obscureText: _hidden,
                        autofillHints: const [AutofillHints.password],
                        onFieldSubmitted: (_) => _submit(),
                        decoration: InputDecoration(
                          labelText: 'Mot de passe',
                          prefixIcon: const Icon(Icons.lock_outline),
                          suffixIcon: IconButton(
                            tooltip: _hidden ? 'Afficher' : 'Masquer',
                            icon: Icon(_hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                            onPressed: () => setState(() => _hidden = !_hidden),
                          ),
                        ),
                        validator: (v) => (v ?? '').isEmpty ? 'Mot de passe obligatoire' : null,
                      ),
                      const SizedBox(height: 24),
                      ActionButton(label: 'Se connecter', onPressed: _submit),
                      const SizedBox(height: 12),
                      TextButton(
                        onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SignupScreen())),
                        child: const Text('Nouveau sur Mhasbi ? Créer un compte'),
                      ),
                      if (_demo) ...[
                        const SizedBox(height: 8),
                        const Text('Essayer avec un autre rôle :', textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted, fontSize: 13)),
                        const SizedBox(height: 6),
                        Wrap(alignment: WrapAlignment.center, spacing: 8, children: [
                          for (final (label, email) in const [('Propriétaire', 'demo@mhasbi.test'), ('Gérante', 'gerante@mhasbi.test'), ('Employée', 'caisse@mhasbi.test')])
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
