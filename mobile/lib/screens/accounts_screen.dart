import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';

const _roleHelp = {
  'manager': 'Tout le travail quotidien : documents, stock, charges, planning. Pas les comptes ni les réglages.',
  'employee': 'Envoie les photos des factures et des tickets, compte la caisse, voit son planning.',
};

/// Comptes de l'établissement (propriétaire seulement).
class AccountsScreen extends StatelessWidget {
  const AccountsScreen({super.key});

  Future<void> _edit(BuildContext context, Future<void> Function() reload, [Json? account]) async {
    final api = SessionScope.api(context);
    final employees = (await api.get('/api/employees') as List).cast<Json>().where((e) => e['active'] == true || e['id'] == account?['employeeId']).toList();
    if (!context.mounted) return;
    final password = await showModalBottomSheet<String?>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _AccountEditor(account: account, employees: employees, api: api),
    );
    await reload();
    if (password != null && context.mounted) await showTemporaryPassword(context, password);
  }

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    final owner = SessionScope.of(context).me?.isOwner ?? false;
    final loader = GlobalKey<LoaderState<List<Json>>>();
    Future<void> reload() async => loader.currentState?.reload();
    return Scaffold(
      appBar: AppBar(title: const Text('Comptes et accès')),
      floatingActionButton: !owner ? null : FloatingActionButton.extended(
        onPressed: () => _edit(context, reload),
        icon: const Icon(Icons.person_add_alt),
        label: const Text('Ajouter un compte'),
      ),
      body: Loader<List<Json>>(
        key: loader,
        load: () async => (await api.get('/api/accounts') as List).cast<Json>(),
        builder: (context, accounts, _) => ScreenList(bottom: 96, children: [
          const Text(
            'Chaque personne a son propre accès. Vous voyez qui a envoyé un ticket ou compté la caisse, et vous retirez un accès d\'un geste quand quelqu\'un part.',
            style: TextStyle(color: AppColors.muted),
          ),
          const SizedBox(height: 12),
          if (!owner) ...[
            const Notice('Vous pouvez activer ou désactiver l\'accès des employés. Le propriétaire crée les comptes et choisit les rôles.', tone: Tone.info, icon: Icons.info_outline),
            const SizedBox(height: 12),
          ],
          RowsCard(children: [
            for (final a in accounts)
              if (!owner && a['role'] == 'employee')
                Row(children: [
                  Expanded(
                    child: InfoRow(
                      label: a['displayName'] as String,
                      sub: [a['email'], a['active'] == true ? 'accès autorisé' : 'accès retiré'].join(' · '),
                    ),
                  ),
                  Switch(
                    value: a['active'] == true,
                    onChanged: (active) async {
                      try {
                        await api.put('/api/accounts/${a['id']}', {'active': active});
                        await reload();
                        if (context.mounted) showDone(context, active ? 'Accès de ${a['displayName']} rétabli.' : 'Accès de ${a['displayName']} retiré : déconnecté.');
                      } catch (e) {
                        if (context.mounted) showError(context, e);
                      }
                    },
                  ),
                ])
              else
              InfoRow(
                leading: CircleAvatar(
                  backgroundColor: a['active'] == true ? AppColors.accentSoft : AppColors.line,
                  child: Text((a['displayName'] as String).substring(0, 1).toUpperCase(),
                      style: TextStyle(color: a['active'] == true ? AppColors.accent : AppColors.muted)),
                ),
                label: '${a['displayName']}${a['me'] == true ? ' (vous)' : ''}',
                sub: [a['email'], if (a['employee'] != null) 'planning : ${a['employee']}', if (a['active'] != true) 'accès retiré'].join(' · '),
                value: a['roleLabel'] as String?,
                onTap: !owner || a['role'] == 'owner' ? null : () => _edit(context, reload, a),
              ),
          ]),
          const SectionTitle('Qui peut faire quoi'),
          const RowsCard(children: [
            InfoRow(label: 'Propriétaire', sub: 'Tout, y compris les comptes et les réglages de l\'établissement.'),
            InfoRow(label: 'Gérant', sub: 'Tout le travail quotidien : documents, stock, charges, planning.'),
            InfoRow(label: 'Employé', sub: 'Envoie les photos des factures et des tickets, compte la caisse, voit son planning.'),
          ]),
        ]),
      ),
    );
  }
}

/// Affiche le mot de passe provisoire, une seule fois, avec un bouton pour le copier.
Future<void> showTemporaryPassword(BuildContext context, String password) => showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Mot de passe provisoire'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Transmettez-le à la personne. Il ne sera plus affiché : elle le changera dans « Mon compte ».'),
          const SizedBox(height: 16),
          Center(child: SelectableText(password, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700, letterSpacing: 1.5, fontFamily: 'monospace'))),
        ]),
        actions: [
          TextButton.icon(
            icon: const Icon(Icons.copy, size: 18),
            label: const Text('Copier'),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: password));
              showDone(context, 'Mot de passe copié');
            },
          ),
          FilledButton(onPressed: () => Navigator.pop(context), child: const Text('C\'est noté')),
        ],
      ),
    );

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
      final result = await widget.api.post('/api/accounts', {...body, 'email': _email.text.trim()}) as Json;
      if (mounted) Navigator.pop(context, result['temporaryPassword'] as String);
    } else {
      await widget.api.put('/api/accounts/${widget.account!['id']}', {...body, 'active': _active});
      if (mounted) Navigator.pop(context);
    }
  }

  Future<void> _reset() async {
    final result = await widget.api.post('/api/accounts/${widget.account!['id']}/reset-password') as Json;
    if (mounted) Navigator.pop(context, result['temporaryPassword'] as String);
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(_isNew ? 'Nouveau compte' : widget.account!['email'] as String, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            const SizedBox(height: 12),
            if (_isNew) ...[
              TextField(controller: _email, keyboardType: TextInputType.emailAddress, autocorrect: false, decoration: const InputDecoration(labelText: 'Adresse e-mail (sert d\'identifiant)')),
              const SizedBox(height: 12),
            ],
            TextField(controller: _name, textCapitalization: TextCapitalization.words, decoration: const InputDecoration(labelText: 'Nom affiché')),
            const SizedBox(height: 12),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'manager', label: Text('Gérant'), icon: Icon(Icons.manage_accounts_outlined)),
                ButtonSegment(value: 'employee', label: Text('Employé'), icon: Icon(Icons.badge_outlined)),
              ],
              selected: {_role},
              onSelectionChanged: (s) => setState(() => _role = s.first),
            ),
            const SizedBox(height: 6),
            Text(_roleHelp[_role]!, style: const TextStyle(color: AppColors.muted, fontSize: 13)),
            const SizedBox(height: 12),
            DropdownButtonFormField<int?>(
              initialValue: _employee,
              decoration: const InputDecoration(labelText: 'Personne du planning', helperText: 'Elle verra ses services dans l\'application'),
              items: [
                const DropdownMenuItem(value: null, child: Text('Aucune')),
                for (final e in widget.employees) DropdownMenuItem(value: e['id'] as int, child: Text(e['name'] as String)),
              ],
              onChanged: (v) => setState(() => _employee = v),
            ),
            if (!_isNew)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Accès autorisé'),
                subtitle: const Text('Retirez l\'accès quand la personne part : elle est déconnectée, son historique reste.'),
                value: _active,
                onChanged: (v) => setState(() => _active = v),
              ),
            const SizedBox(height: 16),
            ActionButton(label: _isNew ? 'Créer le compte' : 'Enregistrer', onPressed: _save),
            if (!_isNew) ...[
              const SizedBox(height: 10),
              ActionButton(label: 'Nouveau mot de passe provisoire', icon: Icons.key_outlined, secondary: true, onPressed: _reset),
            ],
          ]),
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
      appBar: AppBar(title: const Text('Mon compte')),
      body: ScreenList(children: [
        RowsCard(children: [InfoRow(label: me.email, sub: '${me.roleLabel} · ${me.cafe}')]),
        const SectionTitle('Nom affiché'),
        TextField(controller: _name, textCapitalization: TextCapitalization.words, decoration: const InputDecoration(labelText: 'Prénom')),
        const SizedBox(height: 10),
        ActionButton(label: 'Enregistrer le nom', secondary: true, onPressed: () => _update({'name': _name.text.trim()}, 'Nom enregistré.')),
        if (me.canManage) ...[
          const SectionTitle('Résumé du soir'),
          Card(
            child: SwitchListTile(
              title: const Text('Recevoir le résumé par e-mail'),
              subtitle: Text('Chaque soir à ${me.email} : ventes, écart de caisse, pertes, factures reçues, équipe du lendemain.'),
              value: me.eveningSummary,
              onChanged: (v) async {
                try {
                  await _update({'eveningSummary': v}, v ? 'Résumé du soir activé.' : 'Résumé du soir arrêté.');
                } catch (e) {
                  if (context.mounted) showError(context, e);
                }
              },
            ),
          ),
        ],
        const SectionTitle('Mot de passe'),
        TextField(controller: _current, obscureText: true, decoration: const InputDecoration(labelText: 'Mot de passe actuel (ou provisoire)')),
        const SizedBox(height: 12),
        TextField(controller: _new, obscureText: true, decoration: const InputDecoration(labelText: 'Nouveau mot de passe', helperText: 'Au moins 12 caractères')),
        const SizedBox(height: 12),
        ActionButton(
          label: 'Changer le mot de passe',
          icon: Icons.lock_outline,
          onPressed: () async {
            await _update({'currentPassword': _current.text, 'newPassword': _new.text}, 'Mot de passe changé.');
            _current.clear();
            _new.clear();
          },
        ),
      ]),
    );
  }
}
