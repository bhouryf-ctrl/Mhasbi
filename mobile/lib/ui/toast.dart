import 'dart:async';

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../core/i18n.dart';
import 'band.dart';
import 'tokens.dart';

/// Message court posé sous le bandeau : ce qui vient d'être fait, avec « Annuler » pendant six secondes quand c'est possible.
abstract final class Toast {
  static OverlayEntry? _entry;

  static void close() {
    final entry = _entry;
    _entry = null;
    entry?.remove();
  }

  static void show(BuildContext context, String message, {VoidCallback? onUndo, String? action, bool error = false}) {
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;
    close();
    final direction = Directionality.of(context);
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => Directionality(
        textDirection: direction,
        child: _ToastCard(
          message: message,
          error: error,
          action: onUndo == null ? null : (action ?? tr('Annuler')),
          onAction: onUndo,
          onClose: () {
            if (_entry == entry) close();
          },
        ),
      ),
    );
    _entry = entry;
    overlay.insert(entry);
  }
}

class _ToastCard extends StatefulWidget {
  const _ToastCard({required this.message, required this.error, required this.action, required this.onAction, required this.onClose});

  final String message;
  final bool error;
  final String? action;
  final VoidCallback? onAction;
  final VoidCallback onClose;

  @override
  State<_ToastCard> createState() => _ToastCardState();
}

class _ToastCardState extends State<_ToastCard> {
  Timer? _timer;
  double? _top;

  @override
  void initState() {
    super.initState();
    _timer = Timer(Duration(milliseconds: widget.action != null || widget.error ? 6500 : 3500), widget.onClose);
    // La page peut changer juste après le geste : la place se calcule une fois le bandeau dessiné
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _top = PageBand.bottomOf(context));
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.current;
    final wide = MediaQuery.sizeOf(context).width >= Breakpoints.desktop;
    final top = (_top ?? PageBand.bottomOf(context)) + Space.xs;
    return PositionedDirectional(
      top: top,
      start: wide ? 260 : Space.s,
      end: Space.s,
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560, minHeight: 52),
          child: Semantics(
            liveRegion: true,
            container: true,
            child: Material(
              color: widget.error ? p.danger : (p.isDark ? const Color(0xFF2C313D) : p.ink),
              elevation: 6,
              shadowColor: const Color(0x40141B2D),
              borderRadius: BorderRadius.circular(Radii.card),
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(14, 8, 8, 8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(widget.error ? Symbols.error_rounded : Symbols.check_circle_rounded, size: 22, color: Colors.white),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Text(widget.message, style: TypeScale.plex(16).copyWith(color: Colors.white)),
                    ),
                    if (widget.action != null)
                      TextButton(
                        style: TextButton.styleFrom(
                          foregroundColor: const Color(0xFFF3C65B),
                          textStyle: TypeScale.plex(16, weight: FontWeight.w600).copyWith(color: null),
                        ),
                        onPressed: () {
                          widget.onClose();
                          widget.onAction?.call();
                        },
                        child: Text(widget.action!),
                      )
                    else
                      const SizedBox(width: Space.xs, height: 36),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
