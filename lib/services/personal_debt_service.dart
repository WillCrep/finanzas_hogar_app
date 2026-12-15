class PersonalDebtService {
  static String normalizedName(String? name) {
    final normalized = name?.trim().toLowerCase() ?? '';
    return normalized.isEmpty ? 'tercero' : normalized;
  }

  static List<Map<String, dynamic>> groupPersonalDebts(
    List<Map<String, dynamic>> debts,
  ) {
    final groups = <String, Map<String, dynamic>>{};

    for (final debt in debts) {
      final direction = debt['direction'] as String? ?? 'TO_THIRD_PARTY';
      final currency = debt['currency'] as String? ?? 'PEN';
      final creditorName = direction == 'TO_SELF'
          ? null
          : debt['creditorName'] as String?;
      final accountId = debt['accountId'] as int?;
      final identity = direction == 'TO_SELF'
          ? 'account:${accountId ?? 'none'}'
          : 'person:${normalizedName(creditorName)}';
      final key = '$direction|$currency|$identity';

      final group = groups.putIfAbsent(key, () {
        return {
          'direction': direction,
          'currency': currency,
          'creditorName': creditorName?.trim(),
          'accountId': accountId,
          'amount': 0.0,
          'paidAmount': 0.0,
          'entries': <Map<String, dynamic>>[],
        };
      });

      final amount = (debt['amount'] as num? ?? 0).toDouble();
      final paid = (debt['paidAmount'] as num? ?? 0).toDouble();
      group['amount'] = (group['amount'] as double) + amount;
      group['paidAmount'] = (group['paidAmount'] as double) + paid;
      (group['entries'] as List<Map<String, dynamic>>).add(debt);
    }

    return groups.values.map((group) {
      final amount = group['amount'] as double;
      final paid = group['paidAmount'] as double;
      final remaining = (amount - paid).clamp(0, amount).toDouble();
      return {
        ...group,
        'remaining': remaining,
        'status': remaining <= 0.005 ? 'PAID' : 'OPEN',
        'title': _groupTitle(group),
      };
    }).toList()..sort((a, b) {
      final aStatus = a['status'] as String;
      final bStatus = b['status'] as String;
      final statusCompare = aStatus.compareTo(bStatus);
      if (statusCompare != 0) return statusCompare;
      return (b['amount'] as double).compareTo(a['amount'] as double);
    });
  }

  static List<Map<String, dynamic>> groupPersonalDebtsByPerson(
    List<Map<String, dynamic>> debts,
  ) {
    final people = <String, Map<String, dynamic>>{};
    for (final balance in groupPersonalDebts(debts)) {
      if (balance['direction'] == 'TO_SELF') continue;
      final name = balance['title'] as String;
      final key = normalizedName(name);
      final person = people.putIfAbsent(
        key,
        () => {'name': name, 'balances': <Map<String, dynamic>>[]},
      );
      (person['balances'] as List<Map<String, dynamic>>).add(balance);
    }
    return people.values.toList();
  }

  static String _groupTitle(Map<String, dynamic> group) {
    final direction = group['direction'] as String;
    if (direction == 'TO_SELF') return 'Mi cuenta';
    final name = (group['creditorName'] as String?)?.trim();
    return name == null || name.isEmpty ? 'Tercero' : name;
  }
}
