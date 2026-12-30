import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/api.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/room_walls.dart';
import '../core/session.dart';
import '../ui/room_plan.dart';
import '../ui/toast.dart';
import '../ui/widgets.dart';
import 'room_editor_screen.dart';

/// Plan lu sur une photo : envoi, lecture, vérification table par table, puis dessin. Rien n'est enregistré avant
/// que le gérant enregistre son plan ; la photo est effacée ensuite.
class RoomImportScreen extends StatefulWidget {
  const RoomImportScreen({super.key, required this.data, this.plan = 1});

  /// Plan où poser les tables lues
  final int plan;

  /// Réponse de /api/tables
  final Json data;

  @override
  State<RoomImportScreen> createState() => _RoomImportScreenState();
}

class _RoomImportScreenState extends State<RoomImportScreen> {
  static const _types = {'jpg': 'image/jpeg', 'jpeg': 'image/jpeg', 'png': 'image/png', 'webp': 'image/webp', 'pdf': 'application/pdf'};

  bool _loading = true, _busy = false;
  Json? _import;
  Uint8List? _image;
  Timer? _timer;
  int _checks = 0;

  /// Tables trouvées, telles que corrigées ici ; « ok » : vérifiée, « out » : écartée
  List<Json> _found = [];
  String _mean = 'none';
  int? _selected;

  /// Murs lus sur l'image, gardés sauf refus du gérant
  bool _withWalls = true;
  List? get _walls => (_import?['result'] as Json?)?['walls'] as List?;

  @override
  void initState() {
    super.initState();
    _check();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _check() async {
    final api = SessionScope.api(context);
    try {
      final import = (await api.get('/api/tables/plan-import') as Json)['import'] as Json?;
      if (!mounted) return;
      if (import != null && import['status'] == 'ready' && _found.isEmpty) {
        final image = import['isImage'] == true ? await api.bytes('/api/tables/plan-import/image') : null;
        if (!mounted) return;
        _open(import, image);
        return;
      }
      setState(() => (_import = import, _loading = false));
      if (import != null && const ['pending', 'reading'].contains(import['status'])) _wait();
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      showError(context, e);
    }
  }

  void _wait() {
    _timer?.cancel();
    // De plus en plus espacé : la lecture prend de quelques secondes à une ou deux minutes
    _timer = Timer(Duration(seconds: (2 + _checks++ ~/ 5).clamp(2, 8)), _check);
  }

  void _open(Json import, Uint8List? image) {
    final result = import['result'] as Json;
    setState(() {
      _import = import;
      _image = image;
      _loading = false;
      _mean = result['numbersMean'] as String? ?? 'none';
      _found = [
        for (final (i, t) in (result['tables'] as List).cast<Json>().indexed) {...t, 'key': i + 1, 'ok': t['doubt'] == null && t['number'] != null},
      ];
    });
  }

  Future<void> _send(List<(String, Uint8List)> files) async {
    if (files.isEmpty) return;
    final (name, bytes) = files.first;
    final type = _types[name.split('.').last.toLowerCase()] ?? (name.contains('.') ? null : 'image/jpeg');
    if (type == null) return Toast.show(context, error: true, tr('Envoyez une photo (JPEG, PNG, WebP) ou un PDF.'));
    setState(() => _busy = true);
    try {
      final import = await SessionScope.api(context).upload('/api/tables/plan-import', [UploadPage(name, bytes, type)]) as Json;
      if (!mounted) return;
      _checks = 0;
      setState(() => _import = import);
      _wait();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _photo(ImageSource source) async {
    try {
      final f = await ImagePicker().pickImage(source: source, imageQuality: 90, maxWidth: 3000);
      if (f == null) return;
      final bytes = await f.readAsBytes();
      if (mounted) await _send([(f.name, bytes)]);
    } on PlatformException {
      if (mounted) Toast.show(context, error: true, tr('Appareil photo indisponible : choisissez une image.'));
    }
  }

  Future<void> _file() async {
    final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: _types.keys.toList());
    final read = [for (final f in files.take(1)) (f.name, await f.readAsBytes())];
    if (mounted) await _send(read);
  }

  Future<void> _drop() async {
    _timer?.cancel();
    try {
      await SessionScope.api(context).delete('/api/tables/plan-import');
      if (!mounted) return;
      setState(() {
        _import = _image = null;
        _found = [];
        _selected = null;
      });
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  // --- Vérification

  List<Json> get _kept => [
    for (final t in _found)
      if (t['out'] != true) t,
  ];
  List<Json> get _toCheck => [
    for (final t in _kept)
      if (t['ok'] != true) t,
  ];
  Set<int> get _twice {
    final seen = <int>{}, out = <int>{};
    for (final t in _kept) {
      final n = t['number'] as int?;
      if (n != null && !seen.add(n)) out.add(n);
    }
    return out;
  }

  Set<Object?> get _existing => {for (final t in (widget.data['tables'] as List).cast<Json>()) t['number']};

  void _setMean(String mean) => setState(() {
    _mean = mean;
    final seen = <int>{};
    for (final t in _found) {
      final printed = t['printed'] as int?;
      if (printed == null) continue;
      if (mean == 'seats') {
        t['seats'] = printed.clamp(1, 99);
        t['number'] = null;
        t['ok'] = false;
      } else {
        final fresh = seen.add(printed);
        t['number'] = fresh ? printed : null;
        t['ok'] = fresh && t['doubt'] != 'unsure';
      }
    }
  });

  /// Numérote les tables qui n'ont pas de numéro, de haut en bas puis de gauche à droite.
  void _number() => setState(() {
    final used = {for (final t in _kept) t['number']};
    final rest = [
      for (final t in _kept)
        if (t['number'] == null) t,
    ];
    double v(Json t, String k) => (t[k] as num).toDouble();
    rest.sort((a, b) => (v(a, 'y') - v(b, 'y')).abs() > .5 ? v(a, 'y').compareTo(v(b, 'y')) : v(a, 'x').compareTo(v(b, 'x')));
    var n = 1;
    for (final t in rest) {
      while (used.contains(n)) {
        n++;
      }
      t['number'] = n;
      used.add(n);
      if (t['doubt'] != 'unsure') t['ok'] = true;
    }
  });

  Future<void> _continue() async {
    final saved = await Navigator.of(context).push<Json>(
      MaterialPageRoute(
        builder: (_) => RoomEditorScreen(
          data: widget.data,
          plan: widget.plan,
          found: [
            for (final t in _kept)
              if (t['number'] != null) t,
          ],
          marks: ((_import!['result'] as Json)['landmarks'] as List).cast<Json>(),
          walls: _withWalls ? _walls : null,
        ),
      ),
    );
    if (saved == null || !mounted) return;
    try {
      await SessionScope.api(context).delete('/api/tables/plan-import');
    } catch (_) {
      // Le plan est enregistré : la photo sera effacée au prochain envoi
    }
    if (mounted) Navigator.pop(context, saved);
  }

  Future<void> _ask(Json t, String field, String title, int max) async {
    final c = TextEditingController(text: '${t[field] ?? ''}');
    final v = await showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: c,
          autofocus: true,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter('$max'.length)],
          onSubmitted: (v) => Navigator.pop(context, int.tryParse(v)),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Annuler'))),
          FilledButton(onPressed: () => Navigator.pop(context, int.tryParse(c.text)), child: Text(tr('Valider'))),
        ],
      ),
    );
    if (v != null && v > 0 && v <= max && mounted) setState(() => t[field] = v);
  }

  @override
  Widget build(BuildContext context) {
    final status = _import?['status'];
    return Scaffold(
      appBar: PageBar(title: Text(tr('Importer un plan'))),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : status == 'ready' && _found.isNotEmpty
          ? _verify()
          : ScreenList(children: const ['pending', 'reading'].contains(status) ? _reading() : _choose(status == 'failed' ? _import!['error'] as String? : null)),
    );
  }

  List<Widget> _choose(String? error) => [
    if (error != null) ...[
      Notice(switch (error) {
        'unreadable' => tr('Aucune table reconnue sur cette image. Photographiez le plan bien à plat, en entier, avec de la lumière.'),
        'limit' => tr('La limite de lecture est atteinte. Placez vos tables à la main.'),
        'file' => tr('Ce fichier ne s\'ouvre pas. Essayez une photo ou un autre PDF.'),
        _ => tr('La lecture n\'a pas marché. Réessayez dans un moment, ou placez vos tables à la main.'),
      }, tone: Tone.warn),
      const SizedBox(height: Space.m),
    ],
    Text(tr('Le plan de votre salle'), style: TypeScale.h2),
    Text(tr('Un dessin à la main, un plan imprimé ou un PDF. Les tables sont repérées, vous vérifiez, puis vous enregistrez.'), style: TypeScale.body),
    const SizedBox(height: Space.m),
    FilledButton.icon(onPressed: _busy ? null : () => _photo(ImageSource.camera), icon: const Icon(Symbols.photo_camera_rounded), label: Text(tr('Photographier le plan'))),
    const SizedBox(height: Space.xs),
    OutlinedButton.icon(onPressed: _busy ? null : _file, icon: const Icon(Symbols.upload_file_rounded), label: Text(tr('Choisir une image ou un PDF'))),
    const SizedBox(height: Space.m),
    Text(tr('Seule l\'image est envoyée pour être lue. Elle est effacée après. Vos tables, QR codes et réservations ne changent pas.'), style: TypeScale.small),
    Text(tr('Il reste {0} lecture(s) ce mois-ci.', [widget.data['readingsLeft'] ?? 0]), style: TypeScale.small),
  ];

  List<Widget> _reading() => [
    const SizedBox(height: Space.xl),
    const Center(child: CircularProgressIndicator()),
    const SizedBox(height: Space.m),
    Text(tr('Lecture du plan…'), textAlign: TextAlign.center, style: TypeScale.h2),
    Text(tr('Vous pouvez quitter cette page et revenir : la lecture continue.'), textAlign: TextAlign.center, style: TypeScale.small),
    const SizedBox(height: Space.m),
    Center(
      child: TextButton(onPressed: _drop, child: Text(tr('Abandonner'))),
    ),
  ];

  Widget _verify() {
    final check = _toCheck, twice = _twice;
    final chosen = _found.where((t) => t['key'] == _selected).firstOrNull;
    final known = _kept.where((t) => _existing.contains(t['number'])).length;
    final unnumbered = _kept.where((t) => t['number'] == null).length;
    final ready = _kept.length - unnumbered;
    return ScreenList(
      children: [
        Text(tr('{0} tables trouvées', [_kept.length]), style: TypeScale.h2),
        Text(check.isEmpty ? tr('Comparez avec votre plan, puis continuez.') : tr('{0} à vérifier : touchez les tables jaunes.', [check.length]), style: TypeScale.body),
        const SizedBox(height: Space.s),
        if (_found.any((t) => t['printed'] != null)) ...[
          Text(tr('Les numéros écrits sur le plan sont :'), style: TypeScale.small),
          const SizedBox(height: Space.xxs),
          Wrap(
            spacing: Space.xs,
            runSpacing: Space.xs,
            children: [
              ChoiceChip(label: Text(tr('des numéros de table')), selected: _mean != 'seats', onSelected: (_) => _setMean('table')),
              ChoiceChip(label: Text(tr('des nombres de places')), selected: _mean == 'seats', onSelected: (_) => _setMean('seats')),
            ],
          ),
          const SizedBox(height: Space.s),
        ],
        if (_image != null)
          _Photo(image: _image!, outline: _withWalls ? ((_import!['result'] as Json)['outline'] as List?)?.cast<List>() : null, found: _found, twice: twice, selected: _selected, onTap: (t) => setState(() => _selected = t['key'] as int))
        else
          RoomPlan(
            tables: [
              for (final t in _kept) {...t, 'number': t['number'] ?? '?'},
            ],
            landmarks: ((_import!['result'] as Json)['landmarks'] as List).cast<Json>(),
            walls: _withWalls ? RoomWalls.read(_walls) : null,
            tint: (t) => roomTint(t['ok'] == true && !twice.contains(t['number']) ? RoomState.free : RoomState.pending),
            selected: _selected,
            onTap: (t) => setState(() => _selected = t['key'] as int),
          ),
        if (_walls != null)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _withWalls,
            onChanged: (v) => setState(() => _withWalls = v),
            title: Text(tr('Garder les murs trouvés')),
            subtitle: Text(tr('Le trait bleu. Vous pourrez encore les corriger.')),
          ),
        const SizedBox(height: Space.s),
        if (chosen != null)
          _card(chosen, twice)
        else if (check.isNotEmpty)
          OutlinedButton(onPressed: () => setState(() => _selected = check.first['key'] as int), child: Text(tr('Voir la première à vérifier'))),
        if (unnumbered > 1)
          TextButton.icon(onPressed: _number, icon: const Icon(Symbols.format_list_numbered_rounded, size: 20), label: Text(tr('Numéroter les {0} tables sans numéro', [unnumbered]))),
        const SizedBox(height: Space.s),
        if (twice.isNotEmpty) Notice(tr('Le numéro {0} est sur deux tables : changez-en un.', [twice.first]), tone: Tone.danger),
        Text(
          [
            if (known > 0) tr('{0} tables existent déjà : elles gardent leur QR code et leurs réservations.', [known]),
            if (ready - known > 0) tr('{0} seront ajoutées.', [ready - known]),
            if (unnumbered > 0) tr('{0} sans numéro : elles seront laissées de côté.', [unnumbered]),
          ].join(' '),
          style: TypeScale.small,
        ),
        const SizedBox(height: Space.s),
        FilledButton(onPressed: ready == 0 || twice.isNotEmpty ? null : _continue, child: Text(tr('Continuer sur le plan'))),
        const SizedBox(height: Space.xs),
        TextButton(onPressed: _drop, child: Text(tr('Abandonner et effacer l\'image'))),
      ],
    );
  }

  Widget _card(Json t, Set<int> twice) {
    final out = t['out'] == true;
    final why = twice.contains(t['number'])
        ? tr('Ce numéro est déjà pris par une autre table du plan.')
        : t['ok'] == true || out
        ? null
        : switch (t['doubt']) {
            'duplicate' => tr('Le numéro {0} est écrit deux fois sur le plan. Quel est le bon ?', [t['printed']]),
            'unsure' => tr('Lecture incertaine : est-ce bien une table ?'),
            _ => t['label'] == null ? tr('Pas de numéro lisible.') : tr('Écrit sur le plan : « {0} ».', [t['label']]),
          };
    return Surface(
      framed: true,
      padding: const EdgeInsets.all(Space.s),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            out
                ? tr('Écartée')
                : t['number'] == null
                ? tr('Table sans numéro')
                : tr('Table {0}', [t['number']]),
            style: AppText.h2,
          ),
          if (why != null) Text(why, style: TypeScale.small.copyWith(color: AppColors.warn)),
          const SizedBox(height: Space.xs),
          Wrap(
            spacing: Space.xs,
            runSpacing: Space.xs,
            children: [
              if (out)
                OutlinedButton(onPressed: () => setState(() => t['out'] = false), child: Text(tr('Remettre')))
              else ...[
                OutlinedButton(onPressed: () => _ask(t, 'number', tr('Numéro de la table'), 999), child: Text(t['number'] == null ? tr('Donner un numéro') : tr('Changer le numéro'))),
                OutlinedButton(onPressed: () => _ask(t, 'seats', tr('Nombre de places'), 99), child: Text(t['seats'] == null ? tr('Places') : tr('{0} places', [t['seats']]))),
                if (t['ok'] != true && t['number'] != null && !twice.contains(t['number']))
                  FilledButton(
                    onPressed: () => setState(() {
                      t['ok'] = true;
                      _selected = _toCheck.firstOrNull?['key'] as int?;
                    }),
                    child: Text(tr('C\'est bon')),
                  ),
                TextButton(
                  onPressed: () => setState(() {
                    t['out'] = true;
                    _selected = _toCheck.firstOrNull?['key'] as int?;
                  }),
                  style: TextButton.styleFrom(foregroundColor: AppColors.danger),
                  child: Text(tr('Ce n\'est pas une table')),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

/// La photo envoyée, chaque table trouvée entourée : vert si elle est sûre, jaune si elle est à vérifier.
class _Photo extends StatelessWidget {
  const _Photo({required this.image, required this.outline, required this.found, required this.twice, required this.selected, required this.onTap});

  final Uint8List image;

  /// Angles des murs trouvés, de 0 à 1
  final List<List>? outline;
  final List<Json> found;
  final Set<int> twice;
  final int? selected;
  final ValueChanged<Json> onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    return ClipRRect(
      borderRadius: BorderRadius.circular(Radii.field),
      child: InteractiveViewer(
        maxScale: 6,
        child: Stack(
          children: [
            Image.memory(image, width: double.infinity, fit: BoxFit.fitWidth, gaplessPlayback: true),
            Positioned.fill(
              child: LayoutBuilder(
                builder: (context, box) => Stack(
                  children: [
                    if (outline != null) Positioned.fill(child: CustomPaint(painter: _Outline(outline!))),
                    for (final t in found)
                      () {
                        final b = (t['box'] as List).cast<num>();
                        final (w, h) = ((b[2] * box.maxWidth).clamp(26, 400).toDouble(), (b[3] * box.maxHeight).clamp(26, 400).toDouble());
                        final sure = t['ok'] == true && !twice.contains(t['number']), out = t['out'] == true;
                        final color = out ? p.inkMuted : (sure ? p.success : p.warning);
                        return Positioned(
                          left: b[0] * box.maxWidth - w / 2,
                          top: b[1] * box.maxHeight - h / 2,
                          width: w,
                          height: h,
                          child: Semantics(
                            button: true,
                            excludeSemantics: true,
                            label: [
                              t['number'] == null ? tr('Table sans numéro') : tr('Table {0}', [t['number']]),
                              if (out) tr('Écartée') else if (!sure) tr('à vérifier'),
                            ].join(', '),
                            onTap: () => onTap(t),
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () => onTap(t),
                              child: Container(
                                alignment: Alignment.topLeft,
                                decoration: BoxDecoration(
                                  color: color.withValues(alpha: out ? .35 : .12),
                                  borderRadius: BorderRadius.circular(5),
                                  border: Border.all(color: t['key'] == selected ? p.primary : color, width: t['key'] == selected ? 4 : 2.5),
                                ),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 3),
                                  color: color,
                                  child: Text(
                                    out ? '×' : '${t['number'] ?? '?'}',
                                    maxLines: 1,
                                    softWrap: false,
                                    overflow: TextOverflow.visible,
                                    style: TypeScale.plex(11, weight: FontWeight.w600).copyWith(color: Colors.white, height: 1.15),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      }(),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Le tour de la salle suivi sur la photo.
class _Outline extends CustomPainter {
  _Outline(this.corners);

  final List<List> corners;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawPath(
    Path()..addPolygon([for (final c in corners) Offset((c[0] as num) * size.width, (c[1] as num) * size.height)], true),
    Paint()
      ..color = const Color(0xCC2F55B8)
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 4,
  );

  @override
  bool shouldRepaint(_Outline old) => old.corners != corners;
}
