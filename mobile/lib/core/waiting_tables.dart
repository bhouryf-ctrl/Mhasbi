/// Tables sans internet : les commandes et les encaissements gardés sur l'appareil se voient déjà sur leur table.
library;

import 'dart:convert';
import 'dart:math';

import 'models.dart';
import 'offline.dart';

final _random = Random();

/// Référence d'un envoi : reçu deux fois, il ne compte qu'une fois.
String sendRef(String kind) => '$kind-${DateTime.now().microsecondsSinceEpoch}-${_random.nextInt(0x7fffffff).toRadixString(36)}';

/// Envois d'une même table : ils partent dans l'ordre, un nouveau attend les précédents.
String tableGroup(int table) => 'table:$table';

/// Commandes à emporter et livraisons : sans table, elles partent aussi dans l'ordre.
const awayGroup = 'away';

/// Commande ou encaissement de cette table encore sur l'appareil.
bool tableWaits(List<PendingSend> pending, int table) => pending.any((p) => p.group == tableGroup(table));

/// Commandes connues du serveur, avec ce qui attend encore sur l'appareil. Une commande qui attend porte
/// « waiting » et un id négatif ; une commande encaissée sans internet porte « paid » et « payWaiting ».
List<Json> withWaiting(List<Json> orders, List<PendingSend> pending) {
  final waits = pending.where((p) => p.group != null && p.local != null).toList();
  if (waits.isEmpty) return orders;
  final all = [for (final o in orders) Map<String, dynamic>.of(o)];
  final refs = {for (final o in all) o['clientRef']};
  for (final (i, p) in waits.indexed) {
    final local = p.local!;
    if (local['order'] case final Map order when !refs.contains(order['clientRef'])) {
      all.add({...(jsonDecode(jsonEncode(order)) as Json), 'id': -1 - i, 'waiting': true});
    }
    if (local['paid'] case final Map paid) {
      final ids = (paid['orders'] as List? ?? const []).toSet(), paidRefs = (paid['orderRefs'] as List? ?? const []).toSet();
      for (final o in all) {
        if (o['paid'] == true || !(ids.contains(o['id']) || (o['clientRef'] != null && paidRefs.contains(o['clientRef'])))) continue;
        // Comme sur le serveur : prise et réglée sans internet, elle est déjà servie ; sinon elle reste à servir si elle ne l'est pas
        o.addAll({'paid': true, 'status': 'served', if (o['waiting'] == true || paid['handed'] == true) 'servedAt': p.at.toIso8601String(), 'paymentMethod': paid['method'], 'payWaiting': true});
      }
    }
  }
  return all;
}

/// Addition d'une table calculée sur l'appareil, de la même forme que celle du serveur.
Json localBill(int table, String name, List<Json> orders) {
  final open = orders.where((o) => o['tableId'] == table && o['status'] == 'validated' && o['paid'] != true).toList();
  final lines = <String, Json>{};
  for (final o in open) {
    for (final l in (o['lines'] as List).cast<Json>()) {
      final line = lines.putIfAbsent('${l['label']}|${l['unitPrice']}|${l['detail']}', () => {'label': l['label'], 'detail': l['detail'], 'unitPrice': l['unitPrice'], 'quantity': 0, 'amount': 0});
      line['quantity'] = (line['quantity'] as int) + (l['quantity'] as int);
      line['amount'] = (line['amount'] as int) + (l['amount'] as int);
    }
  }
  int sum(int Function(Json o) of) => open.fold(0, (s, o) => s + of(o));
  final guests = sum((o) => o['guests'] as int? ?? 0);
  return {
    'tableId': table,
    'table': name,
    'orders': open,
    'lines': lines.values.toList(),
    'guests': guests == 0 ? null : guests,
    'discount': sum((o) => o['discount'] as int? ?? 0),
    'partnerBilled': sum((o) => (o['total'] as int) - (o['due'] as int? ?? o['total'] as int)),
    'total': sum((o) => o['due'] as int? ?? o['total'] as int),
    'local': true,
  };
}

/// Ce que règle un paiement : les commandes vues à l'écran, par leur numéro ou, si elles attendent encore, leur référence.
Json paidOrders(Json bill) {
  final orders = (bill['orders'] as List? ?? const []).cast<Json>();
  return {
    'orders': [
      for (final o in orders)
        if (o['waiting'] != true) o['id'],
    ],
    'orderRefs': [
      for (final o in orders)
        if (o['waiting'] == true) o['clientRef'],
    ],
  };
}
