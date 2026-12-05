import 'dart:typed_data';

/// Téléchargement direct : seulement dans le navigateur. Ailleurs, renvoie false (on partage).
bool downloadFile(Uint8List bytes, String name, String mimeType) => false;
