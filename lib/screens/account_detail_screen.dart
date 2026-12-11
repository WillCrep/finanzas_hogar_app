import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../theme/app_theme.dart';
import '../services/account_statement_pdf_service.dart';
import '../services/local_db_service.dart';
import '../services/card_payment_schedule.dart';
import '../services/payment_notification_service.dart';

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
  List<Map<String, dynamic>> _schedules = const [];

  bool get _isCreditCard => (widget.account['type'] as String? ?? '')
      .toLowerCase()
      .contains('crédito');

  @override
  void initState() {
    super.initState();
    _loadSchedules();
  }

  Future<void> _loadSchedules() async {
    if (!_isCreditCard) return;
    final accountId = widget.account['id'] as int;
    final schedules = await LocalDbService.getCardPaymentSchedules(accountId);
    if (!mounted) return;
    setState(() => _schedules = schedules);
  }

  String _format(num amount) {
    final currency = widget.account['currency'] as String? ?? 'PEN';
    return _formatCurrency(amount, currency);
  }

  String _formatCurrency(num amount, String currency) {
    final symbol = currency == 'PEN'
        ? 'S/'
        : currency == 'EUR'
        ? '€'
        : '\$';
    return '$symbol ${NumberFormat("#,##0.00", "es_PE").format(amount)}';
  }

  num _amountInAccountCurrency(Map<String, dynamic> transaction) =>
      (transaction['accountAmount'] as num?) ?? (transaction['amount'] as num);

  List<Map<String, dynamic>> get _filtered {
    final query = _searchController.text.trim().toLowerCase();
    return widget.transactions.where((tx) {
      final date = DateTime.tryParse(tx['date'] as String? ?? '');
      final matchesQuery =
          query.isEmpty ||
          [
            tx['description'],
            tx['storeName'],
            tx['category'],
            tx['transactionMethod'],
          ].whereType<String>().any(
            (value) => value.toLowerCase().contains(query),
          );
      final matchesCategory = _category == null || tx['category'] == _category;
      final matchesFrom =
          _from == null || (date != null && !date.isBefore(_from!));
      final matchesTo =
          _to == null ||
          (date != null &&
              !date.isAfter(
                DateTime(_to!.year, _to!.month, _to!.day, 23, 59, 59),
              ));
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
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo generar el PDF: $error')),
      );
    }
  }

  Future<void> _editSchedule({Map<String, dynamic>? schedule}) async {
    final now = DateTime.now();
    var statement = schedule == null
        ? CardPaymentSchedule.firstCycleOnOrAfter(
            date: now,
            statementDay:
                (widget.account['statementDay'] as num?)?.toInt() ?? now.day,
          )
        : DateTime.tryParse(schedule['statementDate'] as String? ?? '') ?? now;
    final defaultPayment = schedule == null
        ? CardPaymentSchedule.paymentDate(
            statement: statement,
            paymentDueDay:
                (widget.account['paymentDueDay'] as num?)?.toInt() ?? 7,
          )
        : DateTime.tryParse(schedule['paymentDueDate'] as String? ?? '') ?? now;
    var payment = defaultPayment;
    final minimumPaymentInitial = schedule == null
        ? null
        : schedule['minimumPaymentAmount'] as num?;
    final minimumPaymentCtrl = TextEditingController(
      text: minimumPaymentInitial == null
          ? ''
          : minimumPaymentInitial.toStringAsFixed(2),
    );

    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: Text(
            schedule == null ? 'Agregar fecha real' : 'Editar fecha real',
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Corte'),
                subtitle: Text(DateFormat('dd/MM/yyyy').format(statement)),
                onTap: () async {
                  final picked = await showDatePicker(
                    context: dialogContext,
                    firstDate: DateTime(2020),
                    lastDate: DateTime(2100),
                    initialDate: statement,
                  );
                  if (picked != null) {
                    setDialogState(() => statement = picked);
                  }
                },
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Pago límite'),
                subtitle: Text(DateFormat('dd/MM/yyyy').format(payment)),
                onTap: () async {
                  final picked = await showDatePicker(
                    context: dialogContext,
                    firstDate: DateTime(2020),
                    lastDate: DateTime(2100),
                    initialDate: payment,
                  );
                  if (picked != null) {
                    setDialogState(() => payment = picked);
                  }
                },
              ),
              TextField(
                controller: minimumPaymentCtrl,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Pago mínimo informado',
                  hintText: 'Monto real del estado de cuenta',
                  prefixIcon: Icon(Icons.payments_outlined),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Guardar'),
            ),
          ],
        ),
      ),
    );
    if (saved != true) return;

    final minimumPaymentText = minimumPaymentCtrl.text.trim().replaceAll(
      ',',
      '.',
    );
    final minimumPayment = minimumPaymentText.isEmpty
        ? null
        : double.tryParse(minimumPaymentText);
    if (minimumPayment != null && minimumPayment < 0) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('El pago mínimo no puede ser negativo.'),
          ),
        );
      }
      return;
    }

    await LocalDbService.upsertCardPaymentSchedule(
      accountId: widget.account['id'] as int,
      billingMonth: CardPaymentSchedule.billingMonth(statement),
      statementDate: statement,
      paymentDueDate: payment,
      minimumPaymentAmount: minimumPayment,
    );
    await PaymentNotificationService.requestPermission();
    await _loadSchedules();
  }

  Future<void> _deleteSchedule(Map<String, dynamic> schedule) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Eliminar fecha real'),
        content: Text(
          'Se volverá a calcular ${schedule['billingMonth']} con los días base de la tarjeta.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await LocalDbService.deleteCardPaymentSchedule(schedule['id'] as int);
    await _loadSchedules();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final monthPrefix =
        '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}';
    final monthly = widget.transactions.where(
      (tx) => (tx['date'] as String? ?? '').startsWith(monthPrefix),
    );
    final income = monthly
        .where((tx) => tx['type'] == 'INCOME')
        .fold<double>(
          0,
          (sum, tx) => sum + _amountInAccountCurrency(tx).toDouble(),
        );
    final expense = monthly
        .where((tx) => tx['type'] == 'EXPENSE')
        .fold<double>(
          0,
          (sum, tx) => sum + _amountInAccountCurrency(tx).toDouble(),
        );
    final reimbursements = monthly
        .where((tx) => tx['type'] == 'REIMBURSEMENT')
        .fold<double>(
          0,
          (sum, tx) => sum + _amountInAccountCurrency(tx).toDouble(),
        );
    final categoryNames =
        widget.categories.map((c) => c['name'] as String).toSet().toList()
          ..sort();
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
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Estado actual',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _format(widget.account['balance'] as num? ?? 0),
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: _metric(
                          'Ingresos normales',
                          income,
                          AppColors.pastelMint,
                        ),
                      ),
                      Expanded(
                        child: _metric(
                          'Consumos del mes',
                          expense,
                          AppColors.pastelCoral,
                        ),
                      ),
                      Expanded(
                        child: _metric(
                          'Reembolsos',
                          reimbursements,
                          AppColors.pastelSky,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (_isCreditCard) ...[
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Cronograma de pagos',
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Agregar fecha real',
                  onPressed: () => _editSchedule(),
                  icon: const Icon(Icons.add_circle_outline),
                ),
              ],
            ),
            if (_schedules.isEmpty)
              const Card(
                child: ListTile(
                  leading: Icon(Icons.event_repeat_outlined),
                  title: Text('Sin excepciones mensuales'),
                  subtitle: Text(
                    'Se usarán los días base de corte y pago configurados.',
                  ),
                ),
              )
            else
              ..._schedules.map((schedule) {
                final statement = DateTime.tryParse(
                  schedule['statementDate'] as String? ?? '',
                );
                final payment = schedule['paymentDueDate'] == null
                    ? null
                    : DateTime.tryParse(schedule['paymentDueDate'] as String);
                final minimumPayment = schedule['minimumPaymentAmount'] as num?;
                return Card(
                  child: ListTile(
                    leading: const Icon(Icons.calendar_month_outlined),
                    title: Text(schedule['billingMonth'] as String),
                    subtitle: Text(
                      'Corte: ${statement == null ? '-' : DateFormat('dd/MM/yyyy').format(statement)}'
                      '${payment == null ? '' : '\nPago límite: ${DateFormat('dd/MM/yyyy').format(payment)}'}'
                      '${minimumPayment == null ? '' : '\nPago mínimo: ${minimumPayment.toStringAsFixed(2)}'}',
                    ),
                    isThreeLine: payment != null,
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Editar',
                          onPressed: () => _editSchedule(schedule: schedule),
                          icon: const Icon(Icons.edit_outlined),
                        ),
                        IconButton(
                          tooltip: 'Eliminar',
                          onPressed: () => _deleteSchedule(schedule),
                          icon: const Icon(Icons.delete_outline),
                        ),
                      ],
                    ),
                  ),
                );
              }),
          ],
          const SizedBox(height: 16),
          Text(
            'Movimientos de la cuenta',
            style: Theme.of(
              context,
            ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _searchController,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'Buscar por tienda, nota o medio',
              prefixIcon: Icon(Icons.search),
            ),
          ),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            initialValue: _category,
            decoration: const InputDecoration(labelText: 'Categoría'),
            items: [
              const DropdownMenuItem<String>(
                value: null,
                child: Text('Todas las categorías'),
              ),
              ...categoryNames.map(
                (name) => DropdownMenuItem(value: name, child: Text(name)),
              ),
            ],
            onChanged: (value) => setState(() => _category = value),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: () => _pickDate(from: true),
                icon: const Icon(Icons.event_outlined),
                label: Text(
                  _from == null
                      ? 'Desde'
                      : DateFormat('dd/MM/yyyy').format(_from!),
                ),
              ),
              OutlinedButton.icon(
                onPressed: () => _pickDate(from: false),
                icon: const Icon(Icons.event_outlined),
                label: Text(
                  _to == null ? 'Hasta' : DateFormat('dd/MM/yyyy').format(_to!),
                ),
              ),
              if (_from != null ||
                  _to != null ||
                  _category != null ||
                  _searchController.text.isNotEmpty)
                TextButton(
                  onPressed: () => setState(() {
                    _from = null;
                    _to = null;
                    _category = null;
                    _searchController.clear();
                  }),
                  child: const Text('Limpiar filtros'),
                ),
            ],
          ),
          const SizedBox(height: 12),
          if (transactions.isEmpty)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(
                child: Text(
                  'No hay movimientos con estos filtros.',
                  style: TextStyle(color: Colors.grey),
                ),
              ),
            )
          else
            ...transactions.map(
              (tx) => ListTile(
                contentPadding: EdgeInsets.zero,
                onTap: widget.onTransactionTap == null
                    ? null
                    : () => widget.onTransactionTap!(tx),
                leading: CircleAvatar(
                  backgroundColor:
                      (tx['type'] == 'INCOME' || tx['type'] == 'REIMBURSEMENT'
                              ? AppColors.pastelMint
                              : AppColors.pastelCoral)
                          .withOpacity(.15),
                  child: Icon(
                    tx['type'] == 'INCOME' || tx['type'] == 'REIMBURSEMENT'
                        ? Icons.arrow_downward
                        : Icons.arrow_upward,
                    color:
                        tx['type'] == 'INCOME' || tx['type'] == 'REIMBURSEMENT'
                        ? AppColors.pastelMint
                        : AppColors.pastelCoral,
                  ),
                ),
                title: Text(
                  tx['description']?.toString().isNotEmpty == true
                      ? tx['description'].toString()
                      : (tx['storeName'] ?? tx['category'] ?? 'Movimiento'),
                ),
                subtitle: Text(
                  '${tx['date']} • ${tx['category'] ?? 'Sin categoría'}${tx['transactionMethod'] == null ? '' : ' • ${tx['transactionMethod']}'}',
                ),
                trailing: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Builder(
                      builder: (context) {
                        final isTransfer = tx['transferId'] != null;
                        final accountCurrency =
                            widget.account['currency'] as String? ?? 'PEN';
                        final displayAmount = isTransfer
                            ? _amountInAccountCurrency(tx)
                            : tx['amount'] as num;
                        final displayCurrency = isTransfer
                            ? accountCurrency
                            : tx['currency'] as String? ?? 'PEN';
                        final isIncome =
                            tx['type'] == 'INCOME' ||
                            tx['type'] == 'REIMBURSEMENT';
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              '${isIncome ? '+' : '-'}${_formatCurrency(displayAmount, displayCurrency)}',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                color: isIncome
                                    ? AppColors.pastelMint
                                    : AppColors.pastelCoral,
                              ),
                            ),
                            if (!isTransfer &&
                                (tx['currency'] as String? ?? 'PEN') !=
                                    accountCurrency)
                              Text(
                                'Cuenta: ${_format(_amountInAccountCurrency(tx))}',
                                style: const TextStyle(
                                  fontSize: 10,
                                  color: Colors.grey,
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _metric(String label, double value, Color color) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontSize: 11, color: Colors.grey)),
        const SizedBox(height: 3),
        Text(
          _format(value),
          style: TextStyle(fontWeight: FontWeight.bold, color: color),
        ),
      ],
    );
  }
}
