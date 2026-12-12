import 'package:material_ui/material_ui.dart';

import '../core/i18n.dart';
import '../core/session.dart';
import '../ui/widgets.dart';

/// Première connexion avec le mot de passe provisoire donné par le propriétaire :
/// la personne choisit le sien avant d'utiliser l'application.
class ChoosePasswordScreen extends StatefulWidget {
  const ChoosePasswordScreen({super.key});

  @override
  State<ChoosePasswordScreen> createState() => _ChoosePasswordScreenState();
}

class _ChoosePasswordScreenState extends State<ChoosePasswordScreen> {
  final _current = TextEditingController();
  final _new = TextEditingController();
  final _confirm = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _current.dispose();
    _new.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_new.text.length < 12) {
      setState(() => _error = tr('Le nouveau mot de passe doit faire au moins 12 caractères.'));
      return;
    }
    if (_new.text != _confirm.text) {
      setState(() => _error = tr('Les deux mots de passe ne sont pas identiques.'));
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final session = SessionScope.of(context);
    try {
      await session.api.patch('/api/me', {'currentPassword': _current.text, 'newPassword': _new.text});
      await session.refreshMe();
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        showError(context, e);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: AutofillGroup(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Image.asset('assets/logo.png', width: 56, height: 56, semanticLabel: 'Logo Mhasbi'),
                        const SizedBox(height: 16),
                        Text(
                          tr('Choisissez votre mot de passe'),
                          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: AppColors.navy),
                        ),
                        const SizedBox(height: 6),
                        Text(tr('Vous vous êtes connecté avec un mot de passe provisoire. Choisissez le vôtre : vous seul le connaîtrez.'), style: const TextStyle(color: AppColors.muted)),
                        const SizedBox(height: 20),
                        TextField(
                          controller: _current,
                          obscureText: true,
                          autofillHints: const [AutofillHints.password],
                          decoration: InputDecoration(labelText: tr('Mot de passe provisoire')),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _new,
                          obscureText: true,
                          autofillHints: const [AutofillHints.newPassword],
                          decoration: InputDecoration(labelText: tr('Nouveau mot de passe'), helperText: tr('12 caractères au moins')),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _confirm,
                          obscureText: true,
                          decoration: InputDecoration(labelText: tr('Confirmez le nouveau mot de passe')),
                          onSubmitted: (_) => _saving ? null : _save(),
                        ),
                        if (_error != null) ...[const SizedBox(height: 12), Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))],
                        const SizedBox(height: 20),
                        FilledButton(
                          onPressed: _saving ? null : _save,
                          child: _saving ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : Text(tr('Enregistrer et continuer')),
                        ),
                        TextButton(onPressed: session.logout, child: Text(tr('Se déconnecter'))),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
