import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../widgets/transaction_history_list.dart';

class TransactionHistoryScreen extends StatefulWidget {
  final List<Map<String, dynamic>> transactions;
  final List<Map<String, dynamic>> categories;
  final List<Map<String, dynamic>> accounts;
  final Map<int, String> accountCurrencies;
  final void Function(Map<String, dynamic>)? onTransactionTap;

  const TransactionHistoryScreen({
    super.key,
    required this.transactions,
    required this.categories,
    required this.accounts,
    required this.accountCurrencies,
    this.onTransactionTap,
  });

  @override
  State<TransactionHistoryScreen> createState() =>
      _TransactionHistoryScreenState();
}

class _TransactionHistoryScreenState extends State<TransactionHistoryScreen> {
  static const _pageSize = 30;
  final _searchController = TextEditingController();
  int _visibleCount = _pageSize;
  String _type = '';
  int? _accountId;
  int? _categoryId;
  DateTime? _from;
  DateTime? _to;

  bool get _hasActiveFilters =>
      _searchController.text.trim().isNotEmpty ||
      _type.isNotEmpty ||
      _accountId != null ||
      _categoryId != null ||
      _from != null ||
      _to != null;

  String? _accountName(int? accountId) {
    if (accountId == null) return null;
    for (final account in widget.accounts) {
      if ((account['id'] as num?)?.toInt() == accountId) {
        return account['name'] as String?;
      }
    }
    return null;
  }

  String? _categoryName(int? categoryId) {
    if (categoryId == null) return null;
    for (final category in widget.categories) {
      if ((category['id'] as num?)?.toInt() == categoryId) {
        return category['name'] as String?;
      }
    }
    return null;
  }

  List<Map<String, dynamic>> get _filteredTransactions {
    final query = _searchController.text.trim().toLowerCase();
    final categoryName = _categoryName(_categoryId);
    return widget.transactions.where((transaction) {
      final date = DateTime.tryParse(transaction['date'] as String? ?? '');
      final accountId = (transaction['accountId'] as num?)?.toInt();
      final transactionCategoryId = (transaction['categoryId'] as num?)
          ?.toInt();
      final matchesQuery =
          query.isEmpty ||
          [
            transaction['description'],
            transaction['storeName'],
            transaction['category'],
            transaction['transactionMethod'],
            _accountName(accountId),
          ].whereType<String>().any(
            (value) => value.toLowerCase().contains(query),
          );
      final isCardPayment =
          transaction['transactionMethod'] == 'Pago de tarjeta' ||
          transaction['category'] == 'Pago de tarjeta' ||
          transaction['category'] == 'Abono de tarjeta';
      final isTransfer =
          !isCardPayment &&
          (transaction['transferId'] != null ||
              transaction['type'] == 'TRANSFER');
      final matchesType = switch (_type) {
        '' => true,
        'CARD_PAYMENT' => isCardPayment,
        'TRANSFER' => isTransfer,
        'EXPENSE' => !isTransfer && transaction['type'] == 'EXPENSE',
        'INCOME' => !isTransfer && transaction['type'] == 'INCOME',
        _ => transaction['type'] == _type,
      };
      final matchesAccount = _accountId == null || accountId == _accountId;
      final matchesCategory =
          _categoryId == null ||
          transactionCategoryId == _categoryId ||
          (transactionCategoryId == null &&
              transaction['category'] == categoryName);
      final matchesFrom =
          _from == null || (date != null && !date.isBefore(_from!));
      final matchesTo =
          _to == null ||
          (date != null &&
              !date.isAfter(
                DateTime(_to!.year, _to!.month, _to!.day, 23, 59, 59, 999),
              ));
      return matchesQuery &&
          matchesType &&
          matchesAccount &&
          matchesCategory &&
          matchesFrom &&
          matchesTo;
    }).toList();
  }

  Future<void> _showFilters() async {
    var type = _type;
    var accountId = _accountId;
    var categoryId = _categoryId;
    var from = _from;
    var to = _to;

    final filters = await showModalBottomSheet<_TransactionFilters>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) => Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            0,
            20,
            MediaQuery.of(sheetContext).viewInsets.bottom + 16,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Filtrar movimientos',
                  style: Theme.of(
                    sheetContext,
                  ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 16),
                DropdownButtonFormField<String>(
                  initialValue: type,
                  decoration: const InputDecoration(labelText: 'Tipo'),
                  items: const [
                    DropdownMenuItem(value: '', child: Text('Todos')),
                    DropdownMenuItem(value: 'EXPENSE', child: Text('Gastos')),
                    DropdownMenuItem(value: 'INCOME', child: Text('Ingresos')),
                    DropdownMenuItem(
                      value: 'TRANSFER',
                      child: Text('Transferencias'),
                    ),
                    DropdownMenuItem(
                      value: 'CARD_PAYMENT',
                      child: Text('Pagos de tarjeta'),
                    ),
                    DropdownMenuItem(
                      value: 'REIMBURSEMENT',
                      child: Text('Reembolsos'),
                    ),
                  ],
                  onChanged: (value) => setSheetState(() => type = value ?? ''),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<int?>(
                  initialValue: accountId,
                  decoration: const InputDecoration(labelText: 'Cuenta'),
                  items: [
                    const DropdownMenuItem<int?>(
                      value: null,
                      child: Text('Todas las cuentas'),
                    ),
                    ...widget.accounts.map(
                      (account) => DropdownMenuItem<int?>(
                        value: (account['id'] as num).toInt(),
                        child: Text(account['name'] as String? ?? 'Cuenta'),
                      ),
                    ),
                  ],
                  onChanged: (value) => setSheetState(() => accountId = value),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<int?>(
                  initialValue: categoryId,
                  decoration: const InputDecoration(labelText: 'Categoría'),
                  items: [
                    const DropdownMenuItem<int?>(
                      value: null,
                      child: Text('Todas las categorías'),
                    ),
                    ...widget.categories.map(
                      (category) => DropdownMenuItem<int?>(
                        value: (category['id'] as num).toInt(),
                        child: Text(category['name'] as String? ?? 'Categoría'),
                      ),
                    ),
                  ],
                  onChanged: (value) => setSheetState(() => categoryId = value),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () async {
                        final picked = await showDatePicker(
                          context: sheetContext,
                          firstDate: DateTime(1900),
                          lastDate: DateTime(2100),
                          initialDate: from ?? to ?? DateTime.now(),
                        );
                        if (picked != null) {
                          setSheetState(() => from = picked);
                        }
                      },
                      icon: const Icon(Icons.event_outlined),
                      label: Text(
                        from == null
                            ? 'Desde'
                            : DateFormat('dd/MM/yyyy').format(from!),
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: () async {
                        final picked = await showDatePicker(
                          context: sheetContext,
                          firstDate: DateTime(1900),
                          lastDate: DateTime(2100),
                          initialDate: to ?? from ?? DateTime.now(),
                        );
                        if (picked != null) {
                          setSheetState(() => to = picked);
                        }
                      },
                      icon: const Icon(Icons.event_outlined),
                      label: Text(
                        to == null
                            ? 'Hasta'
                            : DateFormat('dd/MM/yyyy').format(to!),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    TextButton(
                      onPressed: () => setSheetState(() {
                        type = '';
                        accountId = null;
                        categoryId = null;
                        from = null;
                        to = null;
                      }),
                      child: const Text('Limpiar'),
                    ),
                    const Spacer(),
                    FilledButton(
                      onPressed: () => Navigator.pop(
                        sheetContext,
                        _TransactionFilters(
                          type: type,
                          accountId: accountId,
                          categoryId: categoryId,
                          from: from,
                          to: to,
                        ),
                      ),
                      child: const Text('Aplicar filtros'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );

    if (filters == null || !mounted) return;
    setState(() {
      _type = filters.type;
      _accountId = filters.accountId;
      _categoryId = filters.categoryId;
      _from = filters.from;
      _to = filters.to;
      _visibleCount = _pageSize;
    });
  }

  void _clearFilters() {
    setState(() {
      _searchController.clear();
      _type = '';
      _accountId = null;
      _categoryId = null;
      _from = null;
      _to = null;
      _visibleCount = _pageSize;
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final filteredTransactions = _filteredTransactions;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Todos los movimientos'),
        actions: [
          Badge(
            isLabelVisible: _hasActiveFilters,
            child: IconButton(
              tooltip: 'Filtrar movimientos',
              onPressed: _showFilters,
              icon: const Icon(Icons.tune),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Column(
              children: [
                TextField(
                  controller: _searchController,
                  onChanged: (_) => setState(() => _visibleCount = _pageSize),
                  decoration: InputDecoration(
                    hintText: 'Buscar movimientos',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: _searchController.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Limpiar búsqueda',
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _visibleCount = _pageSize);
                            },
                            icon: const Icon(Icons.close),
                          ),
                  ),
                ),
                if (_hasActiveFilters)
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: _clearFilters,
                      child: const Text('Limpiar filtros'),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: filteredTransactions.isEmpty
                ? Center(
                    child: Text(
                      widget.transactions.isEmpty
                          ? 'Todavía no hay movimientos.'
                          : 'No hay movimientos con estos filtros.',
                    ),
                  )
                : TransactionHistoryList(
                    transactions: filteredTransactions,
                    categories: widget.categories,
                    accountCurrencies: widget.accountCurrencies,
                    transactionLimit: _visibleCount,
                    onLoadMore: () =>
                        setState(() => _visibleCount += _pageSize),
                    scrollable: true,
                    physics: const AlwaysScrollableScrollPhysics(),
                    onTransactionTap: widget.onTransactionTap,
                  ),
          ),
        ],
      ),
    );
  }
}

class _TransactionFilters {
  final String type;
  final int? accountId;
  final int? categoryId;
  final DateTime? from;
  final DateTime? to;

  const _TransactionFilters({
    required this.type,
    required this.accountId,
    required this.categoryId,
    required this.from,
    required this.to,
  });
}
