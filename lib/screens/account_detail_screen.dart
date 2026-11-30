import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../theme/app_theme.dart';
import '../services/account_statement_pdf_service.dart';

class AccountDetailScreen extends StatefulWidget {
  final Map<String, dynamic> account;
  final List<Map<String, dynamic>> transactions;
  final List<Map<String, dynamic>> categories;
  final void Function(Map<String, dynamic>)? onTransactionTap;

  const AccountDetailScreen({
    super.key,
    required this.account,
    required this.transactions,
    required this.categories,
    this.onTransactionTap,
  });

  @override
  State<AccountDetailScreen> createState() => _AccountDetailScreenState();
}

class _AccountDetailScreenState extends State<AccountDetailScreen> {
  final _searchController = TextEditingController();
  String? _category;
  DateTime? _from;
  DateTime? _to;

  String _format(num amount) {
    final currency = widget.account['currency'] as String? ?? 'PEN';
    final symbol = currency == 'PEN' ? 'S/' : currency == 'EUR' ? '€' : '\$';
    return '$symbol ${NumberFormat("#,##0.00", "es_PE").format(amount)}';
  }

  List<Map<String, dynamic>> get _filtered {
    final query = _searchController.text.trim().toLowerCase();
    return widget.transactions.where((tx) {
      final date = DateTime.tryParse(tx['date'] as String? ?? '');
      final matchesQuery = query.isEmpty || [
        tx['description'], tx['storeName'], tx['category'], tx['transactionMethod'],
      ].whereType<String>().any((value) => value.toLowerCase().contains(query));
      final matchesCategory = _category == null || tx['category'] == _category;
      final matchesFrom = _from == null || (date != null && !date.isBefore(_from!));
      final matchesTo = _to == null || (date != null && !date.isAfter(DateTime(_to!.year, _to!.month, _to!.day, 23, 59, 59)));
      return matchesQuery && matchesCategory && matchesFrom && matchesTo;
    }).toList();
  }

  Future<void> _pickDate({required bool from}) async {
    final picked = await showDatePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
      initialDate: from ? (_from ?? DateTime.now()) : (_to ?? DateTime.now()),
    );
    if (picked == null) return;
    setState(() {
      if (from) {
        _from = picked;
      } else {
        _to = picked;
      }
    });
  }

  Future<void> _exportPdf() async {
    try {
      await AccountStatementPdfService.shareAccountStatement(
        account: widget.account,
        transactions: _filtered,
        from: _from,
        to: _to,
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('No se pudo generar el PDF: $error')));
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final monthPrefix = '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}';
    final monthly = widget.transactions.where((tx) => (tx['date'] as String? ?? '').startsWith(monthPrefix));
    final income = monthly.where((tx) => tx['type'] == 'INCOME').fold<double>(0, (sum, tx) => sum + (tx['amount'] as num).toDouble());
    final expense = monthly.where((tx) => tx['type'] == 'EXPENSE').fold<double>(0, (sum, tx) => sum + (tx['amount'] as num).toDouble());
    final categoryNames = widget.categories.map((c) => c['name'] as String).toSet().toList()..sort();
    final transactions = _filtered;

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.account['name'] as String? ?? 'Cuenta'),
        actions: [
          IconButton(
            tooltip: 'Exportar estado de cuenta',
            onPressed: _exportPdf,
            icon: const Icon(Icons.picture_as_pdf_outlined),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Estado actual', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
                const SizedBox(height: 4),
                Text(_format(widget.account['balance'] as num? ?? 0), style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
                const SizedBox(height: 14),
                Row(children: [
                  Expanded(child: _metric('Ingresos del mes', income, AppColors.pastelMint)),
                  Expanded(child: _metric('Consumos del mes', expense, AppColors.pastelCoral)),
                ]),
              ]),
            ),
          ),
          const SizedBox(height: 16),
          Text('Movimientos de la cuenta', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          TextField(
            controller: _searchController,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(labelText: 'Buscar por tienda, nota o medio', prefixIcon: Icon(Icons.search)),
          ),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            initialValue: _category,
            decoration: const InputDecoration(labelText: 'Categoría'),
            items: [const DropdownMenuItem<String>(value: null, child: Text('Todas las categorías')), ...categoryNames.map((name) => DropdownMenuItem(value: name, child: Text(name)))],
            onChanged: (value) => setState(() => _category = value),
          ),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            OutlinedButton.icon(onPressed: () => _pickDate(from: true), icon: const Icon(Icons.event_outlined), label: Text(_from == null ? 'Desde' : DateFormat('dd/MM/yyyy').format(_from!))),
            OutlinedButton.icon(onPressed: () => _pickDate(from: false), icon: const Icon(Icons.event_outlined), label: Text(_to == null ? 'Hasta' : DateFormat('dd/MM/yyyy').format(_to!))),
            if (_from != null || _to != null || _category != null || _searchController.text.isNotEmpty) TextButton(onPressed: () => setState(() { _from = null; _to = null; _category = null; _searchController.clear(); }), child: const Text('Limpiar filtros')),
          ]),
          const SizedBox(height: 12),
          if (transactions.isEmpty)
            const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('No hay movimientos con estos filtros.', style: TextStyle(color: Colors.grey))))
          else
            ...transactions.map((tx) => ListTile(
              contentPadding: EdgeInsets.zero,
              onTap: widget.onTransactionTap == null ? null : () => widget.onTransactionTap!(tx),
              leading: CircleAvatar(backgroundColor: (tx['type'] == 'INCOME' ? AppColors.pastelMint : AppColors.pastelCoral).withOpacity(.15), child: Icon(tx['type'] == 'INCOME' ? Icons.arrow_downward : Icons.arrow_upward, color: tx['type'] == 'INCOME' ? AppColors.pastelMint : AppColors.pastelCoral)),
              title: Text(tx['description']?.toString().isNotEmpty == true ? tx['description'].toString() : (tx['storeName'] ?? tx['category'] ?? 'Movimiento')),
              subtitle: Text('${tx['date']} • ${tx['category'] ?? 'Sin categoría'}${tx['transactionMethod'] == null ? '' : ' • ${tx['transactionMethod']}'}'),
              trailing: Text('${tx['type'] == 'INCOME' ? '+' : '-'}${_format(tx['amount'] as num)}', style: TextStyle(fontWeight: FontWeight.bold, color: tx['type'] == 'INCOME' ? AppColors.pastelMint : AppColors.pastelCoral)),
            )),
        ],
      ),
    );
  }

  Widget _metric(String label, double value, Color color) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: const TextStyle(fontSize: 11, color: Colors.grey)),
      const SizedBox(height: 3),
      Text(_format(value), style: TextStyle(fontWeight: FontWeight.bold, color: color)),
    ]);
  }
}
