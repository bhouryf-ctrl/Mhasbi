import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/session.dart';
import '../ui/widgets.dart';
import 'documents_screen.dart';

enum DocKind { invoice, closure }

/// Photographier une facture fournisseur ou un bordereau de clôture, page par page.
class ScanScreen extends StatefulWidget {
  const ScanScreen({super.key, this.initialKind = DocKind.invoice});

  final DocKind initialKind;

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> {
  final _picker = ImagePicker();
  final _pages = <UploadPage>[];
  final _register = TextEditingController(text: '1');
  late DocKind _kind = widget.initialKind;
  String _businessDate = isoDate(DateTime.now());

  static String _mime(XFile file) {
    if (file.mimeType != null) return file.mimeType!;
    final name = file.name.toLowerCase();
    if (name.endsWith('.png')) return 'image/png';
    if (name.endsWith('.webp')) return 'image/webp';
    if (name.endsWith('.pdf')) return 'application/pdf';
    return 'image/jpeg';
  }

  Future<void> _add(ImageSource source) async {
    try {
      final files = source == ImageSource.camera
          ? [?await _picker.pickImage(source: source, imageQuality: 85, maxWidth: 2400)]
          : await _picker.pickMultiImage(imageQuality: 85, maxWidth: 2400);
      for (final f in files) {
        final page = UploadPage(f.name, await f.readAsBytes(), _mime(f));
        setState(() => _pages.add(page));
      }
    } catch (_) {
      if (mounted) showError(context, ApiException(0, ['Impossible d\'ouvrir l\'appareil photo. Vérifiez l\'autorisation dans les réglages du téléphone.']));
    }
  }

  Future<void> _send() async {
    final api = SessionScope.api(context);
    final Widget next;
    if (_kind == DocKind.invoice) {
      final result = await api.upload('/api/invoices', _pages) as Map<String, dynamic>;
      next = InvoiceScreen(invoiceId: result['id'] as int);
    } else {
      final result = await api.upload('/api/closures', _pages, {
        'register': _register.text.trim().isEmpty ? '1' : _register.text.trim(),
        'businessDate': _businessDate,
      }) as Map<String, dynamic>;
      next = ClosureScreen(closureId: result['id'] as int);
    }
    if (!mounted) return;
    setState(_pages.clear);
    Navigator.push(context, MaterialPageRoute(builder: (_) => next));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Scanner')),
        body: ScreenList(children: [
          SegmentedButton<DocKind>(
            segments: const [
              ButtonSegment(value: DocKind.invoice, icon: Icon(Icons.receipt_outlined), label: Text('Facture')),
              ButtonSegment(value: DocKind.closure, icon: Icon(Icons.point_of_sale_outlined), label: Text('Clôture de caisse')),
            ],
            selected: {_kind},
            onSelectionChanged: (s) => setState(() => _kind = s.first),
          ),
          const SizedBox(height: 12),
          Text(
            _kind == DocKind.invoice
                ? 'Photographiez chaque page de la facture, à plat et bien éclairée. Les achats entreront en stock après votre vérification.'
                : 'Photographiez le ticket Z de la caisse. Les ventes sortiront du stock selon vos recettes, après votre vérification.',
            style: const TextStyle(color: AppColors.muted),
          ),
          if (_kind == DocKind.closure) ...[
            const SizedBox(height: 16),
            Row(children: [
              SizedBox(
                width: 110,
                child: TextField(controller: _register, decoration: const InputDecoration(labelText: 'Caisse n°')),
              ),
              const SizedBox(width: 10),
              Expanded(child: DateField(label: 'Journée', value: _businessDate, onChanged: (v) => setState(() => _businessDate = v!))),
            ]),
          ],
          const SectionTitle('Pages'),
          if (_pages.isEmpty)
            Card(
              child: SizedBox(
                height: 140,
                child: Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: const [
                    Icon(Icons.photo_camera_outlined, size: 40, color: AppColors.muted),
                    SizedBox(height: 8),
                    Text('Aucune page pour l\'instant', style: TextStyle(color: AppColors.muted)),
                  ]),
                ),
              ),
            )
          else
            SizedBox(
              height: 160,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _pages.length,
                separatorBuilder: (_, _) => const SizedBox(width: 10),
                itemBuilder: (context, i) => Stack(children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: _pages[i].mimeType == 'application/pdf'
                        ? Container(width: 110, height: 160, color: AppColors.card, child: const Icon(Icons.picture_as_pdf, size: 40))
                        : Image.memory(_pages[i].bytes, width: 110, height: 160, fit: BoxFit.cover),
                  ),
                  Positioned(
                    left: 6,
                    bottom: 6,
                    child: Badge2('Page ${i + 1}'),
                  ),
                  Positioned(
                    right: 0,
                    top: 0,
                    child: IconButton.filledTonal(
                      tooltip: 'Retirer la page ${i + 1}',
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () => setState(() => _pages.removeAt(i)),
                    ),
                  ),
                ]),
              ),
            ),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                icon: const Icon(Icons.photo_camera_outlined),
                label: Text(_pages.isEmpty ? 'Photographier' : 'Page suivante'),
                onPressed: () => _add(ImageSource.camera),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                icon: const Icon(Icons.photo_library_outlined),
                label: const Text('Galerie'),
                onPressed: () => _add(ImageSource.gallery),
              ),
            ),
          ]),
          const SizedBox(height: 20),
          ActionButton(
            label: _pages.isEmpty ? 'Envoyer' : 'Envoyer ${_pages.length} page${_pages.length > 1 ? 's' : ''}',
            icon: Icons.send,
            onPressed: _pages.isEmpty ? null : _send,
          ),
        ]),
      );
}
