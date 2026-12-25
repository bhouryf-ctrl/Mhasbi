import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/session.dart';
import 'kit.dart';
import 'layout.dart';
import 'tokens.dart';

/// Pastrami : le guide de l'application, une boule safran flottante qui parle en derja.
///
/// Il pose des questions, emmène au bon écran (« Wassalni lghadi »), montre le bouton à utiliser
/// (halo safran et bulle « Hna ! ») et lance des visites guidées. Il ne fait jamais rien à la place
/// de l'utilisateur. Sans clé d'API sur le serveur, il répond avec la carte de l'application.

/// Couleurs de la boule (même sur fond sombre : c'est un personnage).
const _saffron = Color(0xFFE3A23B);
const _terracotta = Color(0xFFC8643C);

/// Réglages locaux de Pastrami (cet appareil).
abstract final class PastramiPrefs {
  static const _proactive = 'pastrami_proactive';
  static const _welcomed = 'pastrami_welcomed';
  static const _seen = 'pastrami_seen_';

  static Future<bool> proactive() async => (await SharedPreferences.getInstance()).getBool(_proactive) ?? true;
  static Future<void> setProactive(bool v) async => (await SharedPreferences.getInstance()).setBool(_proactive, v);
  static Future<bool> welcomed() async => (await SharedPreferences.getInstance()).getBool(_welcomed) ?? false;
  static Future<void> setWelcomed() async => (await SharedPreferences.getInstance()).setBool(_welcomed, true);
  static Future<bool> seen(String screen) async => (await SharedPreferences.getInstance()).getBool('$_seen$screen') ?? false;
  static Future<void> setSeen(String screen) async => (await SharedPreferences.getInstance()).setBool('$_seen$screen', true);
}

/// Un message de la conversation.
class PastramiMessage {
  PastramiMessage({required this.fromUser, required this.text, this.actions = const [], this.fresh = false});

  factory PastramiMessage.fromJson(Json j) => PastramiMessage(fromUser: j['role'] == 'user', text: j['text'] as String, actions: (j['actions'] as List? ?? const []).cast<Json>());

  final bool fromUser;
  final String text;
  final List<Json> actions;

  /// Réponse qui vient d'arriver : le texte s'écrit au fur et à mesure.
  bool fresh;
}

/// Place Pastrami au-dessus de l'application. [openScreen] ouvre un écran par son identifiant
/// (celui de la carte du serveur) ; [screen] dit sur quel écran est l'utilisateur.
/// Place du dock des espaces à l'écran : la boule de Pastrami se range juste à côté
/// (au-dessus à droite sur téléphone). null : pas de dock visible.
abstract final class PastramiDock {
  static final rect = ValueNotifier<Rect?>(null);
  static final phone = ValueNotifier(false);

  /// Présentation de l'application ouverte : la boule et ses bulles se cachent.
  static final quiet = ValueNotifier(false);
}

class PastramiHost extends StatefulWidget {
  const PastramiHost({super.key, required this.child, required this.openScreen, required this.screen, this.bottomInset = 0});

  final Widget child;
  final Future<void> Function(String id) openScreen;
  final ValueListenable<String?> screen;

  /// Hauteur de la barre de navigation du bas (téléphone) : la boule se pose au-dessus.
  final double bottomInset;

  @override
  State<PastramiHost> createState() => _PastramiHostState();
}

class _PastramiHostState extends State<PastramiHost> {
  OverlayEntry? _ball;
  Api? _api;

  final messages = ValueNotifier<List<PastramiMessage>>([]);
  final typing = ValueNotifier(false);
  final open = ValueNotifier(false);
  final tip = ValueNotifier(false);
  final bubble = ValueNotifier<String?>(null);

  /// Briefing du matin en attente d'être lu : la boule s'anime, la carte ne s'ouvre qu'au toucher
  /// (elle ne vient plus se poser sur l'écran de travail).
  final briefing = ValueNotifier<Json?>(null);
  final briefingOpen = ValueNotifier(false);

  /// Pendant qu'on fait défiler l'écran, la boule se range au bord pour ne rien cacher.
  final tucked = ValueNotifier(false);
  Timer? _untuck;

  /// Feuille de conversation ouverte (téléphone) : la boule se cache derrière.
  final sheet = ValueNotifier(false);
  Json? status;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    widget.screen.addListener(_onScreen);
    PastramiDock.quiet.addListener(_onQuiet);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _ball = OverlayEntry(builder: (_) => _Ball(host: this));
      Overlay.of(context, rootOverlay: true).insert(_ball!);
      _welcome();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _api = SessionScope.api(context);
  }

  @override
  void didUpdateWidget(covariant PastramiHost old) {
    super.didUpdateWidget(old);
    if (old.screen != widget.screen) {
      old.screen.removeListener(_onScreen);
      widget.screen.addListener(_onScreen);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _ball?.markNeedsBuild());
  }

  @override
  void dispose() {
    widget.screen.removeListener(_onScreen);
    PastramiDock.quiet.removeListener(_onQuiet);
    _untuck?.cancel();
    _ball?.remove();
    _Highlight.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => NotificationListener<UserScrollNotification>(
    onNotification: (n) {
      if (n.direction != ScrollDirection.idle) {
        tucked.value = true;
        _untuck?.cancel();
      } else {
        _untuck?.cancel();
        _untuck = Timer(const Duration(seconds: 3), () => tucked.value = false);
      }
      return false;
    },
    child: widget.child,
  );

  double get bottomInset => widget.bottomInset;
  String? get screen => widget.screen.value;

  /// Première fois : bulle d'accueil au-dessus de la boule.
  Future<void> _welcome() async {
    if (await PastramiPrefs.welcomed()) {
      _onScreen();
      await _briefing();
      return;
    }
    // La présentation de l'application le montre déjà
    if (PastramiDock.quiet.value) return dismissBubble();
    bubble.value = lang.isArabic ? 'أهلا! أنا Pastrami، نعاونك تفهم Mhasbi.' : 'Ahla ! Ana Pastrami, n3awnek tfhem Mhasbi.';
  }

  void _onQuiet() {
    if (PastramiDock.quiet.value && bubble.value != null) dismissBubble();
  }

  /// Briefing du matin : une fois par jour, à la première ouverture (le serveur décide).
  Future<void> _briefing() async {
    if (_api == null) return;
    try {
      final b = (await _api!.get('/api/pastrami/briefing') as Json)['briefing'] as Json?;
      if (b == null || !mounted) return;
      briefing.value = b;
      // Le briefing est gardé dans la conversation : elle sera rechargée à l'ouverture
      status = null;
    } catch (_) {
      // Pas de briefing : l'application continue normalement
    }
  }

  void dismissBriefing() {
    briefing.value = null;
    briefingOpen.value = false;
  }

  /// « Ba3d » sur la bulle d'accueil : le briefing du jour arrive ensuite.
  void later() {
    dismissBubble();
    _briefing();
  }

  void dismissBubble({bool forever = true}) {
    bubble.value = null;
    if (forever) PastramiPrefs.setWelcomed();
  }

  /// Premier passage sur un écran qui a une visite : petite pastille sur la boule.
  Future<void> _onScreen() async {
    final id = screen;
    if (id == null || !await PastramiPrefs.proactive()) {
      tip.value = false;
      return;
    }
    await _status();
    final s = _screenInfo(id);
    tip.value = s?['tour'] != null && !await PastramiPrefs.seen(id);
  }

  Json? _screenInfo(String id) {
    for (final s in (status?['screens'] as List? ?? const []).cast<Json>()) {
      if (s['id'] == id) return s;
    }
    return null;
  }

  Future<void> _status({bool force = false}) async {
    if ((status != null && !force) || _loading || _api == null) return;
    _loading = true;
    try {
      status = await _api!.get('/api/pastrami') as Json;
      // La conversation commence toujours par l'accueil et les réponses rapides, puis les échanges du jour
      final w = (lang.isArabic ? status!['welcomeAr'] : status!['welcome']) as Json;
      messages.value = [
        PastramiMessage(fromUser: false, text: w['text'] as String, actions: (w['actions'] as List).cast<Json>()),
        ...(status!['history'] as List).cast<Json>().map(PastramiMessage.fromJson),
      ];
    } catch (_) {
      // Pastrami se tait : l'application continue normalement
    } finally {
      _loading = false;
    }
  }

  Future<void> toggle() async {
    tucked.value = false;
    // Un briefing attend : le premier toucher l'ouvre, sans rien recouvrir avant
    if (briefing.value != null && !briefingOpen.value && !open.value) {
      dismissBubble();
      briefingOpen.value = true;
      return;
    }
    dismissBubble();
    if (open.value) {
      open.value = false;
      return;
    }
    _Highlight.close();
    await _status();
    final id = screen;
    if (id != null) {
      tip.value = false;
      PastramiPrefs.setSeen(id);
    }
    if (!mounted) return;
    if (_phone(context)) {
      sheet.value = true;
      await showModalBottomSheet<void>(
        context: context,
        useRootNavigator: true,
        isScrollControlled: true,
        showDragHandle: true,
        backgroundColor: Palette.current.surface,
        builder: (sheet) => SizedBox(
          height: MediaQuery.sizeOf(sheet).height * 0.9,
          child: _Chat(host: this, onClose: () => Navigator.pop(sheet)),
        ),
      );
    } else {
      open.value = true;
    }
  }

  Future<void> send(String text) async {
    text = text.trim();
    if (text.isEmpty || typing.value) return;
    messages.value = [...messages.value, PastramiMessage(fromUser: true, text: text)];
    typing.value = true;
    try {
      final r = await _api!.post('/api/pastrami/chat', {'message': text, 'screen': ?screen, 'lang': lang.isArabic ? 'ar' : 'fr'}) as Json;
      if (status != null) status!['remaining'] = r['remaining'];
      messages.value = [...messages.value, PastramiMessage(fromUser: false, text: r['text'] as String, actions: (r['actions'] as List).cast<Json>(), fresh: true)];
    } catch (e) {
      messages.value = [...messages.value, PastramiMessage(fromUser: false, text: lang.isArabic ? 'Pastrami يرقد شوية… عاود بعد.' : 'Pastrami yer9od chwaya… 3awed ba3d.', fresh: true)];
    } finally {
      typing.value = false;
    }
  }

  Future<void> clear() async {
    try {
      await _api!.delete('/api/pastrami/history');
    } catch (_) {}
    status = null;
    await _status(force: true);
  }

  /// Bouton d'une réponse : ouvrir un écran, montrer un élément, lancer une visite, répondre.
  Future<void> act(Json action, {VoidCallback? closeSheet}) async {
    switch (action['type']) {
      case 'replies':
        return;
      case 'open':
        closeSheet?.call();
        open.value = false;
        await widget.openScreen(action['screen'] as String);
      case 'show':
        closeSheet?.call();
        open.value = false;
        await widget.openScreen(action['screen'] as String);
        if (!mounted) return;
        await _Highlight.show(context, action['guide_id'] as String, (action['text'] as String?)?.isNotEmpty == true ? action['text'] as String : (lang.isArabic ? 'هنا!' : 'Hna !'));
      case 'tour':
        closeSheet?.call();
        open.value = false;
        await runTour(action['tour'] as String);
    }
  }

  /// Visite guidée : chaque étape ouvre son écran et montre l'élément, avec « Étape suivante ».
  Future<void> runTour(String id) async {
    await _status();
    final tour = (status?['tours'] as List? ?? const []).cast<Json>().where((t) => t['id'] == id).firstOrNull;
    if (tour == null) return;
    final steps = (tour['steps'] as List).cast<Json>();
    for (var i = 0; i < steps.length; i++) {
      final step = steps[i];
      if (screen != step['screen']) await widget.openScreen(step['screen'] as String);
      if (!mounted) return;
      final text = (lang.isArabic ? step['text_ar'] : step['text']) as String;
      final next = await _Highlight.show(context, step['guide_id'] as String?, text, step: (i + 1, steps.length));
      if (!next) return;
    }
  }
}

bool _phone(BuildContext context) => MediaQuery.sizeOf(context).width < Breakpoints.tablet;

// ---------------------------------------------------------------------------------------------
// La boule
// ---------------------------------------------------------------------------------------------

class _Ball extends StatelessWidget {
  const _Ball({required this.host});

  final _PastramiHostState host;

  @override
  Widget build(BuildContext context) {
    final rtl = Directionality.of(host.context) == TextDirection.rtl;
    return ListenableBuilder(
      listenable: Listenable.merge([BottomBarPresence.count, PastramiDock.rect, PastramiDock.quiet, host.tucked, host.briefingOpen]),
      builder: (context, _) {
        if (PastramiDock.quiet.value) return const SizedBox.shrink();
        final bars = BottomBarPresence.count.value;
        final phone = _phone(context);
        final safe = MediaQuery.paddingOf(context).bottom;
        final size = MediaQuery.sizeOf(context);
        final dock = PastramiDock.rect.value;
        // Au-dessus de la barre du bas (téléphone) et des barres collantes (validation, total)
        var bottom = (phone ? host.bottomInset + safe : 0) + (bars > 0 ? 76.0 : 0) + Space.m;
        var side = phone ? Space.m : Space.l;
        if (dock != null) {
          if (phone || PastramiDock.phone.value) {
            // Téléphone : juste au-dessus du dock, à droite (à gauche en arabe)
            bottom = size.height - dock.top + Space.xs;
            side = Space.s + 2;
          } else {
            // Ordinateur, tablette : à côté du dock, alignée avec lui, comme un élément de la même barre
            bottom = size.height - dock.bottom + (dock.height - 56) / 2;
            side = rtl ? dock.left - Space.s - 56 : size.width - dock.right - Space.s - 56;
          }
        }
        return Directionality(
          textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
          child: Stack(
            children: [
              // Panneau de conversation (ordinateur)
              ValueListenableBuilder<bool>(
                valueListenable: host.open,
                builder: (context, open, _) => PositionedDirectional(
                  end: side,
                  bottom: bottom + 64,
                  child: IgnorePointer(
                    ignoring: !open,
                    child: AnimatedScale(
                      scale: open ? 1 : 0.6,
                      alignment: rtl ? Alignment.bottomLeft : Alignment.bottomRight,
                      duration: Motion.of(context, Motion.open),
                      curve: Curves.easeOutBack,
                      child: AnimatedOpacity(
                        opacity: open ? 1 : 0,
                        duration: Motion.of(context, Motion.open),
                        child: open
                            ? Material(
                                elevation: 12,
                                color: Palette.current.surface,
                                shadowColor: const Color(0x55513A1C),
                                borderRadius: BorderRadius.circular(Radii.hero),
                                clipBehavior: Clip.antiAlias,
                                child: SizedBox(
                                  width: 380,
                                  height: math.min(600, MediaQuery.sizeOf(context).height - bottom - 100),
                                  child: Directionality(
                                    textDirection: Directionality.of(host.context),
                                    child: _Chat(host: host, onClose: () => host.open.value = false),
                                  ),
                                ),
                              )
                            : const SizedBox(width: 380, height: 10),
                      ),
                    ),
                  ),
                ),
              ),
              // Bulle d'accueil
              ValueListenableBuilder<String?>(
                valueListenable: host.bubble,
                builder: (context, text, _) => text == null
                    ? const SizedBox.shrink()
                    : PositionedDirectional(
                        end: side,
                        bottom: bottom + 66,
                        child: Directionality(
                          textDirection: Directionality.of(host.context),
                          child: _WelcomeBubble(text: text, host: host),
                        ),
                      ),
              ),
              // Briefing du matin (ouvert d'un toucher sur la boule)
              ValueListenableBuilder<Json?>(
                valueListenable: host.briefing,
                builder: (context, b, _) => b == null || !host.briefingOpen.value
                    ? const SizedBox.shrink()
                    : PositionedDirectional(
                        end: side,
                        bottom: bottom + 66,
                        child: Directionality(
                          textDirection: Directionality.of(host.context),
                          child: _BriefingCard(briefing: b, host: host),
                        ),
                      ),
              ),
              PositionedDirectional(
                end: side,
                bottom: bottom,
                child: ValueListenableBuilder<bool>(
                  valueListenable: host.sheet,
                  // Clavier ouvert : la boule disparaît (elle cacherait la saisie) ;
                  // pendant le défilement, elle se range à moitié au bord de l'écran
                  builder: (context, hidden, ball) => hidden || (phone && MediaQuery.viewInsetsOf(context).bottom > 0)
                      ? const SizedBox.shrink()
                      : AnimatedSlide(
                          offset: host.tucked.value && !host.open.value ? Offset(rtl ? -0.75 : 0.75, 0) : Offset.zero,
                          duration: Motion.of(context, Motion.open),
                          curve: Curves.easeOutCubic,
                          child: AnimatedOpacity(opacity: host.tucked.value && !host.open.value ? .55 : 1, duration: Motion.of(context, Motion.open), child: ball),
                        ),
                  child: Semantics(
                    button: true,
                    label: 'Pastrami',
                    child: Tooltip(
                      message: lang.isArabic ? 'Pastrami، دليلك في Mhasbi' : 'Pastrami, dalil mta3ek fi Mhasbi',
                      child: GestureDetector(
                        onTap: host.toggle,
                        child: ValueListenableBuilder<Json?>(
                          valueListenable: host.briefing,
                          builder: (context, b, face) => b == null ? face! : _Bounce(child: face!),
                          child: ValueListenableBuilder<bool>(
                            valueListenable: host.tip,
                            builder: (context, tip, _) => PastramiFace(size: 56, tip: tip || host.briefing.value != null),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Le visage de Pastrami : sphère safran vers terracotta, reflet, deux yeux qui clignent et suivent le pointeur.
class PastramiFace extends StatefulWidget {
  const PastramiFace({super.key, this.size = 56, this.tip = false, this.still = false});

  final double size;
  final bool tip;

  /// Sans animation (petite boule de l'en-tête).
  final bool still;

  /// Coupé dans les tests : une respiration sans fin empêcherait l'écran de se « poser ».
  static bool animations = true;

  @override
  State<PastramiFace> createState() => _PastramiFaceState();
}

class _PastramiFaceState extends State<PastramiFace> with TickerProviderStateMixin {
  late final AnimationController _breath = AnimationController(vsync: this, duration: const Duration(milliseconds: 3200));
  late final AnimationController _blink = AnimationController(vsync: this, duration: const Duration(milliseconds: 180));
  Timer? _blinkTimer;
  Offset _look = Offset.zero;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = MediaQuery.disableAnimationsOf(context) || widget.still || !PastramiFace.animations;
    if (reduce) {
      _breath.stop();
      _blinkTimer?.cancel();
    } else if (!_breath.isAnimating) {
      _breath.repeat(reverse: true);
      _scheduleBlink();
    }
  }

  void _scheduleBlink() {
    _blinkTimer?.cancel();
    _blinkTimer = Timer(Duration(milliseconds: 2500 + math.Random().nextInt(3500)), () async {
      if (!mounted) return;
      await _blink.forward();
      await _blink.reverse();
      _scheduleBlink();
    });
  }

  @override
  void dispose() {
    _blinkTimer?.cancel();
    _breath.dispose();
    _blink.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onHover: widget.still ? null : (e) => setState(() => _look = Offset(((e.localPosition.dx / s) - 0.5).clamp(-0.5, 0.5), ((e.localPosition.dy / s) - 0.5).clamp(-0.5, 0.5))),
      onExit: (_) => setState(() => _look = Offset.zero),
      child: AnimatedBuilder(
        animation: Listenable.merge([_breath, _blink]),
        builder: (context, _) {
          final scale = 1 + 0.04 * Curves.easeInOut.transform(_breath.value);
          return Transform.scale(
            scale: scale,
            child: SizedBox(
              width: s,
              height: s,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: const RadialGradient(center: Alignment(-0.35, -0.45), radius: 1.05, colors: [Color(0xFFF2C46B), _saffron, _terracotta], stops: [0, 0.5, 1]),
                      boxShadow: s > 40 ? const [BoxShadow(color: Color(0x66A8552A), blurRadius: 18, offset: Offset(0, 8)), BoxShadow(color: Color(0x33E3A23B), blurRadius: 4, spreadRadius: 1)] : null,
                    ),
                  ),
                  // Reflet lumineux
                  Positioned(
                    left: s * 0.2,
                    top: s * 0.12,
                    child: Container(
                      width: s * 0.3,
                      height: s * 0.16,
                      decoration: BoxDecoration(borderRadius: BorderRadius.circular(s), color: const Color(0x80FFFFFF)),
                    ),
                  ),
                  // Yeux
                  for (final x in [0.34, 0.6])
                    Positioned(
                      left: s * x + _look.dx * s * 0.08,
                      top: s * 0.44 + _look.dy * s * 0.06,
                      child: Container(
                        width: s * 0.1,
                        height: s * 0.13 * (1 - 0.85 * _blink.value),
                        decoration: BoxDecoration(color: const Color(0xFF2A1A10), borderRadius: BorderRadius.circular(s)),
                      ),
                    ),
                  if (widget.tip)
                    PositionedDirectional(
                      top: 0,
                      end: 0,
                      child: Container(
                        width: s * 0.26,
                        height: s * 0.26,
                        decoration: BoxDecoration(
                          color: Palette.current.primary,
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 2),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _WelcomeBubble extends StatelessWidget {
  const _WelcomeBubble({required this.text, required this.host});

  final String text;
  final _PastramiHostState host;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    return Material(
      elevation: 8,
      color: p.surface,
      borderRadius: BorderRadius.circular(Radii.card),
      child: Container(
        width: 260,
        padding: const EdgeInsets.all(Space.m),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(Radii.card),
          border: Border.all(color: _saffron.withValues(alpha: 0.5)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(text, style: TypeScale.body),
            const SizedBox(height: Space.s),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(onPressed: host.later, child: Text(lang.isArabic ? 'بعد' : 'Ba3d')),
                const SizedBox(width: Space.xs),
                FilledButton(onPressed: host.toggle, child: Text(lang.isArabic ? 'يالله' : 'Yalla')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// La boule saute doucement tant que le briefing n'est pas lu.
class _Bounce extends StatefulWidget {
  const _Bounce({required this.child});

  final Widget child;

  @override
  State<_Bounce> createState() => _BounceState();
}

class _BounceState extends State<_Bounce> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context) || !PastramiFace.animations) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _c,
    builder: (context, child) => Transform.translate(offset: Offset(0, -6 * Curves.easeOut.transform(_c.value)), child: child),
    child: widget.child,
  );
}

/// Carte « Briefing » : 3 à 5 lignes en derja, 2 ou 3 boutons d'action, « Ba3d ».
class _BriefingCard extends StatelessWidget {
  const _BriefingCard({required this.briefing, required this.host});

  final Json briefing;
  final _PastramiHostState host;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final lines = (briefing['lines'] as List).cast<Json>();
    final actions = (briefing['actions'] as List).cast<Json>();
    final width = math.min(340.0, MediaQuery.sizeOf(context).width - 2 * Space.m);
    return Material(
      elevation: 10,
      color: p.surface,
      borderRadius: BorderRadius.circular(Radii.card),
      child: Container(
        width: width,
        padding: const EdgeInsets.all(Space.m),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(Radii.card),
          border: Border.all(color: _saffron.withValues(alpha: 0.6)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(Symbols.wb_sunny_rounded, color: _saffron, size: 22),
                const SizedBox(width: Space.xs),
                Text('Briefing', style: TypeScale.plex(16, weight: FontWeight.w700)),
              ],
            ),
            const SizedBox(height: Space.xs),
            Text(briefing['title'] as String, style: TypeScale.small.copyWith(color: p.inkSecondary)),
            const SizedBox(height: Space.xs),
            for (final l in lines)
              Padding(
                padding: const EdgeInsets.only(top: Space.xxs),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Container(
                        width: 6,
                        height: 6,
                        decoration: const BoxDecoration(color: _saffron, shape: BoxShape.circle),
                      ),
                    ),
                    const SizedBox(width: Space.xs),
                    Expanded(child: Text(l['text'] as String, style: TypeScale.body)),
                  ],
                ),
              ),
            const SizedBox(height: Space.s),
            Wrap(
              spacing: Space.xs,
              runSpacing: Space.xs,
              children: [
                for (final a in actions)
                  FilledButton(
                    style: FilledButton.styleFrom(backgroundColor: _saffron, foregroundColor: const Color(0xFF1F1B16), visualDensity: VisualDensity.compact),
                    onPressed: () {
                      host.dismissBriefing();
                      host.act(a);
                    },
                    child: Text(a['label'] as String),
                  ),
                TextButton(onPressed: host.dismissBriefing, child: const Text('Ba3d')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------------------------
// La conversation
// ---------------------------------------------------------------------------------------------

class _Chat extends StatefulWidget {
  const _Chat({required this.host, required this.onClose});

  final _PastramiHostState host;
  final VoidCallback onClose;

  @override
  State<_Chat> createState() => _ChatState();
}

class _ChatState extends State<_Chat> {
  final _input = TextEditingController();
  final _scroll = ScrollController();

  _PastramiHostState get host => widget.host;

  @override
  void initState() {
    super.initState();
    host.messages.addListener(_toEnd);
    host.typing.addListener(_toEnd);
    _toEnd();
  }

  @override
  void dispose() {
    host.messages.removeListener(_toEnd);
    host.typing.removeListener(_toEnd);
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _toEnd() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (_scroll.hasClients) _scroll.animateTo(_scroll.position.maxScrollExtent, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
  });

  void _send([String? text]) {
    final t = text ?? _input.text;
    _input.clear();
    host.send(t);
  }

  /// Suggestions selon l'écran ouvert.
  List<String> _suggestions() {
    final ar = lang.isArabic;
    return switch (host.screen) {
      'leak' => ar ? ['كيفاش نقرا الـ fuite؟', 'علاش الـ fiabilité 0 %؟'] : ['Kifech na9ra el fuite ?', '3lech el fiabilité 0 % ?'],
      'stock' => ar ? ['كيفاش نعمل inventaire؟', 'تكسرت حاجة، شنوة نعمل؟'] : ['Kifech na3mel inventaire ?', 'Tkassret 7aja, chnouwa na3mel ?'],
      'handover' => ar ? ['شنوة نحط في Restant؟'] : ['Chnouwa n7ott fi Restant ?'],
      'partners' => ar ? ['كيفاش نزيد partenaire؟', 'كيفاش نطبع الكارتات؟'] : ['Kifech nzid partenaire ?', 'Kifech ntba3 les cartes membres ?'],
      'count' => ar ? ['كيفاش نسجل البيع متاع الصباح؟'] : ['Kifech nsajjel el bi3 mta3 sbe7 ?'],
      'closure' || 'delivery' => ar ? ['علاش القراءة الأوتوماتيكية ما تمشيش؟'] : ['3lech el lecture automatique ma temchich ?'],
      'summary' => ar ? ['شنوة معناها marge brute؟'] : ['Chnouwa ma3neha marge brute ?'],
      'planning' => ar ? ['كيفاش نعمل البلانينغ؟'] : ['Kifech na3mel el planning ?'],
      _ => ar ? ['وريني التطبيقة'] : ['Warrini el app'],
    };
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final ar = lang.isArabic;
    final enabled = host.status?['enabled'] as bool? ?? true;
    return Column(
      children: [
        // En-tête
        Container(
          padding: const EdgeInsetsDirectional.fromSTEB(Space.m, Space.s, Space.xs, Space.s),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: p.border)),
          ),
          child: Row(
            children: [
              const PastramiFace(size: 34, still: true),
              const SizedBox(width: Space.s),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Pastrami', style: TypeScale.h3),
                    Text(ar ? 'دليلك في Mhasbi' : 'Dalil mta3ek fi Mhasbi', style: TypeScale.small),
                  ],
                ),
              ),
              IconButton(
                tooltip: ar ? 'امسح الحديث' : 'Effacer la conversation',
                icon: const Icon(Symbols.delete_sweep_rounded),
                onPressed: () async {
                  final ok = await showDialog<bool>(
                    context: context,
                    builder: (d) => AlertDialog(
                      title: Text(ar ? 'نمسحو الحديث؟' : 'Effacer la conversation ?'),
                      actions: [
                        TextButton(onPressed: () => Navigator.pop(d, false), child: Text(tr('Annuler'))),
                        FilledButton(onPressed: () => Navigator.pop(d, true), child: Text(ar ? 'امسح' : 'Effacer')),
                      ],
                    ),
                  );
                  if (ok == true) await host.clear();
                },
              ),
              IconButton(tooltip: ar ? 'صغّر' : 'Réduire', icon: const Icon(Symbols.keyboard_arrow_down_rounded), onPressed: widget.onClose),
            ],
          ),
        ),
        if (!enabled)
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, 0),
            child: InfoHint(
              ar
                  ? 'Pastrami يرقد شوية… عاود بعد شوية. توة نجاوبك بالخريطة متاع التطبيقة، وتنجم تلوج بـ Ctrl+K.'
                  : 'Pastrami yer9od chwaya… 3awed ba3d chwaya. Tawa njawbek b la carte mta3 el app, w tnajjem tlawwej b Ctrl+K.',
              icon: Symbols.bedtime_rounded,
            ),
          ),
        // Messages
        Expanded(
          child: ValueListenableBuilder<List<PastramiMessage>>(
            valueListenable: host.messages,
            builder: (context, list, _) => ValueListenableBuilder<bool>(
              valueListenable: host.typing,
              builder: (context, typing, _) => ListView(
                controller: _scroll,
                padding: const EdgeInsets.all(Space.m),
                children: [
                  Wrap(
                    spacing: Space.xs,
                    runSpacing: Space.xs,
                    children: [
                      for (final s in _suggestions())
                        ActionChip(
                          label: Text(s, style: TypeScale.small),
                          onPressed: () => _send(s),
                        ),
                    ],
                  ),
                  const SizedBox(height: Space.m),
                  for (final m in list)
                    _Bubble(
                      message: m,
                      host: host,
                      onReply: _send,
                      onAct: (a) => host.act(a, closeSheet: _phone(context) ? widget.onClose : null),
                    ),
                  if (typing) const _Typing(),
                ],
              ),
            ),
          ),
        ),
        // Saisie
        Container(
          padding: const EdgeInsets.all(Space.s),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: p.border)),
          ),
          child: SafeArea(
            top: false,
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _input,
                    minLines: 1,
                    maxLines: 4,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _send(),
                    decoration: InputDecoration(hintText: ar ? 'اكتب سؤالك…' : 'Ekteb so2alek…', isDense: true),
                  ),
                ),
                const SizedBox(width: Space.xs),
                IconButton.filled(
                  tooltip: ar ? 'ابعث' : 'Envoyer',
                  style: IconButton.styleFrom(backgroundColor: _saffron, foregroundColor: const Color(0xFF1F1B16)),
                  icon: const Icon(Symbols.send_rounded),
                  onPressed: _send,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.message, required this.host, required this.onReply, required this.onAct});

  final PastramiMessage message;
  final _PastramiHostState host;
  final void Function(String) onReply;
  final void Function(Json) onAct;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final user = message.fromUser;
    final replies = [for (final a in message.actions.where((a) => a['type'] == 'replies')) ...(a['replies'] as List).cast<String>()];
    final buttons = message.actions.where((a) => const ['open', 'show', 'tour'].contains(a['type'])).toList();
    final last = host.messages.value.isNotEmpty && identical(host.messages.value.last, message);
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s),
      child: Column(
        crossAxisAlignment: user ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 300),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: Space.m, vertical: Space.s),
              decoration: BoxDecoration(
                color: user ? p.primary : p.surfaceAlt,
                borderRadius: BorderRadiusDirectional.only(
                  topStart: const Radius.circular(Radii.card),
                  topEnd: const Radius.circular(Radii.card),
                  bottomStart: Radius.circular(user ? Radii.card : 4),
                  bottomEnd: Radius.circular(user ? 4 : Radii.card),
                ).resolve(Directionality.of(context)),
              ),
              child: message.fresh
                  ? _TypeWriter(
                      text: message.text,
                      style: TypeScale.body.copyWith(color: user ? p.onPrimary : p.ink),
                      onDone: () => message.fresh = false,
                    )
                  : Text(message.text, style: TypeScale.body.copyWith(color: user ? p.onPrimary : p.ink)),
            ),
          ),
          if (buttons.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: Space.xs),
              child: Wrap(
                spacing: Space.xs,
                runSpacing: Space.xs,
                children: [
                  for (final a in buttons)
                    a['type'] == 'open'
                        ? FilledButton.icon(
                            style: FilledButton.styleFrom(backgroundColor: _saffron, foregroundColor: const Color(0xFF1F1B16)),
                            onPressed: () => onAct(a),
                            icon: const Icon(Symbols.near_me_rounded, size: 18),
                            label: Text(a['label'] as String),
                          )
                        : OutlinedButton.icon(
                            onPressed: () => onAct(a),
                            icon: Icon(a['type'] == 'tour' ? Symbols.tour_rounded : Symbols.ads_click_rounded, size: 18),
                            label: Text(a['label'] as String),
                          ),
                ],
              ),
            ),
          // Réponses rapides : seulement sous le dernier message
          if (replies.isNotEmpty && last)
            Padding(
              padding: const EdgeInsets.only(top: Space.xs),
              child: Wrap(
                spacing: Space.xs,
                runSpacing: Space.xs,
                children: [for (final r in replies) FilterPill(label: r, selected: false, onTap: () => onReply(r))],
              ),
            ),
        ],
      ),
    );
  }
}

/// Le texte s'écrit au fur et à mesure (comme en direct), sauf si l'on réduit les animations.
class _TypeWriter extends StatefulWidget {
  const _TypeWriter({required this.text, required this.style, required this.onDone});

  final String text;
  final TextStyle style;
  final VoidCallback onDone;

  @override
  State<_TypeWriter> createState() => _TypeWriterState();
}

class _TypeWriterState extends State<_TypeWriter> {
  int _shown = 0;
  Timer? _timer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_timer != null) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _shown = widget.text.length;
      widget.onDone();
      return;
    }
    _timer = Timer.periodic(const Duration(milliseconds: 16), (t) {
      if (!mounted) return t.cancel();
      setState(() => _shown = math.min(widget.text.length, _shown + 3));
      if (_shown >= widget.text.length) {
        t.cancel();
        widget.onDone();
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Text(widget.text.substring(0, _shown), style: widget.style);
}

class _Typing extends StatefulWidget {
  const _Typing();

  @override
  State<_Typing> createState() => _TypingState();
}

class _TypingState extends State<_Typing> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    return Row(
      children: [
        AnimatedBuilder(
          animation: _c,
          builder: (context, _) => Row(
            children: [
              for (var i = 0; i < 3; i++)
                Container(
                  margin: const EdgeInsets.only(right: 3),
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: _saffron.withValues(alpha: 0.35 + 0.65 * (0.5 + 0.5 * math.sin((_c.value * 2 * math.pi) - i * 0.9))),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(width: Space.xs),
        Text(lang.isArabic ? 'Pastrami يكتب…' : 'Pastrami yekteb…', style: TypeScale.small.copyWith(color: p.inkMuted)),
      ],
    );
  }
}

// ---------------------------------------------------------------------------------------------
// La surbrillance
// ---------------------------------------------------------------------------------------------

/// Voile léger, halo safran animé autour de l'élément, bulle avec « Mrigel » (et « Étape suivante »).
abstract final class _Highlight {
  static OverlayEntry? _entry;
  static Completer<bool>? _done;

  static void close([bool next = false]) {
    _entry?.remove();
    _entry = null;
    if (_done != null && !_done!.isCompleted) _done!.complete(next);
    _done = null;
  }

  /// Attend que l'élément soit à l'écran (l'écran charge ses données), le fait défiler, puis le montre.
  /// Renvoie true si l'utilisateur passe à l'étape suivante.
  static Future<bool> show(BuildContext context, String? guideId, String text, {(int, int)? step}) async {
    close();
    final overlay = Overlay.of(context, rootOverlay: true);
    Rect? rect;
    if (guideId != null) {
      BuildContext? target;
      for (var i = 0; i < 40 && target == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        target = GuideRegistry.contextOf(guideId);
      }
      if (target != null && target.mounted) {
        await Scrollable.ensureVisible(target, alignment: 0.35, duration: const Duration(milliseconds: 350));
        await Future<void>.delayed(const Duration(milliseconds: 60));
        if (target.mounted) {
          final box = target.findRenderObject() as RenderBox?;
          if (box != null && box.hasSize) rect = box.localToGlobal(Offset.zero) & box.size;
        }
      }
    }
    final done = _done = Completer<bool>();
    _entry = OverlayEntry(
      builder: (_) => _HighlightLayer(rect: rect, text: text, step: step),
    );
    overlay.insert(_entry!);
    return done.future;
  }
}

class _HighlightLayer extends StatefulWidget {
  const _HighlightLayer({required this.rect, required this.text, this.step});

  final Rect? rect;
  final String text;
  final (int, int)? step;

  @override
  State<_HighlightLayer> createState() => _HighlightLayerState();
}

class _HighlightLayerState extends State<_HighlightLayer> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 1200));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!MediaQuery.disableAnimationsOf(context)) _pulse.repeat(reverse: true);
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final r = widget.rect?.inflate(6);
    final last = widget.step == null || widget.step!.$1 == widget.step!.$2;
    final ar = lang.isArabic;
    // Bulle sous l'élément s'il y a la place, sinon au-dessus ; sans élément, au centre
    const bubbleW = 280.0;
    double left = r == null ? (size.width - bubbleW) / 2 : (r.center.dx - bubbleW / 2).clamp(12.0, size.width - bubbleW - 12);
    final below = r == null || r.bottom + 170 < size.height;
    final top = r == null ? size.height * 0.4 : (below ? r.bottom + 14 : null);
    final bottom = r != null && !below ? size.height - r.top + 14 : null;
    return Directionality(
      textDirection: ar ? TextDirection.rtl : TextDirection.ltr,
      child: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _Highlight.close(),
              child: AnimatedBuilder(
                animation: _pulse,
                builder: (context, _) => CustomPaint(painter: _VeilPainter(r, _pulse.value)),
              ),
            ),
          ),
          Positioned(
            left: left,
            top: top,
            bottom: bottom,
            width: bubbleW,
            child: Material(
              elevation: 10,
              color: Palette.current.surface,
              borderRadius: BorderRadius.circular(Radii.card),
              child: Padding(
                padding: const EdgeInsets.all(Space.m),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const PastramiFace(size: 26, still: true),
                        const SizedBox(width: Space.xs),
                        Text(r == null ? 'Pastrami' : (ar ? 'هنا!' : 'Hna !'), style: TypeScale.h3),
                        const Spacer(),
                        if (widget.step != null) StatusPill('${widget.step!.$1} / ${widget.step!.$2}', tone: PillTone.accent, dense: true),
                      ],
                    ),
                    const SizedBox(height: Space.xs),
                    Text(widget.text, style: TypeScale.body),
                    const SizedBox(height: Space.s),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        if (!last) TextButton(onPressed: () => _Highlight.close(), child: Text(ar ? 'نوقف' : 'Nwa99ef')),
                        const SizedBox(width: Space.xs),
                        FilledButton(
                          style: FilledButton.styleFrom(backgroundColor: _saffron, foregroundColor: const Color(0xFF1F1B16)),
                          onPressed: () => _Highlight.close(!last),
                          child: Text(last ? (ar ? 'مريقل' : 'Mrigel') : (ar ? 'الخطوة الجاية' : 'Étape suivante')),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _VeilPainter extends CustomPainter {
  _VeilPainter(this.rect, this.t);

  final Rect? rect;
  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    final veil = Path()..addRect(Offset.zero & size);
    if (rect != null) {
      final hole = RRect.fromRectAndRadius(rect!, const Radius.circular(Radii.card));
      veil.addRRect(hole);
      veil.fillType = PathFillType.evenOdd;
      canvas.drawPath(veil, Paint()..color = const Color(0x660E1726));
      canvas.drawRRect(
        hole.inflate(2 + 4 * t),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = _saffron.withValues(alpha: 0.9 - 0.5 * t),
      );
      canvas.drawRRect(
        hole.inflate(10 + 8 * t),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 6
          ..color = _saffron.withValues(alpha: 0.25 * (1 - t)),
      );
    } else {
      canvas.drawPath(veil, Paint()..color = const Color(0x440E1726));
    }
  }

  @override
  bool shouldRepaint(_VeilPainter old) => old.rect != rect || old.t != t;
}
