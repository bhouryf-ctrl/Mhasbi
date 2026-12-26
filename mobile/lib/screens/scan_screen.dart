import 'package:material_ui/material_ui.dart';

import 'invoice_scan_screen.dart';
import 'ticket_screen.dart';

enum DocKind { invoice, closure }

/// Photographier un document : la facture d'un fournisseur ou le ticket de caisse, chacun sur sa page.
class ScanScreen extends StatelessWidget {
  const ScanScreen({super.key, this.initialKind = DocKind.invoice, this.order});

  final DocKind initialKind;

  /// Livraison d'une commande : sa facture lui sera rattachée
  final DeliveredOrder? order;

  @override
  Widget build(BuildContext context) => initialKind == DocKind.closure ? const TicketScreen() : InvoiceScanScreen(order: order);
}
