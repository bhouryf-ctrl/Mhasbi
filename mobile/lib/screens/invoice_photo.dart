import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/i18n.dart';
import '../ui/document_widgets.dart';
import '../ui/pieces.dart';
import '../ui/widgets.dart';

/// Photos d'une facture : une page à la fois, à agrandir et à déplacer. Petite bande pendant la saisie à la main.
class InvoicePhoto extends StatefulWidget {
  const InvoicePhoto({super.key, required this.path, required this.count, this.height, this.strip = false});

  /// « /api/invoices/12 »
  final String path;
  final int count;
  final double? height;
  final bool strip;

  @override
  State<InvoicePhoto> createState() => _InvoicePhotoState();
}

class _InvoicePhotoState extends State<InvoicePhoto> {
  final _view = TransformationController();
  int _page = 1;
  bool _zoom = false;

  @override
  void dispose() {
    _view.dispose();
    super.dispose();
  }

  void _toggle() => setState(() {
    _zoom = !_zoom;
    _view.value = _zoom ? (Matrix4.identity()..scaleByDouble(1.9, 1.9, 1, 1)) : Matrix4.identity();
  });

  void _to(int page) => setState(() {
    _page = page;
    _zoom = false;
    _view.value = Matrix4.identity();
  });

  @override
  Widget build(BuildContext context) {
    final strip = widget.strip;
    final image = PageImage(path: '${widget.path}/pages/$_page', fit: strip ? BoxFit.fitWidth : BoxFit.contain, dark: true, label: tr('Photo de la facture'));
    final box = Container(
      height: strip ? 172 : widget.height ?? 480,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: const Color(0xFF4A5061), borderRadius: BorderRadius.circular(Radii.card)),
      child: strip
          ? InteractiveViewer(
              transformationController: _view,
              constrained: false,
              maxScale: 6,
              minScale: .5,
              child: SizedBox(width: MediaQuery.sizeOf(context).width - 28, child: image),
            )
          : InteractiveViewer(
              transformationController: _view,
              maxScale: 6,
              child: SizedBox.expand(
                child: Padding(padding: const EdgeInsets.all(14), child: image),
              ),
            ),
    );
    if (strip) {
      Widget button(Widget child, String label, VoidCallback onTap) => Semantics(
        button: true,
        label: label,
        child: Material(
          color: const Color(0xD9141B2D),
          borderRadius: BorderRadius.circular(10),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Container(constraints: const BoxConstraints(minWidth: 44, minHeight: 44), padding: const EdgeInsets.symmetric(horizontal: 12), alignment: Alignment.center, child: child),
          ),
        ),
      );
      return SizedBox(
        height: 172,
        child: Stack(
          children: [
            Positioned.fill(child: box),
            PositionedDirectional(
              bottom: 6,
              end: 6,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.count > 1)
                    SizedBox(
                      height: 44,
                      child: IntrinsicWidth(
                        child: button(
                          Text(tr('Page {0}/{1}', [_page, widget.count]), style: Txt.strong.copyWith(fontSize: 14, color: Colors.white)),
                          tr('Page suivante'),
                          () => _to(_page % widget.count + 1),
                        ),
                      ),
                    ),
                  const SizedBox(width: 6),
                  SizedBox.square(
                    dimension: 44,
                    child: IconButton(
                      tooltip: _zoom ? tr('Réduire') : tr('Agrandir'),
                      onPressed: _toggle,
                      style: IconButton.styleFrom(
                        backgroundColor: const Color(0xD9141B2D),
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      icon: Icon(_zoom ? Symbols.zoom_out_rounded : Symbols.zoom_in_rounded, size: 22),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        box,
        const SizedBox(height: 10),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 10,
          runSpacing: 8,
          children: [
            if (widget.count > 1)
              widget.count <= 3
                  ? SizedBox(
                      width: 100.0 * widget.count,
                      child: Seg<int>(
                        options: [
                          for (var i = 1; i <= widget.count; i++) (i, tr('Page {0}', [i])),
                        ],
                        value: _page,
                        onPick: _to,
                      ),
                    )
                  : Choices<int>(options: [for (var i = 1; i <= widget.count; i++) (i, '$i')], value: _page, onPick: _to)
            else
              const SizedBox.shrink(),
            OutlinedButton.icon(onPressed: _toggle, icon: Icon(_zoom ? Symbols.zoom_out_rounded : Symbols.zoom_in_rounded, size: 20), label: Text(_zoom ? tr('Réduire') : tr('Agrandir'))),
          ],
        ),
      ],
    );
  }
}
