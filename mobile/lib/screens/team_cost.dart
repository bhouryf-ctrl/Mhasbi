import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../ui/widgets.dart';

/// Coût de l'équipe de la semaine comparé aux ventes (réelles ou prévues), et heures à revoir.
/// Le gérant ne voit pas le coût : il en déduirait les salaires.
class TeamCostCard extends StatelessWidget {
  const TeamCostCard({super.key, required this.data, this.onTeam});

  final Json data;

  /// Ouvre l'équipe pour saisir les salaires manquants
  final VoidCallback? onTeam;

  /// Rien à dire : pas de service, ou ni ventes ni heures à revoir.
  static bool useful(Json d) {
    final t = d['totals'] as Json;
    return (t['minutes'] as int) > 0 && (t['sales'] != null || (d['slots'] as List).isNotEmpty);
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final totals = data['totals'] as Json;
    final days = (data['days'] as List).cast<Json>();
    final slots = (data['slots'] as List).cast<Json>();
    final missing = (data['missingSalaries'] as List).cast<String>();
    final rate = totals['percent'] as num?;
    final high = data['highPercent'] as num;
    final sales = totals['sales'] as int?;
    final perHour = totals['salesPerHour'] as int?;
    final prime = totals['primeCostPercent'] as num?;
    final allPast = days.every((d) => d['actual'] == true);
    final tooHigh = rate != null && rate > high;

    final headline = rate != null
        ? (allPast ? tr('Cette semaine, l\'équipe a coûté {0} des ventes', [percent(rate)]) : tr('Cette semaine, l\'équipe coûte {0} des ventes prévues', [percent(rate)]))
        : perHour != null
        ? tr('{0} de ventes par heure travaillée', [dt(perHour)])
        : tr('Heures à revoir cette semaine');

    return Padding(
      padding: const EdgeInsets.only(top: Space.s),
      child: Surface(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: Space.s,
              runSpacing: Space.xxs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(headline, style: TypeScale.h3),
                if (rate != null) StatusPill(tooHigh ? tr('Élevé') : tr('Correct'), tone: tooHigh ? PillTone.warning : PillTone.success, dense: true),
              ],
            ),
            if (rate != null) Text(tr('Repère courant : 25 à 35 % des ventes hors taxe. Salaires et cotisations comptés à l\'heure.'), style: TypeScale.small),
            const SizedBox(height: Space.s),
            Wrap(
              spacing: Space.l,
              runSpacing: Space.s,
              children: [
                if (totals['cost'] != null && (totals['cost'] as int) > 0) _figure(tr('Coût de l\'équipe'), dt(totals['cost'] as int)),
                if (sales != null) _figure(allPast ? tr('Ventes') : tr('Ventes prévues'), dt(sales)),
                if (perHour != null) _figure(tr('Ventes par heure travaillée'), dt(perHour)),
                if (prime != null) _figure(tr('Équipe et produits'), tr('{0} des ventes', [percent(prime)])),
              ],
            ),
            if (sales != null) ...[const SizedBox(height: Space.m), _days(days, high, p, narrow: MediaQuery.sizeOf(context).width < 520)],
            if (slots.isNotEmpty) ...[
              const SizedBox(height: Space.m),
              Text(tr('Heures à revoir'), style: TypeScale.plex(14, weight: FontWeight.w600)),
              const SizedBox(height: Space.xxs),
              for (final s in slots) _slot(s, p),
            ],
            if (missing.isNotEmpty) ...[
              const SizedBox(height: Space.s),
              Notice(tr('Salaire à saisir pour un coût juste : {0}', [missing.join(', ')]), tone: Tone.info, icon: Symbols.payments_rounded, onTap: onTeam),
            ],
          ],
        ),
      ),
    );
  }

  Widget _figure(String label, String value) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(label, style: TypeScale.small),
      Text(value, style: TypeScale.plex(17, weight: FontWeight.w600)),
    ],
  );

  /// « lun 21 » : la place manque sur un téléphone.
  static String _short(String iso) {
    final d = DateTime.parse(iso);
    return '${shortDay(d.weekday)} ${d.day}';
  }

  /// Une ligne par jour : ventes, heures, part du coût.
  Widget _days(List<Json> days, num high, Palette p, {required bool narrow}) => Column(
    children: [
      for (final d in days)
        if ((d['minutes'] as int) > 0 || (d['sales'] as int? ?? 0) > 0)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(
              children: [
                Expanded(
                  flex: 5,
                  child: Text(
                    narrow ? _short(d['date'] as String) : date(d['date'] as String, weekday: true),
                    style: TypeScale.plex(14, weight: FontWeight.w500),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Expanded(
                  flex: 5,
                  child: Text(
                    d['sales'] == null ? '–' : (d['actual'] == true ? dt(d['sales'] as int) : tr('≈ {0}', [dt(d['sales'] as int)])),
                    textAlign: TextAlign.right,
                    maxLines: 1,
                    softWrap: false,
                    style: TypeScale.plex(14, weight: FontWeight.w500),
                  ),
                ),
                Expanded(
                  flex: 3,
                  child: Text(_hours(d['minutes'] as int), textAlign: TextAlign.right, style: TypeScale.small),
                ),
                if (days.any((d) => d['percent'] != null))
                  Expanded(
                    flex: 3,
                    child: Text(
                      d['percent'] == null ? '–' : percent(d['percent'] as num),
                      textAlign: TextAlign.right,
                      style: TypeScale.plex(14, weight: FontWeight.w600).copyWith(color: d['percent'] != null && (d['percent'] as num) > high ? p.warningInk : null),
                    ),
                  ),
              ],
            ),
          ),
    ],
  );

  Widget _slot(Json s, Palette p) {
    final under = s['kind'] == 'under';
    final staff = (s['staff'] as num).toDouble();
    final people = staff == staff.roundToDouble() ? '${staff.round()}' : staff.toStringAsFixed(1).replaceAll('.', ',');
    final when = tr('{0}, {1} – {2}', [date(s['date'] as String, weekday: true), s['from'], s['to']]);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(under ? Symbols.group_add_rounded : Symbols.group_remove_rounded, size: 20, color: under ? p.dangerInk : p.warningInk),
          const SizedBox(width: Space.xs),
          Expanded(
            child: Text(
              under
                  ? tr('{0} : beaucoup de ventes pour {1} personne(s). Prévoyez du renfort.', [when, people])
                  : tr('{0} : peu de ventes pour {1} personnes. Une de moins peut suffire.', [when, people]),
              style: TypeScale.plex(14),
            ),
          ),
        ],
      ),
    );
  }

  static String _hours(int minutes) {
    final h = minutes ~/ 60, m = minutes % 60;
    return m == 0 ? '$h ${tr('h')}' : '$h ${tr('h')} ${m.toString().padLeft(2, '0')}';
  }
}
