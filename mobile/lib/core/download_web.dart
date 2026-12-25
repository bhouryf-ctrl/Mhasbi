import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

/// Enregistre le fichier dans les téléchargements du navigateur.
bool downloadFile(Uint8List bytes, String name, String mimeType) {
  final blob = web.Blob([bytes.toJS].toJS, web.BlobPropertyBag(type: mimeType));
  final url = web.URL.createObjectURL(blob);
  final link = web.HTMLAnchorElement()
    ..href = url
    ..download = name;
  web.document.body?.append(link);
  link.click();
  link.remove();
  web.URL.revokeObjectURL(url);
  return true;
}

/// Ouvre la fenêtre d'impression du navigateur pour une page HTML (ticket), sans téléchargement.
bool printHtml(Uint8List bytes) {
  // Adresse de base : les polices du document viennent du serveur, comme celles de l'application
  final page = utf8.decode(bytes).replaceFirst('<head>', '<head><base href="${web.window.location.origin}/">');
  final blob = web.Blob([page.toJS].toJS, web.BlobPropertyBag(type: 'text/html'));
  final url = web.URL.createObjectURL(blob);
  final frame = web.HTMLIFrameElement()
    ..style.position = 'fixed'
    ..style.width = '0'
    ..style.height = '0'
    ..style.border = '0'
    ..src = url;
  frame.onload = (web.Event _) {
    // Imprimer une fois les polices chargées
    final ready = frame.contentDocument?.fonts.ready.toDart;
    (ready ?? Future<void>.value()).then<void>((_) => frame.contentWindow?.print(), onError: (_) => frame.contentWindow?.print());
    // La fenêtre d'impression est fermée : le cadre n'est plus utile
    Future<void>.delayed(const Duration(minutes: 1), () {
      frame.remove();
      web.URL.revokeObjectURL(url);
    });
  }.toJS;
  web.document.body?.append(frame);
  return true;
}
