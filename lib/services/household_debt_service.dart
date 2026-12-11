class HouseholdDebtService {
  static List<Map<String, dynamic>> calculateOpenDebts({
    required List<Map<String, dynamic>> members,
    required List<Map<String, dynamic>> expenses,
    required List<Map<String, dynamic>> shares,
    required List<Map<String, dynamic>> settlements,
  }) {
    final expensesByPeriod = <String, List<Map<String, dynamic>>>{};
    final settlementsByPeriod = <String, List<Map<String, dynamic>>>{};
    final sharesByTransaction = <dynamic, List<Map<String, dynamic>>>{};

    String periodFor(Map<String, dynamic> record) {
      final date = record['date'] as String;
      if (date.length < 7) throw FormatException('Fecha inválida: $date');
      return date.substring(0, 7);
    }

    for (final expense in expenses) {
      final isHouseholdShared = expense['isHouseholdShared'];
      if (isHouseholdShared != null &&
          isHouseholdShared != true &&
          isHouseholdShared != 1) {
        continue;
      }
      (expensesByPeriod[periodFor(expense)] ??= []).add(expense);
    }
    for (final settlement in settlements) {
      (settlementsByPeriod[periodFor(settlement)] ??= []).add(settlement);
    }
    for (final share in shares) {
      (sharesByTransaction[share['transactionId']] ??= []).add(share);
    }

    final periods = {
      ...expensesByPeriod.keys,
      ...settlementsByPeriod.keys,
    }.toList()..sort();
    final outstanding = <String, Map<String, double>>{};

    void addDebt(String from, String to, double amount) {
      final debtsForMember = outstanding.putIfAbsent(from, () => {});
      debtsForMember[to] = (debtsForMember[to] ?? 0) + amount;
    }

    void applySettlement(Map<String, dynamic> settlement) {
      final from = settlement['fromMemberId'] as String;
      final to = settlement['toMemberId'] as String;
      final debtsForMember = outstanding[from];
      final current = debtsForMember?[to] ?? 0;
      if (current <= 0) return;
      debtsForMember![to] = (current - (settlement['amount'] as num))
          .clamp(0, double.infinity)
          .toDouble();
    }

    for (final period in periods) {
      final paid = <String, double>{
        for (final member in members) member['id'] as String: 0,
      };
      final owed = <String, double>{
        for (final member in members) member['id'] as String: 0,
      };

      for (final expense in expensesByPeriod[period] ?? const []) {
        final amount =
            ((expense['accountAmount'] as num?) ?? (expense['amount'] as num))
                .toDouble();
        final payer = expense['memberId'] as String?;
        if (payer != null) paid[payer] = (paid[payer] ?? 0) + amount;

        final expenseShares = sharesByTransaction[expense['id']];
        if (expenseShares == null || expenseShares.isEmpty) {
          final fallback = members.isEmpty ? 0 : amount / members.length;
          for (final member in members) {
            final id = member['id'] as String;
            owed[id] = (owed[id] ?? 0) + fallback;
          }
        } else {
          for (final share in expenseShares) {
            final id = share['memberId'] as String;
            owed[id] = (owed[id] ?? 0) + (share['amount'] as num).toDouble();
          }
        }
      }

      final balances = <String, double>{};
      for (final member in members) {
        final id = member['id'] as String;
        balances[id] = (paid[id] ?? 0) - (owed[id] ?? 0);
      }
      final creditors = balances.entries
          .where((entry) => entry.value > 0.005)
          .map((entry) => MapEntry(entry.key, entry.value))
          .toList();
      final debtors = balances.entries
          .where((entry) => entry.value < -0.005)
          .map((entry) => MapEntry(entry.key, -entry.value))
          .toList();

      var creditorIndex = 0;
      var debtorIndex = 0;
      while (creditorIndex < creditors.length && debtorIndex < debtors.length) {
        final amount =
            creditors[creditorIndex].value < debtors[debtorIndex].value
            ? creditors[creditorIndex].value
            : debtors[debtorIndex].value;
        addDebt(debtors[debtorIndex].key, creditors[creditorIndex].key, amount);
        creditors[creditorIndex] = MapEntry(
          creditors[creditorIndex].key,
          creditors[creditorIndex].value - amount,
        );
        debtors[debtorIndex] = MapEntry(
          debtors[debtorIndex].key,
          debtors[debtorIndex].value - amount,
        );
        if (creditors[creditorIndex].value <= 0.005) creditorIndex++;
        if (debtors[debtorIndex].value <= 0.005) debtorIndex++;
      }

      for (final settlement in settlementsByPeriod[period] ?? const []) {
        applySettlement(settlement);
      }
    }

    String memberName(String id) {
      for (final member in members) {
        if (member['id'] == id) return member['name'] as String;
      }
      return 'Miembro';
    }

    return [
      for (final entry in outstanding.entries)
        for (final debt in entry.value.entries)
          if (debt.value > 0.005)
            {
              'fromMemberId': entry.key,
              'toMemberId': debt.key,
              'fromName': memberName(entry.key),
              'toName': memberName(debt.key),
              'amount': debt.value,
            },
    ];
  }
}
