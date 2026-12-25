import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';

/// Départ d'un salarié, même en cours de mois : dernier jour travaillé, motif, puis le solde de tout compte
/// (jours travaillés du mois, congés non pris, préavis, indemnité de licenciement, avances déjà versées).
class DepartureScreen extends StatefulWidget {
  const DepartureScreen({super.key, required this.employeeId, required this.name});

  final int employeeId;
  final String name;

  @override
  State<DepartureScreen> createState() => _DepartureScreenState();
}

class _DepartureScreenState extends State<DepartureScreen> {
  String _leftOn = isoDate(DateTime.now());
  String _reason = 'resignation';
  final _notice = TextEditingController();
  final _severance = TextEditingController();
  Json? _data;
  Object? _error;
  var _loading = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load(suggest: true));
  }

  @override
  void dispose() {
    _notice.dispose();
    _severance.dispose();
    super.dispose();
  }

  double _amount(TextEditingController c) => double.tryParse(c.text.replaceAll(',', '.').replaceAll(' ', '')) ?? 0;

  /// [suggest] : nouvelle date ou nouveau motif, le préavis et l'indemnité proposés remplacent ceux saisis.
  Future<void> _load({bool suggest = false}) async {
    setState(() => _loading = true);
    try {
      final data = await SessionScope.api(context).get('/api/payroll/${widget.employeeId}/departure', {
        'leftOn': _leftOn,
        'reason': _reason,
        if (!suggest) 'noticePay': '${_amount(_notice)}',
        if (!suggest) 'severancePay': '${_amount(_severance)}',
      }) as Json;
      if (!mounted) return;
      setState(() {
        _data = data;
        _error = null;
        if (suggest) {
          _notice.text = dtInput(data['noticePay'] as int);
          _severance.text = dtInput(data['severance'] as int);
        }
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _save() async {
    final d = _data;
    if (d == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Enregistrer le départ de {0} ?', [widget.name])),
        content: Text(tr('Dernier jour travaillé : {0}. {1} quitte l\'équipe et le planning. Net du solde de tout compte : {2}.', [date(_leftOn), widget.name, dt((d['slip'] as Json)['net'] as int)])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Annuler'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Enregistrer le départ'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await SessionScope.api(context).post('/api/payroll/${widget.employeeId}/departure', {'leftOn': _leftOn, 'reason': _reason, 'noticePay': _amount(_notice), 'severancePay': _amount(_severance)});
    if (!mounted) return;
    showDone(context, tr('Départ enregistré. Imprimez le reçu pour solde de tout compte et le certificat de travail depuis la fiche.'));
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    final reasons = ((d?['reasons'] as List?) ?? const []).cast<Json>();
    return Scaffold(
      appBar: backBar(context),
      body: PageBody(
        children: [
          PageHeader(title: tr('Départ de {0}', [widget.name]), subtitle: tr('Solde de tout compte, même en cours de mois')),
          const SizedBox(height: Space.m),
          DateField(
            label: tr('Dernier jour travaillé'),
            value: _leftOn,
            onChanged: (v) {
              if (v == null) return;
              setState(() => _leftOn = v);
              _load(suggest: true);
            },
          ),
          const SizedBox(height: Space.m),
          Text(tr('Motif du départ'), style: TypeScale.small),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final r in reasons)
                ChoiceChip(
                  label: Text(trServer(r['label'] as String?)),
                  selected: _reason == r['value'],
                  onSelected: (_) {
                    setState(() => _reason = r['value'] as String);
                    _load(suggest: true);
                  },
                ),
            ],
          ),
          const SizedBox(height: Space.m),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _notice,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(labelText: tr('Préavis payé (DT)'), helperText: tr('Préavis non effectué')),
                  onSubmitted: (_) => _load(),
                ),
              ),
              const SizedBox(width: Space.s),
              Expanded(
                child: TextField(
                  controller: _severance,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(labelText: tr('Indemnité de licenciement (DT)'), helperText: tr('Hors CNSS et IRPP')),
                  onSubmitted: (_) => _load(),
                ),
              ),
            ],
          ),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton.icon(onPressed: _loading ? null : _load, icon: const Icon(Symbols.calculate_rounded, size: 18), label: Text(tr('Recalculer'))),
          ),
          if (_error != null) Notice(_error is ApiException ? _error.toString() : tr('Une erreur est survenue. Réessayez.'), tone: Tone.danger, icon: Symbols.error_rounded),
          if (_loading && d == null)
            const Padding(
              padding: EdgeInsets.all(Space.l),
              child: Center(child: CircularProgressIndicator()),
            ),
          if (d != null && _error == null) ..._summary(d),
        ],
      ),
    );
  }

  List<Widget> _summary(Json d) {
    final slip = d['slip'] as Json;
    final laterAdvances = (d['laterAdvances'] as int?) ?? 0;
    final remaining = d['remaining'] as int;
    final withheld = (slip['cnss'] as int) + (slip['irpp'] as int) + (slip['css'] as int);
    return [
      SectionTitle(tr('Solde de tout compte')),
      RowsCard(
        children: [
          InfoRow(
            label: tr('Salaire de {0}', [monthLabel(d['month'] as String)]),
            sub: tr('{0} jour(s) travaillé(s) · {1} jour(s) après le départ non payés', [d['workedDays'], d['outsideDays']]),
            value: dt(d['workedPay'] as int),
          ),
          InfoRow(label: tr('Congés non pris'), sub: tr('{0} jour(s) au salaire journalier', [d['leaveDays']]), value: dt(d['leavePay'] as int)),
          if ((d['noticePay'] as int) > 0) InfoRow(label: tr('Préavis payé'), value: dt(d['noticePay'] as int)),
          InfoRow(label: tr('Salaire brut du mois'), value: dt(slip['gross'] as int), bold: true),
          InfoRow(label: tr('Retenues CNSS, IRPP et CSS'), value: dt(-withheld)),
          if ((d['severance'] as int) > 0) InfoRow(label: tr('Indemnité de licenciement'), value: dt(d['severance'] as int)),
          InfoRow(label: tr('Net à payer'), value: dt(slip['net'] as int), bold: true, valueColor: AppColors.ok),
          if ((d['paid'] as int) > 0) InfoRow(label: tr('Déjà versé ce mois-ci (avances)'), value: dt(-(d['paid'] as int))),
          if (laterAdvances > 0) InfoRow(label: tr('Avance étalée, parts des mois suivants'), sub: tr('Déjà reçues, retirées du solde'), value: dt(-laterAdvances)),
          if ((d['paid'] as int) > 0 || laterAdvances > 0)
            remaining < 0
                ? InfoRow(label: tr('Reste dû par le salarié'), value: dt(-remaining), bold: true, valueColor: AppColors.danger)
                : InfoRow(label: tr('Reste à verser au départ'), value: dt(remaining), bold: true),
        ],
      ),
      const SizedBox(height: Space.s),
      for (final n in ((d['notes'] as List?) ?? const []).cast<String>()) ...[Notice(trServer(n), tone: Tone.info, icon: Symbols.info_rounded), const SizedBox(height: Space.xs)],
      const SizedBox(height: Space.m),
      ActionButton(label: tr('Enregistrer le départ'), icon: Symbols.logout_rounded, onPressed: _loading ? null : _save),
    ];
  }
}
