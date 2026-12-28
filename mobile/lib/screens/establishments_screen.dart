/// Plusieurs établissements pour un propriétaire : leurs ventes, passer de l'un à l'autre, en ajouter un.
library;

import 'dart:async';

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/band.dart';
import '../ui/pieces.dart';
import '../ui/widgets.dart';
import 'service_kit.dart';
import 'signup_screen.dart';

/// Entre dans l'établissement [id] ; l'accueil s'ouvre avec ses données.
Future<void> enterEstablishment(BuildContext context, int id) => _enter(context, '/api/establishments/$id/enter');

Future<void> _enter(BuildContext context, String path, [Object? body]) async {
  final session = SessionScope.of(context);
  final navigator = Navigator.of(context, rootNavigator: true);
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    await session.enter(path, body);
  } catch (e) {
    if (body != null) rethrow;
    messenger?.showSnackBar(SnackBar(content: Text('$e')));
    return;
  }
  navigator.popUntil((r) => r.isFirst);
}

/// Choix rapide, depuis le nom de l'établissement dans le menu.
Future<void> pickEstablishment(BuildContext context) => openSheet<void>(
  context,
  title: tr('Changer d\'établissement'),
  builder: (sheet) {
    final me = SessionScope.of(sheet).me!;
    return Lines(
      children: [
        for (final e in me.establishments)
          Line(
            lead: Icon(SignupScreen.icons[e['businessType']] ?? Symbols.store_rounded),
            title: e['name'] as String,
            trailing: e['id'] == me.cafeId ? Tag(tr('Ouvert ici')) : null,
            onTap: e['id'] == me.cafeId ? null : () => enterEstablishment(sheet, e['id'] as int),
          ),
      ],
    );
  },
);

class EstablishmentsScreen extends StatefulWidget {
  const EstablishmentsScreen({super.key});

  @override
  State<EstablishmentsScreen> createState() => _EstablishmentsScreenState();
}

class _EstablishmentsScreenState extends State<EstablishmentsScreen> {
  Json? _data;
  Object? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final data = await SessionScope.api(context).get('/api/establishments') as Json;
      if (mounted) setState(() => (_data = data, _error = null));
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _add() => openSheet<void>(context, title: tr('Ajouter un établissement'), builder: (_) => _AddForm((_data!['list'] as List).cast<Json>()));

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final list = (data?['list'] as List? ?? const []).cast<Json>();
    return BandPage(
      title: tr('Mes établissements'),
      sub: tr('Tous vos lieux, avec un seul mot de passe'),
      actions: [if (data != null) BandAction(icon: Symbols.add_business_rounded, label: tr('Ajouter un établissement'), primary: true, onTap: _add)],
      onRefresh: _load,
      maxWidth: 760,
      children: data == null
          ? [if (_error == null) const PageSkeleton() else FailNote(tr('La liste ne se charge pas.'), onRetry: _load)]
          : [
              if (list.length > 1)
                Panel(
                  title: tr('Ventes réunies'),
                  children: [
                    SumList([
                      SumRow(tr('Aujourd\'hui'), dt((data['total'] as Json)['today'] as int)),
                      SumRow(tr('Hier'), dt((data['total'] as Json)['yesterday'] as int)),
                      SumRow(tr('Ce mois-ci'), dt((data['total'] as Json)['month'] as int)),
                    ]),
                  ],
                )
              else
                Note(tr('Vous avez un autre lieu ? Ajoutez-le ici : ses chiffres, son équipe et sa formule restent séparés, et votre mot de passe ne change pas.'), icon: Symbols.store_rounded),
              for (final e in list) _card(e, alone: list.length == 1),
            ],
    );
  }

  Widget _card(Json e, {required bool alone}) => Panel(
    title: e['name'] as String,
    children: [
      Wrap(
        spacing: 8,
        runSpacing: 6,
        children: [
          Tag(trServer(e['businessTypeLabel'] as String)),
          if (e['current'] == true && !alone) Tag(tr('Ouvert ici'), mood: Mood.ok),
          if (e['readOnly'] == true) Tag(tr('Abonnement terminé'), mood: Mood.bad) else if (e['trial'] == true && e['planEndsOn'] != null) Tag(tr('Essai gratuit jusqu\'au {0}', [date(e['planEndsOn'] as String)]), mood: Mood.warn),
        ],
      ),
      SumList([
        SumRow(tr('Aujourd\'hui'), dt(e['today'] as int)),
        SumRow(tr('Hier'), dt(e['yesterday'] as int)),
        SumRow(tr('Ce mois-ci'), dt(e['month'] as int)),
      ]),
      if (e['current'] != true)
        ActionButton(label: tr('Ouvrir cet établissement'), onPressed: () => enterEstablishment(context, e['id'] as int)),
    ],
  );
}

/// Nom, activité, et le point de départ : les articles d'un établissement de la même activité, ou une liste d'exemple.
class _AddForm extends StatefulWidget {
  const _AddForm(this.mine);

  final List<Json> mine;

  @override
  State<_AddForm> createState() => _AddFormState();
}

class _AddFormState extends State<_AddForm> {
  final _name = TextEditingController();
  late String _type = (widget.mine.where((e) => e['current'] == true).firstOrNull ?? widget.mine.first)['businessType'] as String;
  late int? _model = _models.firstOrNull?['id'] as int?;
  late final Future<List<Json>> _types = SessionScope.api(context).get('/api/business-types').then((v) => (v as List).cast<Json>());
  bool _busy = false;
  Object? _failed;

  /// L'établissement ouvert d'abord
  List<Json> get _models => [for (final current in [true, false]) ...widget.mine.where((e) => e['businessType'] == _type && (e['current'] == true) == current)];

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => (_busy = true, _failed = null));
    try {
      await _enter(context, '/api/establishments', {'name': _name.text.trim(), 'businessType': _type, 'copyFrom': ?_model});
    } catch (e) {
      if (mounted) setState(() => (_busy = false, _failed = e));
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<Json>>(
    future: _types,
    builder: (context, s) {
      if (s.data == null) return s.hasError ? Note('${s.error}', mood: Mood.bad) : const PageSkeleton();
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Field(label: tr('Nom de l\'établissement'), controller: _name, onChanged: (_) => setState(() {})),
          const SizedBox(height: 14),
          PickField<String>(
            label: tr('Activité'),
            options: [for (final t in s.data!) (t['value'] as String, trServer(t['label'] as String))],
            value: _type,
            onPick: (t) => setState(() {
              _type = t ?? _type;
              _model = _models.firstOrNull?['id'] as int?;
            }),
          ),
          if (_models.isNotEmpty) ...[
            const SizedBox(height: 14),
            PickField<int>(
              label: tr('Articles de départ'),
              options: [for (final e in _models) (e['id'] as int, tr('Reprendre ceux de {0}', [e['name']])), (0, tr('Une liste d\'exemple'))],
              value: _model ?? 0,
              onPick: (id) => setState(() => _model = id == 0 ? null : id),
            ),
            if (_model != null) ...[const SizedBox(height: 8), Text(tr('Articles, prix, recettes et produits sont copiés. Le stock commence à zéro. Ensuite, chaque lieu change de son côté.'), style: Txt.muted)],
          ],
          const SizedBox(height: 14),
          Note(tr('Cet établissement a sa propre formule, avec 30 jours d\'essai gratuit.')),
          if (_failed != null) Padding(padding: const EdgeInsets.only(top: 14), child: Note('$_failed', mood: Mood.bad)),
          const SizedBox(height: 14),
          FilledButton(onPressed: _name.text.trim().isNotEmpty && !_busy ? _save : null, child: Text(_busy ? tr('Un instant…') : tr('Ajouter et ouvrir'))),
        ],
      );
    },
  );
}
