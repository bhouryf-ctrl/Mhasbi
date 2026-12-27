import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:share_plus/share_plus.dart';

import '../core/i18n.dart';
import '../core/api.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';

Map<String, String> get _roleHelp => {
  'manager': tr('Tout le travail quotidien : documents, stock, charges, planning. Pas les comptes ni les réglages.'),
  'employee': tr('Envoie les photos des factures et des tickets, compte la caisse, voit son planning.'),
};

/// Comptes de l'établissement (propriétaire seulement).
class AccountsScreen extends StatelessWidget {
  const AccountsScreen({super.key});

  Future<void> _edit(BuildContext context, Future<void> Function() reload, [Json? account]) async {
    final api = SessionScope.api(context);
    final employees = (await api.get('/api/employees') as List).cast<Json>().where((e) => e['active'] == true || e['id'] == account?['employeeId']).toList();
    if (!context.mounted) return;
    final result = await showModalBottomSheet<Json?>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _AccountEditor(account: account, employees: employees, api: api),
    );
    await reload();
    if (result != null && context.mounted) await showTemporaryPassword(context, result);
  }

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    final owner = SessionScope.of(context).me?.isOwner ?? false;
    final loader = GlobalKey<LoaderState<List<Json>>>();
    Future<void> reload() async => loader.currentState?.reload();
    return Scaffold(
      appBar: PageBar(
        title: Text(tr('Comptes et accès')),
        actions: [if (owner) PageAction(onPressed: () => _edit(context, reload), icon: Symbols.person_add_alt_rounded, label: tr('Ajouter un compte'))],
      ),
      body: Loader<List<Json>>(
        key: loader,
        load: () async => (await api.get('/api/accounts') as List).cast<Json>(),
        builder: (context, accounts, _) => ScreenList(
          children: [
            Text(
              tr('Chaque personne a son propre accès. Vous voyez qui a envoyé un ticket ou compté la caisse, et vous retirez un accès d\'un geste quand quelqu\'un part.'),
              style: TextStyle(color: AppColors.muted),
            ),
            const SizedBox(height: 12),
            if (!owner) ...[
              Notice(tr('Vous pouvez activer ou désactiver l\'accès des employés. Le propriétaire crée les comptes et choisit les rôles.'), tone: Tone.info, icon: Symbols.info_rounded),
              const SizedBox(height: 12),
            ],
            RowsCard(
              children: [
                for (final a in accounts)
                  if (!owner && a['role'] == 'employee')
                    Row(
                      children: [
                        Expanded(
                          child: InfoRow(label: a['displayName'] as String, sub: [breakableEmail(a['email'] as String), a['active'] == true ? tr('accès autorisé') : tr('accès retiré')].join(' · ')),
                        ),
                        Switch(
                          value: a['active'] == true,
                          onChanged: (active) async {
                            try {
                              await api.put('/api/accounts/${a['id']}', {'active': active});
                              await reload();
                              if (context.mounted) showDone(context, active ? tr('Accès de {0} rétabli.', [a['displayName']]) : tr('Accès de {0} retiré : déconnecté.', [a['displayName']]));
                            } catch (e) {
                              if (context.mounted) showError(context, e);
                            }
                          },
                        ),
                      ],
                    )
                  else
                    InfoRow(
                      leading: CircleAvatar(
                        backgroundColor: a['active'] == true ? AppColors.accentSoft : AppColors.line,
                        child: Text((a['displayName'] as String).substring(0, 1).toUpperCase(), style: TextStyle(color: a['active'] == true ? AppColors.accent : AppColors.muted)),
                      ),
                      label: '${a['displayName']}${a['me'] == true ? ' (${tr('vous')})' : ''}',
                      sub: [
                        breakableEmail(a['email'] as String),
                        if (a['employee'] != null) tr('planning : {0}', [a['employee']]),
                        if (a['active'] != true) tr('accès retiré'),
                      ].join(' · '),
                      value: trServer(a['roleLabel'] as String?),
                      onTap: !owner || a['role'] == 'owner' ? null : () => _edit(context, reload, a),
                    ),
              ],
            ),
            SectionTitle(tr('Droits d\'accès')),
            RowsCard(
              children: [
                InfoRow(label: tr('Propriétaire'), sub: tr('Tout, y compris les comptes et les réglages de l\'établissement.')),
                InfoRow(label: tr('Gérant'), sub: tr('Tout le travail quotidien : documents, stock, charges, planning.')),
                InfoRow(label: tr('Employé'), sub: tr('Envoie les photos des factures et des tickets, compte la caisse, voit son planning.')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Affiche le mot de passe provisoire, une seule fois. Avec une invitation : dit si l'e-mail est parti,
/// sinon propose de partager le message (WhatsApp, SMS…) qui contient le café, les liens, l'identifiant et le mot de passe.
Future<void> showTemporaryPassword(BuildContext context, Json result) {
  final password = result['temporaryPassword'] as String;
  final invitation = result['invitation'] == null ? null : trServer(result['invitation'] as String);
  final sent = result['emailSent'] == true;
  final email = (result['account'] as Json?)?['email'] as String? ?? '';
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(invitation == null ? tr('Mot de passe provisoire') : tr('Invitation')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (invitation != null && sent)
            Notice(
              tr('Invitation envoyée par e-mail à {0} : le nom de l\'établissement, le lien de l\'appli, l\'identifiant et ce mot de passe.', [email]),
              tone: Tone.ok,
              icon: Symbols.mark_email_read_rounded,
            )
          else if (invitation != null)
            Notice(
              result['emailConfigured'] == true
                  ? tr('L\'e-mail n\'a pas pu partir. Partagez l\'invitation autrement (WhatsApp, SMS) avec le bouton ci-dessous.')
                  : tr('L\'envoi d\'e-mails n\'est pas encore réglé sur le serveur. Partagez l\'invitation (WhatsApp, SMS) avec le bouton ci-dessous.'),
              tone: Tone.info,
              icon: Symbols.share_rounded,
            )
          else
            Text(tr('Transmettez-le à la personne. Il ne sera plus affiché : elle le changera dans « Mon compte ».')),
          const SizedBox(height: 16),
          Center(
            child: SelectableText(
              password,
              style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w600, letterSpacing: 1.5, fontFamily: 'monospace'),
            ),
          ),
          if (invitation != null) ...[
            const SizedBox(height: 8),
            Text(
              tr('À la première connexion, la personne choisit son propre mot de passe.'),
              style: TextStyle(color: AppColors.muted, fontSize: 13),
              textAlign: TextAlign.center,
            ),
          ],
        ],
      ),
      actions: [
        if (invitation != null)
          TextButton.icon(
            icon: const Icon(Symbols.share_rounded, size: 20),
            label: Text(tr('Partager l\'invitation')),
            onPressed: () => SharePlus.instance.share(ShareParams(text: invitation, subject: trServer(result['invitationSubject'] as String?))),
          ),
        TextButton.icon(
          icon: const Icon(Symbols.content_copy_rounded, size: 20),
          label: Text(invitation == null ? tr('Copier') : tr('Copier le message')),
          onPressed: () {
            Clipboard.setData(ClipboardData(text: invitation ?? password));
            showDone(context, invitation == null ? tr('Mot de passe copié') : tr('Invitation copiée'));
          },
        ),
        FilledButton(onPressed: () => Navigator.pop(context), child: Text(tr('C\'est noté'))),
      ],
    ),
  );
}

class _AccountEditor extends StatefulWidget {
  const _AccountEditor({required this.account, required this.employees, required this.api});

  final Json? account;
  final List<Json> employees;
  final Api api;

  @override
  State<_AccountEditor> createState() => _AccountEditorState();
}

class _AccountEditorState extends State<_AccountEditor> {
  late final _email = TextEditingController(text: widget.account?['email'] as String?);
  late final _name = TextEditingController(text: widget.account?['name'] as String?);
  late String _role = widget.account?['role'] as String? ?? 'employee';
  late int? _employee = widget.account?['employeeId'] as int?;
  late bool _active = widget.account?['active'] as bool? ?? true;
  bool _invite = true;

  bool get _isNew => widget.account == null;

  @override
  void dispose() {
    _email.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final body = {'name': _name.text.trim(), 'role': _role, 'employeeId': _employee};
    if (_isNew) {
      final result = await widget.api.post('/api/accounts', {...body, 'email': _email.text.trim(), 'invite': _invite}) as Json;
      if (!_invite) result.remove('invitation');
      if (mounted) Navigator.pop(context, result);
    } else {
      await widget.api.put('/api/accounts/${widget.account!['id']}', {...body, 'active': _active});
      if (mounted) Navigator.pop(context);
    }
  }

  Future<void> _reset() async {
    final result = await widget.api.post('/api/accounts/${widget.account!['id']}/reset-password') as Json;
    if (mounted) Navigator.pop(context, result);
  }

  Future<void> _sendInvitation() async {
    final result = await widget.api.post('/api/accounts/${widget.account!['id']}/invite') as Json;
    if (mounted) Navigator.pop(context, result);
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
    child: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(_isNew ? tr('Nouveau compte') : widget.account!['email'] as String, style: AppText.h2),
          const SizedBox(height: 12),
          if (_isNew) ...[
            TextField(
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              autocorrect: false,
              decoration: InputDecoration(labelText: tr('Adresse e-mail (sert d\'identifiant)')),
            ),
            const SizedBox(height: 12),
          ],
          TextField(
            controller: _name,
            textCapitalization: TextCapitalization.words,
            decoration: InputDecoration(labelText: tr('Nom affiché')),
          ),
          const SizedBox(height: 12),
          SegmentedButton<String>(
            segments: [
              ButtonSegment(value: 'manager', label: Text(tr('Gérant')), icon: Icon(Symbols.manage_accounts_rounded)),
              ButtonSegment(value: 'employee', label: Text(tr('Employé')), icon: Icon(Symbols.badge_rounded)),
            ],
            selected: {_role},
            onSelectionChanged: (s) => setState(() => _role = s.first),
          ),
          const SizedBox(height: 6),
          Text(_roleHelp[_role]!, style: TextStyle(color: AppColors.muted, fontSize: 13)),
          const SizedBox(height: 12),
          DropdownButtonFormField<int?>(
            initialValue: _employee,
            decoration: InputDecoration(labelText: tr('Personne du planning'), helperText: tr('Elle verra ses services dans l\'application')),
            items: [
              DropdownMenuItem(value: null, child: Text(tr('Aucune'))),
              for (final e in widget.employees) DropdownMenuItem(value: e['id'] as int, child: Text(e['name'] as String)),
            ],
            onChanged: (v) => setState(() => _employee = v),
          ),
          if (_isNew)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(tr('Envoyer l\'invitation par e-mail')),
              subtitle: Text(tr('Le nom de l\'établissement, le lien de l\'appli, l\'identifiant et le mot de passe provisoire.')),
              value: _invite,
              onChanged: (v) => setState(() => _invite = v),
            ),
          if (!_isNew)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(tr('Accès autorisé')),
              subtitle: Text(tr('Retirez l\'accès quand la personne part : elle est déconnectée, son historique reste.')),
              value: _active,
              onChanged: (v) => setState(() => _active = v),
            ),
          const SizedBox(height: 16),
          ActionButton(label: _isNew ? tr('Créer le compte') : tr('Enregistrer'), onPressed: _save),
          if (!_isNew) ...[
            const SizedBox(height: 10),
            ActionButton(label: tr('Renvoyer l\'invitation (nouveau mot de passe)'), icon: Symbols.forward_to_inbox_rounded, secondary: true, onPressed: _active ? _sendInvitation : null),
            const SizedBox(height: 10),
            ActionButton(label: tr('Nouveau mot de passe provisoire'), icon: Symbols.key_rounded, secondary: true, onPressed: _reset),
          ],
        ],
      ),
    ),
  );
}

/// Mon compte : nom, mot de passe, résumé du soir.
class MyAccountScreen extends StatefulWidget {
  const MyAccountScreen({super.key});

  @override
  State<MyAccountScreen> createState() => _MyAccountScreenState();
}

class _MyAccountScreenState extends State<MyAccountScreen> {
  late final _name = TextEditingController(text: SessionScope.of(context).me?.name);
  final _current = TextEditingController();
  final _new = TextEditingController();

  @override
  void dispose() {
    for (final c in [_name, _current, _new]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _update(Json body, String done) async {
    final session = SessionScope.of(context);
    await session.api.patch('/api/me', body);
    await session.refreshMe();
    if (mounted) showDone(context, done);
  }

  @override
  Widget build(BuildContext context) {
    final me = SessionScope.of(context).me!;
    return Scaffold(
      appBar: PageBar(title: Text(tr('Mon compte'))),
      body: ScreenList(
        children: [
          RowsCard(
            children: [InfoRow(label: me.email, sub: '${me.roleLabel} · ${me.cafe}')],
          ),
          SectionTitle(tr('Langue')),
          const LanguageSwitch(),
          SectionTitle(tr('Nom affiché')),
          TextField(
            controller: _name,
            textCapitalization: TextCapitalization.words,
            decoration: InputDecoration(labelText: tr('Prénom')),
          ),
          const SizedBox(height: 10),
          ActionButton(label: tr('Enregistrer le nom'), secondary: true, onPressed: () => _update({'name': _name.text.trim()}, tr('Nom enregistré.'))),
          if (me.canManage) ...[
            SectionTitle(tr('Résumé du soir')),
            Card(
              child: SwitchListTile(
                title: Text(tr('Recevoir le résumé par e-mail')),
                subtitle: Text(tr('Chaque soir à {0} : ventes, écart de caisse, pertes, factures reçues, équipe du lendemain.', [me.email])),
                value: me.eveningSummary,
                onChanged: (v) async {
                  try {
                    await _update({'eveningSummary': v}, v ? tr('Résumé du soir activé.') : tr('Résumé du soir arrêté.'));
                  } catch (e) {
                    if (context.mounted) showError(context, e);
                  }
                },
              ),
            ),
          ],
          SectionTitle(tr('Mot de passe')),
          TextField(
            controller: _current,
            obscureText: true,
            decoration: InputDecoration(labelText: tr('Mot de passe actuel (ou provisoire)')),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _new,
            obscureText: true,
            decoration: InputDecoration(labelText: tr('Nouveau mot de passe'), helperText: tr('Au moins 12 caractères')),
          ),
          const SizedBox(height: 12),
          ActionButton(
            label: tr('Changer le mot de passe'),
            icon: Symbols.lock_rounded,
            onPressed: () async {
              await _update({'currentPassword': _current.text, 'newPassword': _new.text}, tr('Mot de passe changé.'));
              _current.clear();
              _new.clear();
            },
          ),
          SectionTitle(tr('Double authentification')),
          _TwoFactorCard(active: me.twoFactor),
        ],
      ),
    );
  }
}

/// Double authentification facultative : un code à 6 chiffres de l'application d'authentification
/// (Google Authenticator, Microsoft Authenticator…) en plus du mot de passe.
class _TwoFactorCard extends StatefulWidget {
  const _TwoFactorCard({required this.active});

  final bool active;

  @override
  State<_TwoFactorCard> createState() => _TwoFactorCardState();
}

class _TwoFactorCardState extends State<_TwoFactorCard> {
  final _code = TextEditingController();
  final _password = TextEditingController();
  Json? _setup;

  @override
  void dispose() {
    _code.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _start() => _run(() async {
    final setup = await SessionScope.api(context).post('/api/me/two-factor', {'password': _password.text}) as Json;
    _password.clear();
    setState(() => _setup = setup);
  });

  Future<void> _enable() => _run(() async {
    final session = SessionScope.of(context);
    await session.api.post('/api/me/two-factor/enable', {'code': _code.text.trim()});
    await session.refreshMe();
    _code.clear();
    if (!mounted) return;
    setState(() => _setup = null);
    showDone(context, tr('Double authentification activée : la connexion demandera le code.'));
  });

  Future<void> _disable() => _run(() async {
    final session = SessionScope.of(context);
    await session.api.post('/api/me/two-factor/disable', {'password': _password.text, 'code': _code.text.trim()});
    await session.refreshMe();
    _code.clear();
    _password.clear();
    if (mounted) showDone(context, tr('Double authentification désactivée.'));
  });

  @override
  Widget build(BuildContext context) {
    final codeField = TextField(
      controller: _code,
      keyboardType: TextInputType.number,
      maxLength: 6,
      decoration: InputDecoration(labelText: tr('Code à 6 chiffres')),
    );
    if (widget.active) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          RowsCard(
            children: [InfoRow(label: tr('Active'), sub: tr('La connexion demande votre mot de passe et le code de votre téléphone.'))],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _password,
            obscureText: true,
            decoration: InputDecoration(labelText: tr('Mot de passe')),
          ),
          const SizedBox(height: 12),
          codeField,
          ActionButton(label: tr('Désactiver'), secondary: true, icon: Symbols.lock_open_rounded, onPressed: _disable),
        ],
      );
    }
    final setup = _setup;
    if (setup == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('Protégez votre compte : même avec votre mot de passe, personne ne pourra se connecter sans le code affiché sur votre téléphone.')),
          const SizedBox(height: 12),
          TextField(
            controller: _password,
            obscureText: true,
            decoration: InputDecoration(labelText: tr('Mot de passe actuel')),
          ),
          const SizedBox(height: 12),
          ActionButton(label: tr('Activer la double authentification'), icon: Symbols.verified_user_rounded, onPressed: _start),
        ],
      );
    }
    final qr = (setup['qr'] as String).split(',').last;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          tr('1. Installez une application d\'authentification (Google Authenticator, Microsoft Authenticator…).\n2. Scannez ce QR code avec elle.\n3. Entrez le code à 6 chiffres qu\'elle affiche.'),
        ),
        const SizedBox(height: 12),
        Center(child: Image.memory(base64Decode(qr), width: 200, height: 200)),
        const SizedBox(height: 8),
        SelectableText(tr('Sans appareil photo, entrez cette clé : {0}', [setup['secret']]), textAlign: TextAlign.center),
        const SizedBox(height: 12),
        codeField,
        ActionButton(label: tr('Confirmer et activer'), icon: Symbols.check_rounded, onPressed: _enable),
      ],
    );
  }
}
