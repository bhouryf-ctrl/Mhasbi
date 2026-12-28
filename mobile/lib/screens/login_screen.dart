import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/api.dart';
import '../core/i18n.dart';
import '../core/session.dart';
import '../ui/room_plan.dart';
import '../ui/widgets.dart';
import 'signup_screen.dart';

/// Textes posés sur le fond bleu nuit de la page.
const _onNight = Color(0xFFFFFFFF);
const _softOnNight = Color(0xFFC5CFE6);

/// Connexion, sur fond bleu nuit : à gauche l'accroche et un exemple de salle, à droite le formulaire dans sa carte.
/// Sur téléphone, le formulaire tout de suite, le reste ensuite.
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _form = GlobalKey<FormState>();
  // Démo en ligne (--dart-define=DEMO=true) : accès pré-rempli
  static const _demo = bool.fromEnvironment('DEMO');
  // Lien d'invitation (/app/?email=...) : l'identifiant est déjà rempli
  final _email = TextEditingController(text: _demo ? 'demo@mhasbi.test' : Uri.base.queryParameters['email']);
  final _password = TextEditingController(text: _demo ? 'demo-mhasbi-2026' : null);
  final _code = TextEditingController();
  final _codeFocus = FocusNode();
  bool _hidden = true;
  bool _waiting = false;
  // Double authentification : le mot de passe est juste, le code à 6 chiffres est demandé
  bool _askCode = false;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _code.dispose();
    _codeFocus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _waiting = true);
    try {
      await SessionScope.of(context).login(_email.text, _password.text, code: _askCode ? _code.text.trim() : null);
    } catch (e) {
      if (e is ApiException && e.twoFactor && !_askCode && mounted) {
        // Premier passage : pas d'erreur, on demande simplement le code
        setState(() => _askCode = true);
        WidgetsBinding.instance.addPostFrameCallback((_) => _codeFocus.requestFocus());
        return;
      }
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
    backgroundColor: Palette.current.sidebar,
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
                    Row(children: [const _Brand(), const Spacer(), const _LanguageMenu()]),
                    const SizedBox(height: 18),
                    _card(_formBody()),
                    const SizedBox(height: 26),
                    const _Benefits(),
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

  /// Le formulaire dans sa carte, à une largeur de lecture.
  Widget _card(Widget child) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 472),
    child: Material(
      color: Palette.current.background,
      borderRadius: BorderRadius.circular(24),
      child: Padding(padding: EdgeInsets.all(MediaQuery.sizeOf(context).width >= 900 ? 36 : 22), child: child),
    ),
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
    ],
  );

  Widget _formBody() {
    InputDecoration field(String hint, IconData icon, {Widget? suffix}) => InputDecoration(hintText: hint, prefixIcon: Icon(icon, size: 20), suffixIcon: suffix);
    Widget label(String text) => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        text,
        style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14, color: AppColors.text),
      ),
    );
    return Padding(
      padding: EdgeInsets.zero,
      child: Form(
        key: _form,
        child: AutofillGroup(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(header: true, child: Text(tr('Bon retour'), style: TypeScale.h1)),
              const SizedBox(height: 8),
              Text(tr('Connectez-vous pour retrouver votre établissement.'), style: TextStyle(color: AppColors.muted, fontSize: 14.5, height: 1.45)),
              const SizedBox(height: 24),
              label(tr('Adresse e-mail')),
              TextFormField(
                controller: _email,
                keyboardType: TextInputType.emailAddress,
                autofillHints: const [AutofillHints.email],
                textInputAction: TextInputAction.next,
                decoration: field('vous@exemple.tn', Symbols.mail_rounded),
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
                        style: TextStyle(color: AppColors.navySoft, fontWeight: FontWeight.w600, fontSize: 13.5),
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
                  Symbols.lock_rounded,
                  suffix: IconButton(
                    tooltip: _hidden ? tr('Afficher') : tr('Masquer'),
                    icon: Icon(_hidden ? Symbols.visibility_rounded : Symbols.visibility_off_rounded),
                    onPressed: () => setState(() => _hidden = !_hidden),
                  ),
                ),
                validator: (v) => (v ?? '').isEmpty ? tr('Mot de passe obligatoire') : null,
              ),
              if (_askCode) ...[
                const SizedBox(height: 16),
                Text(tr('Double authentification : entrez le code à 6 chiffres affiché dans votre application d\'authentification.'), style: TextStyle(color: AppColors.navySoft, fontSize: 13.5)),
                const SizedBox(height: 8),
                TextFormField(
                  controller: _code,
                  focusNode: _codeFocus,
                  keyboardType: TextInputType.number,
                  autofillHints: const [AutofillHints.oneTimeCode],
                  maxLength: 6,
                  onFieldSubmitted: (_) => _submit(),
                  decoration: field(tr('Code à 6 chiffres'), Symbols.pin_rounded),
                  validator: (v) => RegExp(r'^\d{6}$').hasMatch((v ?? '').trim()) ? null : tr('Entrez les 6 chiffres du code'),
                ),
              ],
              const SizedBox(height: 24),
              SizedBox(
                height: 50,
                child: FilledButton(
                  style: FilledButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.field))),
                  onPressed: _waiting ? null : _submit,
                  child: _waiting ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white)) : Text(tr('Se connecter')),
                ),
              ),
              if (_waiting) const SlowHint(),
              const SizedBox(height: 20),
              Divider(height: 1, color: AppColors.line),
              const SizedBox(height: 16),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(tr('Nouveau sur Mhasbi ?'), style: TextStyle(color: AppColors.text, fontSize: 14)),
                  const SizedBox(width: 4),
                  InkWell(
                    onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SignupScreen())),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Text(
                        tr('Créer un compte'),
                        style: TextStyle(color: AppColors.navySoft, fontWeight: FontWeight.w600, fontSize: 14, decoration: TextDecoration.underline, decorationColor: AppColors.navySoft),
                      ),
                    ),
                  ),
                ],
              ),
              Text(tr('Gérant ou salarié ? Utilisez l\'e-mail donné par le propriétaire.'), style: TextStyle(color: AppColors.muted, fontSize: 13.5)),
              if (_demo) ...[
                const SizedBox(height: 16),
                Text(tr('Essayer avec un autre rôle :'), style: TextStyle(color: AppColors.muted, fontSize: 13)),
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

/// Côté gauche sur ordinateur : le logo, l'accroche, un exemple de salle et les trois atouts.
class _Showcase extends StatelessWidget {
  const _Showcase();

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(48, 36, 24, 28),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: box.maxHeight - 64),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const _Brand(),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr('Mhasbi tient les comptes.'),
                      style: TypeScale.display.copyWith(color: _onNight, height: 1.08, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 10),
                    Text(tr('Sur téléphone et ordinateur · En français, en arabe et en tounsi'), style: TypeScale.body.copyWith(color: _softOnNight)),
                    const SizedBox(height: 22),
                    const _RoomSample(),
                    const SizedBox(height: 22),
                    const _Benefits(),
                  ],
                ),
              ),
            ),
            const _Footer(),
          ],
        ),
      ),
    ),
  );
}

/// Le plan de salle de l'application, en décor : des numéros et des couleurs, aucune donnée.
class _RoomSample extends StatelessWidget {
  const _RoomSample();

  static const _tables = [(3, 'square', RoomState.booked), (4, 'square', RoomState.free), (5, 'round', RoomState.seated), (6, 'square', RoomState.free)];

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: IgnorePointer(
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: const Color(0x33FFFFFF)),
        ),
        child: RoomPlan(
          measured: false,
          tables: [
            for (final (i, (n, shape, _)) in _tables.indexed) {'id': n, 'number': n, 'x': i, 'y': 0, 'seats': 4, 'shape': shape},
          ],
          tint: (t) => roomTint(_tables.firstWhere((x) => x.$1 == t['id']).$3),
          note: (_) => '',
        ),
      ),
    ),
  );
}

/// Les trois choses que fait Mhasbi, avec leur pictogramme.
class _Benefits extends StatelessWidget {
  const _Benefits();

  @override
  Widget build(BuildContext context) {
    final items = [
      (Symbols.photo_camera_rounded, tr('Factures lues en photo'), tr('Prenez la facture en photo : Mhasbi la lit et la range.')),
      (Symbols.point_of_sale_rounded, tr('Stock et caisse à jour'), tr('Les ventes sortent du stock, la caisse est comptée chaque soir.')),
      (Symbols.schedule_rounded, tr('Matin, soir : tout est compté'), tr('Planning par poste, présence et ventes de chaque service.')),
    ];
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: 440),
      child: Column(
        children: [
          for (final (icon, title, sub) in items)
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(icon, size: 24, color: AppColors.gold),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: TypeScale.h3.copyWith(color: _onNight)),
                        const SizedBox(height: 2),
                        Text(sub, style: TypeScale.table.copyWith(color: _softOnNight)),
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
  const _Brand();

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
            style: TextStyle(fontFamily: 'Audiowide', fontSize: 20, height: 1.1, color: _onNight, letterSpacing: .6),
          ),
          // Le nom en arabe, toujours affiché : c'est une partie du logo, pas une traduction.
          Text(
            'محاسبي',
            textDirection: TextDirection.rtl,
            style: TextStyle(fontFamily: 'NotoSansArabic', fontWeight: FontWeight.w600, fontSize: 17, height: 1.25, color: AppColors.gold),
          ),
        ],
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
          color: const Color(0x1FFFFFFF),
          borderRadius: BorderRadius.circular(Radii.field),
          border: Border.all(color: const Color(0x33FFFFFF)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Symbols.language_rounded, size: 16, color: _onNight),
            const SizedBox(width: 6),
            Text(
              Lang.supported[lang.code] ?? lang.code,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: _onNight),
            ),
            const Icon(Symbols.arrow_drop_down_rounded, size: 20, color: _onNight),
          ],
        ),
      ),
    ),
  );
}

class _Footer extends StatelessWidget {
  const _Footer();

  @override
  Widget build(BuildContext context) => Text(tr('Mhasbi · le comptable de poche des cafés, restaurants et commerces'), style: const TextStyle(color: _softOnNight, fontSize: 13));
}
