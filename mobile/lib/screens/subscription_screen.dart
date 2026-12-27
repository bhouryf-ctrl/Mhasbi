import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import '../ui/widgets.dart';

/// Ouvre un écran de fonctionnalité, ou les formules quand elle n'est pas comprise dans l'abonnement.
Future<T?> openFeature<T>(BuildContext context, String feature, Widget screen) {
  final me = SessionScope.of(context).me;
  final target = (me?.has(feature) ?? true) ? screen : SubscriptionScreen(feature: feature);
  return Navigator.push<T>(context, MaterialPageRoute(builder: (_) => target));
}

/// L'écran demandé, ou les formules si la fonctionnalité n'est pas ouverte.
Widget gatedScreen(BuildContext context, String feature, Widget screen) => (SessionScope.of(context).me?.has(feature) ?? true) ? screen : SubscriptionScreen(feature: feature);

/// Petit cadenas à côté d'une fonction hors formule.
class LockMark extends StatelessWidget {
  const LockMark({super.key, this.color});

  final Color? color;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tr('Dans une autre formule'),
    child: Icon(Symbols.lock_rounded, size: 16, color: color ?? AppColors.goldDark),
  );
}

/// Bandeau du tableau de bord : essai ou abonnement qui se termine, demande en attente.
class SubscriptionBanner extends StatelessWidget {
  const SubscriptionBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final me = SessionScope.of(context).me;
    final s = me?.subscription;
    if (me == null || s == null || !s.needsAttention) return const SizedBox.shrink();
    if (!me.isOwner) {
      // L'équipe doit savoir pourquoi ses saisies sont refusées
      return s.readOnly ? Notice(tr('Abonnement terminé : consultation seule. Le propriétaire doit choisir une formule pour saisir à nouveau.'), tone: Tone.danger, icon: Symbols.lock_rounded) : const SizedBox.shrink();
    }
    final String text;
    final Tone tone;
    if (s.pendingRequest) {
      text = tr('Demande d\'abonnement envoyée : elle sera activée dès réception du paiement.');
      tone = Tone.info;
    } else if (s.readOnly) {
      text = tr('Consultation seule : vos données sont gardées, mais on ne peut plus rien saisir. Choisissez une formule pour reprendre.');
      tone = Tone.danger;
    } else if (!s.active && s.readOnlyFrom != null) {
      text = s.trial
          ? tr('Votre essai gratuit est terminé. À partir du {0}, vous pourrez seulement consulter vos données : choisissez une formule.', [date(s.readOnlyFrom, long: true)])
          : tr('Votre abonnement est terminé. À partir du {0}, vous pourrez seulement consulter vos données : renouvelez-le.', [date(s.readOnlyFrom, long: true)]);
      tone = Tone.danger;
    } else if (!s.active) {
      text = s.trial
          ? tr('Votre essai gratuit est terminé. Choisissez une formule pour retrouver toutes les fonctionnalités.')
          : tr('Votre abonnement est terminé. Renouvelez-le pour retrouver toutes les fonctionnalités.');
      tone = Tone.danger;
    } else {
      text = s.trial
          ? tr('Essai gratuit : encore {0} jour(s). Choisissez votre formule.', [s.daysLeft])
          : tr('Votre formule {0} se termine dans {1} jour(s). Pensez à la renouveler.', [trServer(s.planName), s.daysLeft]);
      tone = Tone.warn;
    }
    return Notice(
      text,
      tone: tone,
      icon: Symbols.workspace_premium_rounded,
      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SubscriptionScreen())),
    );
  }
}

/// Abonnement (propriétaire) : essai ou formule en cours, les formules de son activité, comparatif complet,
/// demande avec le moyen de paiement.
///
/// Les formules (noms, phrases, prix, fonctions) viennent toutes de GET /api/subscription, c'est-à-dire
/// du tableau des formules du serveur, celui qui décide aussi de ce qui est ouvert (contrôle d'accès).
/// Rien n'est recopié ici : la page ne fait que l'afficher.
class SubscriptionScreen extends StatefulWidget {
  const SubscriptionScreen({super.key, this.feature});

  /// Fonctionnalité qui a amené ici (cadenas) : on dit quelle formule l'ouvre.
  final String? feature;

  @override
  State<SubscriptionScreen> createState() => _SubscriptionScreenState();
}

/// Mise en page selon la largeur de l'écran.
enum _Layout { phone, tablet, desktop }

_Layout _layoutOf(BuildContext context) {
  final w = MediaQuery.sizeOf(context).width;
  return w >= 1024 ? _Layout.desktop : (w >= 600 ? _Layout.tablet : _Layout.phone);
}

/// Grille de 8 px, tailles de texte de la page.
abstract final class _S {
  static const unit = 8.0;
  static const text = 15.0;
  static const small = 13.0;
  static const price = 36.0;
  static const radius = 12.0;
  static const button = 8.0;

  /// Teinte de la colonne recommandée dans le comparatif.
  static Color get tint => Palette.current.primarySoft;

  /// Tiret « non compris » : gris moyen, distinct du texte.
  static Color get dash => Palette.current.inkSecondary;
}

/// « Lecture automatique des photos (100 par mois) »
String _photoText(String label, Json plan) => tr('{0} ({1} photos par mois)', [label, plan['photosPerMonth']]);

/// « Lecture du ticket de caisse (35 tickets par mois) » : seulement si la formule ne lit pas aussi les factures.
String _ticketText(String label, Json plan) => tr('{0} ({1} tickets par mois)', [label, plan['ticketsPerMonth']]);

/// « 59 DT » : sans « ,000 » quand le montant tombe juste.
String _price(int millimes) => millimes % 1000 == 0 ? '${ltr('${millimes ~/ 1000}')} $currency' : dt(millimes);

class _SubscriptionScreenState extends State<SubscriptionScreen> {
  final _loader = GlobalKey<LoaderState<Json>>();
  bool _yearly = false;

  /// Formule affichée dans le comparatif sur téléphone (indice), la recommandée au départ.
  int? _compared;

  Future<void> _reload() async {
    await _loader.currentState?.reload();
    if (mounted) await SessionScope.of(context).refreshMe();
  }

  Future<void> _choose(Json data, Json plan) async {
    final sent = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _RequestSheet(plan: plan, yearly: _yearly, methods: (data['methods'] as List).cast<Json>(), instructions: data['paymentInstructions'] as String? ?? ''),
    );
    if (sent == true) {
      await _reload();
      if (mounted) showDone(context, tr('Demande envoyée. Votre formule sera activée dès réception du paiement.'));
    }
  }

  Future<void> _cancel(Json request) async {
    try {
      await SessionScope.api(context).delete('/api/subscription/requests/${request['id']}');
      await _reload();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final api = SessionScope.api(context);
    final owner = SessionScope.of(context).me?.isOwner ?? false;
    return Scaffold(
      appBar: PageBar(title: Text(tr('Abonnement'))),
      body: !owner
          ? ScreenList(
              children: [
                Notice(tr('Cette fonctionnalité n\'est pas comprise dans la formule de l\'établissement. Le propriétaire peut changer de formule.'), tone: Tone.info, icon: Symbols.lock_rounded),
              ],
            )
          : Loader<Json>(key: _loader, load: () async => await api.get('/api/subscription') as Json, builder: (context, data, reload) => _page(context, data)),
    );
  }

  Widget _page(BuildContext context, Json data) {
    final current = Subscription.fromJson(data['current'] as Json);
    final plans = (data['plans'] as List).cast<Json>();
    final features = (data['features'] as List).cast<Json>();
    final labels = {for (final f in features) f['key'] as String: trServer(f['label'] as String)};
    final requests = (data['requests'] as List).cast<Json>();
    final pending = requests.where((r) => r['status'] == 'pending').firstOrNull;
    final photos = data['photos'] as Json? ?? const {};
    final tickets = data['tickets'] as Json? ?? const {};
    final recommended = plans.length ~/ 2;
    final layout = _layoutOf(context);

    // Fonctions ajoutées par chaque formule par rapport à la précédente, dans l'ordre du comparatif
    List<String> added(int i) {
      final mine = (plans[i]['features'] as List).cast<String>().toSet();
      final before = i == 0 ? <String>{} : (plans[i - 1]['features'] as List).cast<String>().toSet();
      return [
        for (final f in features)
          if (mine.contains(f['key']) && !before.contains(f['key']))
            switch (f['key']) {
              'photo_reading' when plans[i]['photosPerMonth'] != null => _photoText(labels[f['key']]!, plans[i]),
              'ticket_reading' when plans[i]['ticketsPerMonth'] != null && !mine.contains('photo_reading') => _ticketText(labels[f['key']]!, plans[i]),
              _ => labels[f['key']]!,
            },
        // Même fonction que la formule précédente, avec plus de photos
        if (mine.contains('photo_reading') && before.contains('photo_reading') && plans[i]['photosPerMonth'] != null && plans[i]['photosPerMonth'] != plans[i - 1]['photosPerMonth'])
          _photoText(labels['photo_reading']!, plans[i]),
      ];
    }

    Widget card(int i, {bool align = false}) => _PlanCard(
      plan: plans[i],
      previousName: i == 0 ? null : trServer(plans[i - 1]['name'] as String),
      items: [if (i == 0) tr('Stock, factures, clôtures, tableau de bord'), ...added(i)],
      yearly: _yearly,
      recommended: i == recommended,
      current: current.active && !current.trial && current.plan == plans[i]['code'],
      align: align,
      onChoose: pending == null ? () => _choose(data, plans[i]) : null,
    );

    final String? lockedIn = widget.feature == null ? null : plans.where((p) => (p['features'] as List).contains(widget.feature)).map((p) => trServer(p['name'] as String)).firstOrNull;

    final top = <Widget>[
      if (lockedIn != null && labels[widget.feature] != null)
        Notice(tr('« {0} » est comprise dans la formule {1}.', [labels[widget.feature]!, lockedIn]), tone: Tone.info, icon: Symbols.lock_open_rounded),
      _CurrentBanner(current: current, phone: layout == _Layout.phone),
      if (tickets['ownCount'] == true && tickets['limit'] != null)
        _PhotosUsed(used: tickets['used'] as int, limit: tickets['limit'] as int, tickets: true)
      else if (photos['limit'] != null)
        _PhotosUsed(used: photos['used'] as int, limit: photos['limit'] as int),
      if (pending != null) _PendingCard(request: pending, instructions: data['paymentInstructions'] as String? ?? '', onCancel: () => _cancel(pending)),
      const SizedBox(height: _S.unit * 4),
      _Header(yearly: _yearly, phone: layout == _Layout.phone, onChanged: (v) => setState(() => _yearly = v)),
      const SizedBox(height: _S.unit * 3),
      _cards(layout, plans.length, recommended, card),
      const SizedBox(height: _S.unit * 6),
      Text(tr('Comparer toutes les fonctions'), style: AppText.h2, textAlign: TextAlign.center),
      const SizedBox(height: _S.unit),
      Text(
        tr('Stock, factures, clôtures et tableau de bord sont compris dans toutes les formules.'),
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: _S.small, color: AppColors.muted),
      ),
      const SizedBox(height: _S.unit * 2),
    ];

    final bottom = <Widget>[
      const SizedBox(height: _S.unit * 4),
      const _PaymentNote(),
      if (requests.any((r) => r['status'] != 'pending')) ...[SectionTitle(tr('Historique')), for (final r in requests.where((r) => r['status'] != 'pending')) _HistoryRow(request: r)],
      const SizedBox(height: _S.unit * 3),
    ];

    final names = [for (final p in plans) trServer(p['name'] as String)];
    final included = [for (final p in plans) (p['features'] as List).cast<String>().toSet()];
    final rows = [for (final f in features) (label: labels[f['key']]!, key: f['key'] as String)];

    return LayoutBuilder(
      builder: (context, box) {
        final side = sideMargin(box.maxWidth, max: 1100);
        final Widget compare;
        if (layout == _Layout.phone) {
          final shown = _compared ?? recommended;
          compare = SliverList.list(
            children: [
              _PlanTabs(names: names, selected: shown, recommended: recommended, onChanged: (i) => setState(() => _compared = i)),
              const SizedBox(height: _S.unit * 2),
              _FeatureList(rows: rows, included: included[shown]),
            ],
          );
        } else {
          final width = box.maxWidth - 2 * side;
          final column = ((width - 220) / plans.length).clamp(88.0, 160.0);
          compare = SliverMainAxisGroup(
            slivers: [
              SliverPersistentHeader(
                pinned: true,
                delegate: _TableHead(names: names, recommended: recommended, column: column),
              ),
              SliverList.builder(
                itemCount: rows.length,
                itemBuilder: (context, i) =>
                    _TableRow(label: rows[i].label, marks: [for (final set in included) set.contains(rows[i].key)], recommended: recommended, column: column, last: i == rows.length - 1),
              ),
            ],
          );
        }
        return CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(side, _S.unit * 2, side, 0),
              sliver: SliverList.list(children: top),
            ),
            SliverPadding(
              padding: EdgeInsets.symmetric(horizontal: side),
              sliver: compare,
            ),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(side, 0, side, _S.unit * 2),
              sliver: SliverList.list(children: bottom),
            ),
          ],
        );
      },
    );
  }

  /// Ordinateur : cartes côte à côte. Tablette : la recommandée sur toute la largeur, puis les
  /// autres côte à côte. Téléphone : la recommandée d'abord, puis les autres dans l'ordre.
  Widget _cards(_Layout layout, int count, int recommended, Widget Function(int, {bool align}) card) {
    const gap = _S.unit * 2;
    final others = [
      for (var i = 0; i < count; i++)
        if (i != recommended) i,
    ];
    Widget row(List<int> indexes) => IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (n, i) in indexes.indexed) ...[if (n > 0) const SizedBox(width: gap), Expanded(child: card(i, align: true))],
        ],
      ),
    );
    return switch (layout) {
      _Layout.desktop => row([for (var i = 0; i < count; i++) i]),
      _Layout.tablet => Column(
        children: [
          card(recommended),
          const SizedBox(height: gap),
          row(others),
        ],
      ),
      _Layout.phone => Column(
        children: [
          for (final (n, i) in [recommended, ...others].indexed) ...[if (n > 0) const SizedBox(height: gap), card(i)],
        ],
      ),
    };
  }
}

/// Bandeau compact : essai gratuit (avec les jours restants en barre) ou formule en cours.
class _CurrentBanner extends StatelessWidget {
  const _CurrentBanner({required this.current, required this.phone});

  final Subscription current;
  final bool phone;

  /// Durée de l'essai gratuit (Subscriptions::TRIAL_DAYS côté serveur).
  static const trialDays = 30;

  /// « 19 janvier » (sans l'année).
  static String _dayMonth(String? iso) => date(iso, long: true).replaceFirst(RegExp(r' \d{4}$'), '');

  @override
  Widget build(BuildContext context) {
    final String title;
    final String sub;
    if (!current.active) {
      title = current.trial ? tr('Essai gratuit terminé') : tr('Aucune formule en cours');
      sub = current.readOnly
          ? tr('Consultation seule : vos données sont gardées, plus rien ne se saisit.')
          : current.readOnlyFrom == null
          ? tr('Seuls le stock, les factures, les clôtures et le tableau de bord restent ouverts.')
          : tr('Les écrans de base restent ouverts. Consultation seule à partir du {0}.', [_dayMonth(current.readOnlyFrom)]);
    } else {
      title = current.trial ? tr('Essai gratuit · toutes les fonctionnalités') : tr('Formule {0}', [trServer(current.planName)]);
      sub = current.daysLeft == 1 ? tr('encore 1 jour, jusqu\'au {0}', [_dayMonth(current.endsOn)]) : tr('encore {0} jours, jusqu\'au {1}', [current.daysLeft, _dayMonth(current.endsOn)]);
    }
    final progress = current.active && current.trial ? (current.daysLeft / trialDays).clamp(0.0, 1.0) : null;
    final titleStyle = TypeScale.h3;
    final subStyle = TypeScale.body.copyWith(color: AppColors.muted);
    final icon = Icon(Symbols.workspace_premium_rounded, color: Palette.current.primary, size: 24);
    final texts = phone
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: titleStyle),
              const SizedBox(height: 2),
              Text(sub, style: subStyle),
            ],
          )
        : Row(
            children: [
              Flexible(
                child: Text(title, style: titleStyle, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
              const SizedBox(width: _S.unit * 2),
              Text(sub, style: subStyle, maxLines: 1),
            ],
          );
    return Container(
      padding: const EdgeInsets.symmetric(vertical: Space.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              icon,
              const SizedBox(width: _S.unit * 1.5),
              Expanded(child: texts),
            ],
          ),
          if (current.nextText != null)
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 48, top: _S.unit / 2),
              child: Text(
                current.nextText!,
                style: TypeScale.small.copyWith(color: AppColors.text, fontWeight: FontWeight.w600),
              ),
            ),
          if (progress != null) ...[
            const SizedBox(height: _S.unit * 1.5),
            Semantics(
              label: tr('Jours d\'essai restants'),
              value: '${current.daysLeft} / $trialDays',
              child: ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: LinearProgressIndicator(value: progress, minHeight: 4, color: Palette.current.primary, backgroundColor: Palette.current.border),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Photos (ou tickets) lues ce mois-ci, sur celles que comprend la formule en cours.
class _PhotosUsed extends StatelessWidget {
  const _PhotosUsed({required this.used, required this.limit, this.tickets = false});

  final int used;
  final int limit;

  /// Tickets de caisse comptés à part, au lieu des photos
  final bool tickets;

  @override
  Widget build(BuildContext context) {
    final full = used >= limit;
    return Padding(
      padding: const EdgeInsets.only(top: _S.unit * 1.5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            tr(tickets ? 'Tickets lus ce mois-ci : {0} sur {1}' : 'Photos lues ce mois-ci : {0} sur {1}', [used, limit]),
            style: TextStyle(fontSize: _S.small, fontWeight: FontWeight.w600, color: full ? AppColors.danger : AppColors.text),
          ),
          const SizedBox(height: _S.unit * 0.75),
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(value: limit == 0 ? 1 : (used / limit).clamp(0.0, 1.0), minHeight: 4, color: full ? AppColors.danger : AppColors.gold, backgroundColor: AppColors.line),
          ),
        ],
      ),
    );
  }
}

/// Titre, sous-titre et choix « Au mois / À l'année ».
class _Header extends StatelessWidget {
  const _Header({required this.yearly, required this.phone, required this.onChanged});

  final bool yearly;
  final bool phone;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Semantics(
        header: true,
        child: Text(tr('Choisissez votre formule'), style: AppText.h1.copyWith(fontSize: 28), textAlign: TextAlign.center),
      ),
      const SizedBox(height: _S.unit),
      Text(
        tr('Prix TTC, pour un établissement. Changez ou annulez à tout moment.'),
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: _S.text, color: AppColors.muted),
      ),
      const SizedBox(height: _S.unit * 3),
      _PeriodSwitch(yearly: yearly, expand: phone, onChanged: onChanged),
    ],
  );
}

/// Bouton à deux positions (segmented control), avec « 2 mois offerts » sur l'année.
class _PeriodSwitch extends StatelessWidget {
  const _PeriodSwitch({required this.yearly, required this.expand, required this.onChanged});

  final bool yearly;
  final bool expand;
  final ValueChanged<bool> onChanged;

  Widget _segment(BuildContext context, bool value, String label, {Widget? extra, int flex = 1}) {
    final selected = yearly == value;
    final child = Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? AppColors.navy : Colors.transparent,
        borderRadius: BorderRadius.circular(Radii.tag),
        child: InkWell(
          borderRadius: BorderRadius.circular(Radii.tag),
          onTap: () => onChanged(value),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: expand ? _S.unit : _S.unit * 2),
              child: Center(
                widthFactor: 1,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        label,
                        style: TextStyle(fontSize: _S.text, fontWeight: FontWeight.w600, color: selected ? Colors.white : AppColors.navy),
                      ),
                      if (extra != null) ...[const SizedBox(width: _S.unit), extra],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return expand ? Expanded(flex: flex, child: child) : child;
  }

  @override
  Widget build(BuildContext context) {
    final offer = Container(
      padding: EdgeInsets.symmetric(horizontal: expand ? 6 : _S.unit, vertical: 2),
      decoration: BoxDecoration(color: yearly ? AppColors.gold : AppColors.okSoft, borderRadius: BorderRadius.circular(Radii.pill)),
      child: Text(
        tr('2 mois offerts'),
        style: TextStyle(fontSize: expand ? 11.5 : 12, fontWeight: FontWeight.w600, color: yearly ? AppColors.navy : AppColors.ok),
      ),
    );
    final box = Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(_S.button + 2),
        border: Border.all(color: AppColors.line),
      ),
      child: Row(
        mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
        children: [
          _segment(context, false, tr('Au mois'), flex: 2),
          const SizedBox(width: 4),
          _segment(context, true, tr('À l\'année'), extra: offer, flex: 3),
        ],
      ),
    );
    return expand ? box : Center(child: box);
  }
}

/// Carte d'une formule : nom, pour qui, prix, bouton, puis ce qu'elle ajoute.
class _PlanCard extends StatelessWidget {
  const _PlanCard({
    required this.plan,
    required this.previousName,
    required this.items,
    required this.yearly,
    required this.recommended,
    required this.current,
    required this.align,
    required this.onChoose,
  });

  final Json plan;

  /// Formule précédente (« Tout l'Essentiel, plus : »), null pour la première.
  final String? previousName;
  final List<String> items;
  final bool yearly;
  final bool recommended;
  final bool current;

  /// Cartes côte à côte : même place réservée en haut, pour que les boutons tombent à la même hauteur.
  final bool align;
  final VoidCallback? onChoose;

  @override
  Widget build(BuildContext context) {
    final name = trServer(plan['name'] as String);
    final monthly = plan['monthlyPrice'] as int;
    final yearlyPrice = plan['yearlyPrice'] as int;
    final price = yearly ? yearlyPrice : monthly;
    final String intro;
    if (previousName == null) {
      intro = tr('Comprend :');
    } else {
      intro = RegExp(r'^[AEIOUYÉÈaeiouyéè]').hasMatch(previousName!) ? tr('Tout l\'{0}, plus :', [previousName]) : tr('Tout le {0}, plus :', [previousName]);
    }
    final label = current ? tr('Renouveler') : tr('Choisir {0}', [name]);
    final buttonStyle = ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size.fromHeight(48)),
      shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.circular(_S.button))),
      textStyle: const WidgetStatePropertyAll(TextStyle(fontFamily: 'SchibstedGrotesk', fontFamilyFallback: ['IBMPlexSansArabic', 'NotoSansArabic'], fontSize: _S.text, fontWeight: FontWeight.w600)),
    );
    final perMonth = Text(
      tr('soit {0} / mois', [_price((yearlyPrice / 12 / 1000).round() * 1000)]),
      style: TextStyle(fontSize: _S.small, color: AppColors.muted),
    );
    return Container(
      padding: const EdgeInsets.all(_S.unit * 3),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(_S.radius),
        border: Border.all(color: recommended ? AppColors.gold : AppColors.line, width: recommended ? 2 : 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Hauteur fixe : le badge ne décale pas la suite de la carte
          SizedBox(
            height: 32,
            child: Row(
              children: [
                Expanded(
                  child: Text(name, style: AppText.h2.copyWith(fontSize: 20), maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
                if (current) const _Pill(tone: _PillTone.ok, text: null) else if (recommended) const _Pill(tone: _PillTone.gold, text: null),
              ],
            ),
          ),
          const SizedBox(height: _S.unit),
          SizedBox(
            height: align ? _S.text * 1.4 * 2 : null,
            child: Text(
              trServer(plan['tagline'] as String),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: _S.text, color: AppColors.muted, height: 1.4),
            ),
          ),
          const SizedBox(height: _S.unit * 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  _price(price),
                  style: TextStyle(fontSize: _S.price, fontWeight: FontWeight.w600, color: AppColors.text, height: 1.1),
                ),
                const SizedBox(width: 6),
                Text(
                  yearly ? tr('/ an') : tr('/ mois'),
                  style: TextStyle(fontSize: _S.text, color: AppColors.muted),
                ),
              ],
            ),
          ),
          if (yearly) perMonth else if (align) Visibility(visible: false, maintainSize: true, maintainAnimation: true, maintainState: true, child: perMonth),
          const SizedBox(height: _S.unit * 2),
          recommended
              ? FilledButton(onPressed: onChoose, style: buttonStyle, child: Text(label))
              : OutlinedButton(
                  onPressed: onChoose,
                  style: buttonStyle.copyWith(side: WidgetStatePropertyAll(BorderSide(color: AppColors.navy, width: 1.2))),
                  child: Text(label),
                ),
          const SizedBox(height: _S.unit * 3),
          Divider(height: 1, color: AppColors.line),
          const SizedBox(height: _S.unit * 2),
          Text(
            intro,
            style: TextStyle(fontSize: _S.small, fontWeight: FontWeight.w600, color: AppColors.text),
          ),
          const SizedBox(height: _S.unit),
          for (final item in items) _CheckLine(text: item),
        ],
      ),
    );
  }
}

enum _PillTone { gold, ok }

/// Badge « Recommandée » (ambre) ou « Formule actuelle » (vert).
class _Pill extends StatelessWidget {
  const _Pill({required this.tone, required this.text});

  final _PillTone tone;
  final String? text;

  @override
  Widget build(BuildContext context) {
    final gold = tone == _PillTone.gold;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: gold ? AppColors.gold : AppColors.okSoft, borderRadius: BorderRadius.circular(Radii.pill)),
      child: Text(
        text ?? (gold ? tr('Recommandée') : tr('Formule actuelle')),
        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: gold ? AppColors.navy : AppColors.ok),
      ),
    );
  }
}

/// Coche verte, toujours la même.
class _Check extends StatelessWidget {
  const _Check({required this.yes});

  final bool yes;

  @override
  Widget build(BuildContext context) => yes
      ? Semantics(
          label: tr('Compris'),
          child: Icon(Symbols.check_circle_rounded, size: 20, color: AppColors.ok),
        )
      : Semantics(
          label: tr('Non compris'),
          child: Icon(Symbols.remove_rounded, size: 20, color: _S.dash),
        );
}

class _CheckLine extends StatelessWidget {
  const _CheckLine({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: _S.unit / 2),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _Check(yes: true),
        const SizedBox(width: _S.unit * 1.5),
        Expanded(
          child: Text(
            text,
            style: TextStyle(fontSize: _S.text, color: AppColors.text, height: 1.35),
          ),
        ),
      ],
    ),
  );
}

/// En-tête du comparatif, qui reste en haut pendant le défilement.
class _TableHead extends SliverPersistentHeaderDelegate {
  _TableHead({required this.names, required this.recommended, required this.column});

  final List<String> names;
  final int recommended;
  final double column;

  static const height = 56.0;

  @override
  double get minExtent => height;
  @override
  double get maxExtent => height;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) => Container(
    decoration: BoxDecoration(
      color: AppColors.card,
      borderRadius: overlapsContent || shrinkOffset > 0 ? null : const BorderRadius.vertical(top: Radius.circular(_S.radius)),
      border: Border(bottom: BorderSide(color: AppColors.line)),
      boxShadow: overlapsContent || shrinkOffset > 0 ? [BoxShadow(color: Palette.current.shadow, blurRadius: 8, offset: const Offset(0, 2))] : null,
    ),
    child: Row(
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsetsDirectional.only(start: _S.unit * 2),
            child: Text(
              tr('Fonction'),
              style: TextStyle(fontSize: _S.small, fontWeight: FontWeight.w600, color: AppColors.muted),
            ),
          ),
        ),
        for (final (i, n) in names.indexed)
          Container(
            width: column,
            height: height,
            alignment: Alignment.center,
            color: i == recommended ? _S.tint : null,
            child: Text(n, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.h2.copyWith(fontSize: 17)),
          ),
      ],
    ),
  );

  @override
  bool shouldRebuild(_TableHead old) => old.names != names || old.column != column || old.recommended != recommended;
}

class _TableRow extends StatelessWidget {
  const _TableRow({required this.label, required this.marks, required this.recommended, required this.column, required this.last});

  final String label;
  final List<bool> marks;
  final int recommended;
  final double column;
  final bool last;

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: AppColors.card,
      borderRadius: last ? const BorderRadius.vertical(bottom: Radius.circular(_S.radius)) : null,
      border: last ? null : Border(bottom: BorderSide(color: AppColors.line)),
    ),
    clipBehavior: last ? Clip.antiAlias : Clip.none,
    child: IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsetsDirectional.symmetric(horizontal: _S.unit * 2, vertical: _S.unit * 1.5),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: Text(
                  label,
                  style: TextStyle(fontSize: _S.text, color: AppColors.text),
                ),
              ),
            ),
          ),
          for (final (i, yes) in marks.indexed)
            Container(
              width: column,
              color: i == recommended ? _S.tint : null,
              alignment: Alignment.center,
              child: _Check(yes: yes),
            ),
        ],
      ),
    ),
  );
}

/// Téléphone : une formule à la fois (Essentiel / Pro / Premium), au lieu d'un tableau écrasé.
class _PlanTabs extends StatelessWidget {
  const _PlanTabs({required this.names, required this.selected, required this.recommended, required this.onChanged});

  final List<String> names;
  final int selected;
  final int recommended;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(4),
    decoration: BoxDecoration(
      color: AppColors.card,
      borderRadius: BorderRadius.circular(_S.button + 2),
      border: Border.all(color: AppColors.line),
    ),
    child: Row(
      children: [
        for (final (i, n) in names.indexed) ...[
          if (i > 0) const SizedBox(width: 4),
          Expanded(
            child: Semantics(
              button: true,
              selected: i == selected,
              child: Material(
                color: i == selected ? AppColors.navy : Colors.transparent,
                borderRadius: BorderRadius.circular(Radii.tag),
                child: InkWell(
                  borderRadius: BorderRadius.circular(Radii.tag),
                  onTap: () => onChanged(i),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 44),
                    alignment: Alignment.center,
                    child: Text(
                      n,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: _S.text, fontWeight: FontWeight.w600, color: i == selected ? Colors.white : AppColors.navy),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    ),
  );
}

class _FeatureList extends StatelessWidget {
  const _FeatureList({required this.rows, required this.included});

  final List<({String label, String key})> rows;
  final Set<String> included;

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: AppColors.card,
      borderRadius: BorderRadius.circular(_S.radius),
      border: Border.all(color: AppColors.line),
    ),
    child: Column(
      children: [
        for (final (i, r) in rows.indexed)
          Container(
            constraints: const BoxConstraints(minHeight: 48),
            padding: const EdgeInsets.symmetric(horizontal: _S.unit * 2, vertical: _S.unit),
            decoration: BoxDecoration(
              border: i == rows.length - 1 ? null : Border(bottom: BorderSide(color: AppColors.line)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    r.label,
                    style: TextStyle(fontSize: _S.text, color: included.contains(r.key) ? AppColors.text : AppColors.muted),
                  ),
                ),
                const SizedBox(width: _S.unit),
                _Check(yes: included.contains(r.key)),
              ],
            ),
          ),
      ],
    ),
  );
}

/// Encart discret sur le paiement.
class _PaymentNote extends StatelessWidget {
  const _PaymentNote();

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(_S.unit * 2),
    decoration: BoxDecoration(
      color: AppColors.card,
      borderRadius: BorderRadius.circular(_S.radius),
      border: Border.all(color: AppColors.line),
    ),
    child: Row(
      children: [
        for (final icon in const [Symbols.account_balance_rounded, Symbols.phone_iphone_rounded, Symbols.payments_rounded])
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 6),
            child: Icon(icon, size: 20, color: AppColors.navySoft),
          ),
        const SizedBox(width: _S.unit),
        Expanded(
          child: Text(
            tr('Paiement par virement, D17 ou en espèces : la formule est activée dès réception.'),
            style: TextStyle(fontSize: _S.small, color: AppColors.muted, height: 1.4),
          ),
        ),
      ],
    ),
  );
}

class _PendingCard extends StatelessWidget {
  const _PendingCard({required this.request, required this.instructions, required this.onCancel});

  final Json request;
  final String instructions;
  final Future<void> Function() onCancel;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(top: 12),
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(color: AppColors.accentSoft, borderRadius: BorderRadius.circular(Radii.field)),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Symbols.hourglass_top_rounded, color: AppColors.accent, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                tr('Demande en attente du paiement'),
                style: TextStyle(fontWeight: FontWeight.w600, color: AppColors.accent),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          tr('Formule {0} · {1} · {2} à régler par {3}', [
            trServer(request['planName'] as String),
            request['period'] == 'year' ? tr('un an') : tr('un mois'),
            dt(request['amount'] as int),
            trServer(request['methodLabel'] as String),
          ]),
        ),
        if (instructions.trim().isNotEmpty) ...[const SizedBox(height: 10), _Instructions(text: instructions)],
        const SizedBox(height: 8),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: TextButton(onPressed: onCancel, child: Text(tr('Annuler la demande'))),
        ),
      ],
    ),
  );
}

class _Instructions extends StatelessWidget {
  const _Instructions({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: AppColors.card,
      borderRadius: BorderRadius.circular(Radii.field),
      border: Border.all(color: AppColors.line),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: SelectableText(text, style: const TextStyle(height: 1.4))),
        IconButton(
          tooltip: tr('Copier'),
          icon: const Icon(Symbols.content_copy_rounded, size: 20),
          onPressed: () {
            Clipboard.setData(ClipboardData(text: text));
            showDone(context, tr('Copié.'));
          },
        ),
      ],
    ),
  );
}

class _HistoryRow extends StatelessWidget {
  const _HistoryRow({required this.request});

  final Json request;

  @override
  Widget build(BuildContext context) {
    final (label, tone) = switch (request['status']) {
      'confirmed' => (tr('Activée'), Tone.ok),
      'rejected' => (tr('Refusée'), Tone.danger),
      _ => (tr('Annulée'), Tone.info),
    };
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(Radii.field),
        border: Border.all(color: AppColors.line),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tr('Formule {0} · {1}', [trServer(request['planName'] as String), request['period'] == 'year' ? tr('un an') : tr('un mois')]),
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                Text(
                  '${date((request['createdAt'] as String).substring(0, 10))} · ${dt(request['amount'] as int)} · ${trServer(request['methodLabel'] as String)}',
                  style: TextStyle(color: AppColors.muted, fontSize: 13),
                ),
                if (request['note'] != null) Text(request['note'] as String, style: TextStyle(color: AppColors.danger, fontSize: 13)),
              ],
            ),
          ),
          Badge2(label, tone: tone),
        ],
      ),
    );
  }
}

/// Choix du moyen de paiement et envoi de la demande.
class _RequestSheet extends StatefulWidget {
  const _RequestSheet({required this.plan, required this.yearly, required this.methods, required this.instructions});

  final Json plan;
  final bool yearly;
  final List<Json> methods;
  final String instructions;

  @override
  State<_RequestSheet> createState() => _RequestSheetState();
}

class _RequestSheetState extends State<_RequestSheet> {
  late String _method = widget.methods.first['key'] as String;
  final _reference = TextEditingController();

  @override
  void dispose() {
    _reference.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    try {
      await SessionScope.api(context)
          .post('/api/subscription/requests', {'plan': widget.plan['code'], 'period': widget.yearly ? 'year' : 'month', 'method': _method, 'reference': _reference.text.trim()});
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final price = (widget.yearly ? widget.plan['yearlyPrice'] : widget.plan['monthlyPrice']) as int;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('Formule {0}', [trServer(widget.plan['name'] as String)]), style: AppText.h1.copyWith(fontSize: 24)),
            const SizedBox(height: 4),
            Text(tr('{0} TTC pour {1}', [dt(price), widget.yearly ? tr('un an') : tr('un mois')]), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            SectionTitle(tr('Moyen de paiement')),
            RadioGroup<String>(
              groupValue: _method,
              onChanged: (v) => setState(() => _method = v ?? _method),
              child: Column(
                children: [for (final m in widget.methods) RadioListTile<String>(value: m['key'] as String, title: Text(trServer(m['label'] as String)), contentPadding: EdgeInsets.zero, dense: true)],
              ),
            ),
            if (widget.instructions.trim().isNotEmpty) ...[const SizedBox(height: 8), _Instructions(text: widget.instructions)],
            const SizedBox(height: 12),
            TextField(
              controller: _reference,
              maxLength: 200,
              decoration: InputDecoration(labelText: tr('Référence du paiement (facultatif)'), helperText: tr('Numéro du virement ou de la transaction D17, si vous avez déjà payé')),
            ),
            const SizedBox(height: 12),
            ActionButton(label: tr('Envoyer la demande'), icon: Symbols.send_rounded, onPressed: _send),
            const SizedBox(height: 8),
            Text(tr('La formule est activée dès réception du paiement. Vous gardez l\'accès actuel en attendant.'), style: TextStyle(color: AppColors.muted, fontSize: 13)),
          ],
        ),
      ),
    );
  }
}
