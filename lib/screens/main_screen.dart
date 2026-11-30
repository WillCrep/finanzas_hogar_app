import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:file_picker/file_picker.dart';
import 'package:intl/intl.dart';
import '../services/api_service.dart';
import '../services/local_db_service.dart';
import '../services/financial_summary_service.dart';
import '../services/automatic_payment_schedule.dart';
import '../services/payment_notification_service.dart';
import '../services/attachment_service.dart';
import 'dart:io';
import '../theme/app_theme.dart';
import '../widgets/animated_bank_card.dart';
import '../widgets/animated_kpi_card.dart';
import '../widgets/animated_transaction_tile.dart';
import 'location_picker_screen.dart';
import 'account_detail_screen.dart';

class MainScreen extends StatefulWidget {
  final String? quickAction;
  final VoidCallback onLogout;
  final VoidCallback onToggleTheme;
  final bool isDarkMode;

  const MainScreen({
    super.key,
    this.quickAction,
    required this.onLogout,
    required this.onToggleTheme,
    required this.isDarkMode,
  });

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  int currentIndex = 0;
  int planningSection = 0;
  bool isLoading = true;

  // Datos globales
  Map<String, dynamic>? initialData;
  List<dynamic> accounts = [];
  List<dynamic> categories = [];
  List<dynamic> accountTypes = [];
  List<dynamic> transactions = [];
  List<dynamic> allTransactions = [];
  List<dynamic> assets = [];
  List<dynamic> subscriptions = [];
  List<dynamic> savingsGoals = [];
  List<Map<String, dynamic>> personalDebts = [];
  Map<String, dynamic>? settlement;
  Map<String, dynamic>? localHouseholdProfile;

  // Controladores de búsqueda y filtros locales
  final TextEditingController _searchCtrl = TextEditingController();

  String currentScope = 'ALL';
  String currentType = '';
  int? filterAccountId;
  int? filterCategoryId;
  bool showAllDashboardTransactions = false;

  @override
  void initState() {
    super.initState();
    PaymentNotificationService.onNotificationTap = _handlePaymentNotification;
    loadLocalData().then((_) {
      if (!mounted || widget.quickAction == null) return;
      WidgetsBinding.instance.addPostFrameCallback((_) => _applyQuickAction(widget.quickAction!));
    });
  }

  Future<void> _handlePaymentNotification(String? payload) async {
    await loadLocalData();
    if (!mounted || payload == null || !payload.startsWith('fixed-payment:')) return;
    final id = int.tryParse(payload.substring('fixed-payment:'.length));
    if (id == null) return;
    final subscription = subscriptions.cast<Map<String, dynamic>?>().firstWhere(
      (item) => item?['id'] == id,
      orElse: () => null,
    );
    if (subscription == null) return;
    _showTxDialog(prefilledData: {
      'transactionType': 'EXPENSE',
      'accountId': subscription['accountId'],
      'categoryId': subscription['categoryId'],
      'amount': (subscription['amount'] as num?)?.toDouble() ?? 0,
      'storeName': subscription['name'],
      'description': 'Pago de ${subscription['name']}',
    });
  }

  void _applyQuickAction(String action) {
    if (!mounted) return;
    if (action == 'transaction') {
      _showTxDialog();
    } else if (action == 'debts') {
      setState(() {
        currentIndex = 2;
        planningSection = 2;
      });
    } else if (action == 'accounts') {
      setState(() => currentIndex = 1);
    }
  }

  @override
  void dispose() {
    PaymentNotificationService.onNotificationTap = null;
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant MainScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.quickAction != null && widget.quickAction != oldWidget.quickAction) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _applyQuickAction(widget.quickAction!));
    }
  }

  Future<void> loadLocalData() async {
    if (!mounted) return;
    setState(() => isLoading = true);
    var automaticPaymentsCreated = 0;
    String? automaticPaymentError;
    String? notificationError;

    try {
      final localCategories = await LocalDbService.getLocalCategories();
      final localProfile = await LocalDbService.getLocalHouseholdProfile();
      final activeMemberId =
          await LocalDbService.getActiveHouseholdMemberId(localProfile);
      localProfile['activeMemberId'] = activeMemberId;
      final localAccounts =
          await LocalDbService.getLocalAccountsForMember(activeMemberId);
      try {
        automaticPaymentsCreated =
            await LocalDbService.processDueAutomaticPayments(
              householdProfile: localProfile,
            );
      } catch (error, stackTrace) {
        debugPrint('No se pudieron generar los pagos automáticos: $error');
        debugPrintStack(stackTrace: stackTrace);
        automaticPaymentError = error.toString();
      }
      final cachedProfile = await ApiService.getCachedProfile() ?? {};
      final localAccountTypes = await LocalDbService.getLocalAccountTypes();
      final allTransactions = await LocalDbService.getLocalTransactions();
      final visibleAccountIds = localAccounts
          .map((account) => account['id'])
          .toSet();
      final visibleTransactions = allTransactions.where(
        (transaction) => visibleAccountIds.contains(transaction['accountId']),
      );
      final filteredTransactions = await LocalDbService.getLocalTransactions(
        scope: currentScope,
        search: _searchCtrl.text,
        type: currentType,
        accountId: filterAccountId,
        categoryId: filterCategoryId,
      );
      final visibleFilteredTransactions = filteredTransactions.where(
        (transaction) => visibleAccountIds.contains(transaction['accountId']),
      );
      final localAssets = await LocalDbService.getLocalAssets();
      final localSubscriptions = await LocalDbService.getLocalSubscriptions();
      try {
        await PaymentNotificationService.synchronize(localSubscriptions);
      } catch (error, stackTrace) {
        debugPrint('No se pudieron programar los avisos: $error');
        debugPrintStack(stackTrace: stackTrace);
        notificationError = error.toString();
      }
      final localSavingsGoals = await LocalDbService.getLocalSavingsGoals();
      final localPersonalDebts = await LocalDbService.getLocalPersonalDebts();
      final month = DateFormat('yyyy-MM').format(DateTime.now());
      final monthlyTransactions = visibleTransactions.where(
        (transaction) => (transaction['date'] as String).startsWith(month),
      );
      final householdMembers =
          localProfile['members'] as List<Map<String, dynamic>>;
      final activeMember = householdMembers.firstWhere(
        (member) => member['id'] == activeMemberId,
        orElse: () => {'name': localProfile['ownerName']},
      );
      final localSettlement =
          await LocalDbService.getLocalHouseholdSettlement(
            householdProfile: localProfile,
          );
      final localSummary = {
        'liquidBalance': localAccounts
            .where(
              (account) => !(account['type'] as String).toLowerCase().contains(
                'crédito',
              ),
            )
            .fold<num>(
              0,
              (total, account) => total + (account['balance'] as num),
            ),
        'creditCardDebt': FinancialSummaryService.calculateCreditCardDebt(
          accounts: localAccounts,
          transactions: visibleTransactions.toList(),
        ),
        'totalAssetsValue': localAssets.fold<num>(
          0,
          (total, asset) => total + (asset['currentEstimatedValue'] as num),
        ),
        'monthlyIncome': monthlyTransactions
            .where((transaction) => transaction['type'] == 'INCOME')
            .fold<num>(
              0,
              (total, transaction) => total + (transaction['amount'] as num),
            ),
        'monthlyExpense': monthlyTransactions
            .where((transaction) => transaction['type'] == 'EXPENSE')
            .fold<num>(
              0,
              (total, transaction) => total + (transaction['amount'] as num),
            ),
      };

      if (!mounted) return;
      accounts = localAccounts
          .map(
            (account) => {
              ...account,
              'isShared':
                  account['isShared'] == 1 || account['isShared'] == true,
            },
          )
          .toList();
      categories = localCategories;
      accountTypes = localAccountTypes;
      transactions = visibleFilteredTransactions
          .map(
            (transaction) => {
              ...transaction,
              'isHousehold':
                  transaction['isHousehold'] == 1 ||
                  transaction['isHousehold'] == true,
            },
          )
          .toList();
      this.allTransactions = visibleTransactions
          .map((transaction) => {...transaction})
          .toList();
      assets = localAssets
          .map(
            (asset) => {
              ...asset,
              'isShared': asset['isShared'] == 1 || asset['isShared'] == true,
            },
          )
          .toList();
      subscriptions = localSubscriptions;
      savingsGoals = localSavingsGoals;
      personalDebts = localPersonalDebts;
      localHouseholdProfile = localProfile;
      initialData = {
        ...cachedProfile,
         'user': {'fullName': activeMember['name']},
        'household': {
          'id': localProfile['id'],
          'name': localProfile['name'],
          'members': householdMembers,
        },
        'accounts': accounts,
        'categories': categories,
        'accountTypes': accountTypes,
        'summary': localSummary,
      };
      settlement = localSettlement;
    } finally {
      if (mounted) setState(() => isLoading = false);
    }

    final messages = <String>[
      if (automaticPaymentsCreated > 0)
        'Se registraron $automaticPaymentsCreated gastos automáticos.',
      if (automaticPaymentError != null)
        'No se pudieron registrar los pagos automáticos: $automaticPaymentError',
      if (notificationError != null)
        'No se pudieron programar las notificaciones: $notificationError',
    ];
    if (mounted && messages.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(messages.join('\n'))));
      });
    }
  }

  Future<void> loadAll() => loadLocalData();

  String _format(num? val, [String curr = 'PEN']) {
    final symbol = curr.toUpperCase() == 'PEN'
        ? 'S/'
        : (curr.toUpperCase() == 'EUR' ? '€' : '\$');
    return '$symbol ${NumberFormat("#,##0.00", "es_PE").format(val ?? 0)}';
  }

  void _showTransactionDetail(Map<String, dynamic> transaction) {
    final rawItems = transaction['itemsJson'] as String?;
    final items = rawItems == null
        ? <dynamic>[]
        : jsonDecode(rawItems) as List<dynamic>;
    final isIncome = transaction['type'] == 'INCOME';
    final currency = transaction['currency'] as String? ?? 'PEN';

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  transaction['description'] as String? ??
                      transaction['category'] as String? ??
                      'Detalle del movimiento',
                  style: Theme.of(ctx).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                Text(
                  '${isIncome ? '+' : '-'}${_format(transaction['amount'] as num, currency)}',
                  style: TextStyle(
                    color: isIncome
                        ? AppColors.pastelMint
                        : AppColors.pastelCoral,
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const Divider(height: 24),
                FutureBuilder<List<Map<String, dynamic>>>(
                  future: LocalDbService.getLocalAttachments(
                    entityType: 'TRANSACTION',
                    entityId: transaction['id'] as int,
                  ),
                  builder: (context, snapshot) {
                    final attachments = snapshot.data ?? const <Map<String, dynamic>>[];
                    return Column(
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                attachments.isEmpty
                                    ? 'Sin archivos asociados'
                                    : '${attachments.length} archivo(s) asociado(s)',
                                style: Theme.of(ctx).textTheme.titleMedium,
                              ),
                            ),
                            TextButton.icon(
                              onPressed: () async {
                                await _addAttachments('TRANSACTION', transaction['id'] as int);
                                if (ctx.mounted) Navigator.pop(ctx);
                                if (mounted) _showTransactionDetail(transaction);
                              },
                              icon: const Icon(Icons.attach_file),
                              label: const Text('Adjuntar'),
                            ),
                          ],
                        ),
                        ...attachments.map((file) => ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(
                            (file['mimeType'] as String? ?? '').startsWith('image/')
                                ? Icons.image_outlined
                                : Icons.description_outlined,
                          ),
                          title: Text(file['fileName'] as String),
                          trailing: IconButton(
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () async {
                              await LocalDbService.deleteLocalAttachment(file['id'] as int);
                              if (ctx.mounted) Navigator.pop(ctx);
                              if (mounted) _showTransactionDetail(transaction);
                            },
                          ),
                        )),
                      ],
                    );
                  },
                ),
                _transactionDetailRow('Fecha', transaction['date']),
                _transactionDetailRow('Tipo', isIncome ? 'Ingreso' : 'Gasto'),
                _transactionDetailRow('Categoría', transaction['category']),
                _transactionDetailRow('Medio', transaction['transactionMethod']),
                _transactionDetailRow(
                  'Cuenta / tarjeta',
                  transaction['account'],
                ),
                _transactionDetailRow('Cuenta relacionada', transaction['transferAccountId']),
                _transactionDetailRow(
                  'Tienda / fuente',
                  transaction['storeName'],
                ),
                _transactionDetailRow('Lugar', transaction['locationAddress']),
                _transactionDetailRow('Registrado por', transaction['paidBy']),
                const SizedBox(height: 12),
                Text(
                  'Detalle de productos',
                  style: Theme.of(ctx).textTheme.titleMedium,
                ),
                if (items.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      'Este movimiento no tiene productos desglosados.',
                      style: TextStyle(color: Colors.grey),
                    ),
                  )
                else
                  ...items.map((item) {
                    final product = item as Map<String, dynamic>;
                    final quantity = product['quantity'] as num? ?? 1;
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        product['productName'] as String? ?? 'Producto',
                      ),
                      subtitle: Text('Cantidad: $quantity'),
                      trailing: Text(
                        _format(product['totalPrice'] as num? ?? 0, currency),
                      ),
                    );
                  }),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _addAttachments(String entityType, int entityId) async {
    final files = await showModalBottomSheet<List<LocalAttachmentFile>>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(Icons.camera_alt_outlined),
              title: const Text('Tomar foto'),
              onTap: () async => Navigator.pop(ctx, await AttachmentService.takePhoto()),
            ),
            ListTile(
              leading: const Icon(Icons.upload_file_outlined),
              title: const Text('Elegir foto o documento'),
              onTap: () async => Navigator.pop(ctx, await AttachmentService.pickFiles()),
            ),
          ],
        ),
      ),
    );
    if (files == null) return;
    for (final file in files) {
      await LocalDbService.insertLocalAttachment(
        entityType: entityType,
        entityId: entityId,
        filePath: file.filePath,
        fileName: file.fileName,
        mimeType: file.mimeType,
      );
    }
  }

  void _showEntityAttachments(String entityType, int entityId, String title) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: FutureBuilder<List<Map<String, dynamic>>>(
            future: LocalDbService.getLocalAttachments(entityType: entityType, entityId: entityId),
            builder: (ctx, snapshot) {
              final files = snapshot.data ?? const <Map<String, dynamic>>[];
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: Theme.of(ctx).textTheme.titleLarge),
                  const SizedBox(height: 12),
                  if (files.isEmpty) const Text('Aún no hay fotos ni documentos asociados.'),
                  ...files.map((file) => ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon((file['mimeType'] as String? ?? '').startsWith('image/') ? Icons.image_outlined : Icons.description_outlined),
                    title: Text(file['fileName'] as String),
                    trailing: IconButton(
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () async {
                        await LocalDbService.deleteLocalAttachment(file['id'] as int);
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (mounted) _showEntityAttachments(entityType, entityId, title);
                      },
                    ),
                  )),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: () async {
                        await _addAttachments(entityType, entityId);
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (mounted) _showEntityAttachments(entityType, entityId, title);
                      },
                      icon: const Icon(Icons.attach_file),
                      label: const Text('Agregar foto o documento'),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _transactionDetailRow(String label, dynamic value) {
    if (value == null || value.toString().trim().isEmpty) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 130,
            child: Text(label, style: const TextStyle(color: Colors.grey)),
          ),
          Expanded(child: Text(value.toString())),
        ],
      ),
    );
  }

  Future<void> _showSettleDebtDialog(Map<String, dynamic> debt) async {
    final profile = localHouseholdProfile;
    if (profile == null) return;
    final householdMembers =
        (profile['members'] as List<dynamic>).cast<Map<String, dynamic>>();
    final allAccounts = await LocalDbService.getLocalAccounts();
    final activeMemberId = profile['activeMemberId'] as String? ??
        profile['ownerId'] as String;
    final isActiveOwner = activeMemberId == profile['ownerId'];
    List<Map<String, dynamic>> payerAccountsFor(String memberId) {
      return allAccounts.where((account) {
        final isShared = account['isShared'] == 1;
        final isOwner = account['ownerMemberId'] == memberId;
        return (isShared || isOwner) &&
            (isActiveOwner || activeMemberId == memberId || isShared);
      }).toList();
    }
    List<Map<String, dynamic>> receiverAccountsFor(String memberId) {
      return allAccounts.where((account) {
        final isShared = account['isShared'] == 1;
        final isOwner = account['ownerMemberId'] == memberId;
        final allowsPayments = account['allowHouseholdPayments'] == 1;
        return isShared ||
            (isOwner &&
                (isActiveOwner || activeMemberId == memberId || allowsPayments));
      }).toList();
    }
    final incomeCategories = categories
        .where((category) => category['type'] == 'INCOME')
        .cast<Map<String, dynamic>>()
        .toList();
    final expenseCategories = categories
        .where((category) => category['type'] == 'EXPENSE')
        .cast<Map<String, dynamic>>()
        .toList();
    if (allAccounts.isEmpty ||
        incomeCategories.isEmpty ||
        expenseCategories.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Necesitas cuentas y categorías para registrar el pago.'),
        ),
      );
      return;
    }
    String payerId = debt['fromMemberId'] as String;
    String receiverId = debt['toMemberId'] as String;
    var paymentMode = 'MEMBER';
    var paymentDate = DateTime.now();
    final initialPayerAccounts = payerAccountsFor(payerId);
    final initialReceiverAccounts = receiverAccountsFor(receiverId);
    if (initialReceiverAccounts.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'El receptor debe habilitar una cuenta para recibir pagos del hogar.',
          ),
        ),
      );
      return;
    }
    int payerAccountId = initialPayerAccounts.isEmpty
        ? -1
        : initialPayerAccounts.first['id'] as int;
    int receiverAccountId = initialReceiverAccounts.first['id'] as int;
    if (initialPayerAccounts.isEmpty) paymentMode = 'EXTERNAL';
    int? payerCategoryId = expenseCategories.first['id'] as int?;
    int? receiverCategoryId = incomeCategories.first['id'] as int?;
    final amountCtrl = TextEditingController(
      text: (debt['amount'] as num).toStringAsFixed(2),
    );
    final noteCtrl = TextEditingController();
    final externalPayerCtrl = TextEditingController();
    String memberName(String id) => householdMembers.firstWhere(
          (member) => member['id'] == id,
          orElse: () => {'name': 'Miembro'},
        )['name'] as String;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: EdgeInsets.only(
            left: 20,
            right: 20,
            top: 20,
            bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
          ),
          child: Material(
            color: Theme.of(ctx).cardColor,
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(24),
            ),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: StatefulBuilder(
                builder: (ctx, setM) {
                  final payerAccounts = payerAccountsFor(payerId);
                  final receiverAccounts = receiverAccountsFor(receiverId);
                  return SingleChildScrollView(
                    child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Registrar pago de deuda',
                        style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Elige quién paga y quién recibe. No depende de quién abre este formulario.',
                        style: TextStyle(color: Colors.grey, fontSize: 12),
                      ),
                      const SizedBox(height: 14),
                      SegmentedButton<String>(
                        segments: const [
                          ButtonSegment(
                            value: 'MEMBER',
                            label: Text('Entre miembros'),
                            icon: Icon(Icons.people_outline),
                          ),
                          ButtonSegment(
                            value: 'EXTERNAL',
                            label: Text('Pago externo'),
                            icon: Icon(Icons.input_outlined),
                          ),
                        ],
                        selected: {paymentMode},
                        onSelectionChanged: (selection) =>
                            setM(() => paymentMode = selection.first),
                      ),
                      const SizedBox(height: 12),
                      if (paymentMode == 'MEMBER') ...[
                      DropdownButtonFormField<String>(
                        value: payerId,
                        decoration: const InputDecoration(
                          labelText: 'Persona que paga',
                          prefixIcon: Icon(Icons.person_outline),
                        ),
                        items: householdMembers
                            .map(
                              (member) => DropdownMenuItem<String>(
                                value: member['id'] as String,
                                child: Text(member['name'] as String),
                              ),
                            )
                            .toList(),
                        onChanged: (value) {
                          if (value == null) return;
                          final available = payerAccountsFor(value);
                          if (available.isEmpty) return;
                          setM(() {
                            payerId = value;
                            payerAccountId = available.first['id'] as int;
                          });
                        },
                      ),
                      const SizedBox(height: 10),
                      ] else ...[
                        TextField(
                          controller: externalPayerCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Quién realizó el pago',
                            hintText: 'Ej: Lu, Carlos o una persona externa',
                            prefixIcon: Icon(Icons.person_outline),
                          ),
                        ),
                        const SizedBox(height: 10),
                      ],
                      DropdownButtonFormField<String>(
                        value: receiverId,
                        decoration: const InputDecoration(
                          labelText: 'Persona que recibe',
                          prefixIcon: Icon(Icons.person_add_alt_1_outlined),
                        ),
                        items: householdMembers
                            .map(
                              (member) => DropdownMenuItem<String>(
                                value: member['id'] as String,
                                child: Text(member['name'] as String),
                              ),
                            )
                            .toList(),
                        onChanged: (value) {
                          if (value == null) return;
                          final available = receiverAccountsFor(value);
                          if (available.isEmpty) return;
                          setM(() {
                            receiverId = value;
                            receiverAccountId = available.first['id'] as int;
                          });
                        },
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: amountCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Monto pagado',
                          prefixIcon: Icon(Icons.payments_outlined),
                        ),
                      ),
                      const SizedBox(height: 10),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.calendar_today_outlined),
                        title: const Text('Fecha del pago'),
                        subtitle: Text(
                          DateFormat('dd/MM/yyyy').format(paymentDate),
                        ),
                        trailing: const Icon(Icons.edit_calendar_outlined),
                        onTap: () async {
                          final selected = await showDatePicker(
                            context: ctx,
                            initialDate: paymentDate,
                            firstDate: DateTime(2000),
                            lastDate: DateTime.now(),
                          );
                          if (selected != null) {
                            setM(() => paymentDate = selected);
                          }
                        },
                      ),
                      const SizedBox(height: 6),
                      if (paymentMode == 'MEMBER') ...[
                      DropdownButtonFormField<int>(
                        value: payerAccountId,
                        decoration: const InputDecoration(
                          labelText: 'Cuenta de salida del pagador',
                          prefixIcon: Icon(Icons.account_balance_wallet_outlined),
                        ),
                        items: payerAccounts
                            .map(
                              (account) => DropdownMenuItem<int>(
                                value: account['id'] as int,
                                child: Text(account['name'] as String),
                              ),
                            )
                            .toList(),
                        onChanged: (value) => setM(() => payerAccountId = value!),
                      ),
                      const SizedBox(height: 10),
                      ],
                      DropdownButtonFormField<int>(
                        value: receiverAccountId,
                        decoration: const InputDecoration(
                          labelText: 'Cuenta donde ingresa el dinero',
                          prefixIcon: Icon(Icons.account_balance_outlined),
                        ),
                        items: receiverAccounts
                            .map(
                              (account) => DropdownMenuItem<int>(
                                value: account['id'] as int,
                                child: Text(account['name'] as String),
                              ),
                            )
                            .toList(),
                        onChanged: (value) =>
                            setM(() => receiverAccountId = value!),
                      ),
                      const SizedBox(height: 10),
                      if (paymentMode == 'MEMBER') ...[
                      DropdownButtonFormField<int?>(
                        value: payerCategoryId,
                        decoration: const InputDecoration(
                          labelText: 'Categoría del pago',
                          prefixIcon: Icon(Icons.category_outlined),
                        ),
                        items: expenseCategories
                            .map(
                              (category) => DropdownMenuItem<int?>(
                                value: category['id'] as int,
                                child: Text(category['name'] as String),
                              ),
                            )
                            .toList(),
                        onChanged: (value) =>
                            setM(() => payerCategoryId = value),
                      ),
                      const SizedBox(height: 10),
                      ],
                      DropdownButtonFormField<int?>(
                        value: receiverCategoryId,
                        decoration: const InputDecoration(
                          labelText: 'Categoría del ingreso',
                          prefixIcon: Icon(Icons.trending_up_outlined),
                        ),
                        items: incomeCategories
                            .map(
                              (category) => DropdownMenuItem<int?>(
                                value: category['id'] as int,
                                child: Text(category['name'] as String),
                              ),
                            )
                            .toList(),
                        onChanged: (value) =>
                            setM(() => receiverCategoryId = value),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: noteCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Nota (opcional)',
                          prefixIcon: Icon(Icons.notes_outlined),
                        ),
                      ),
                      const SizedBox(height: 18),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          onPressed: () async {
                            final amount = double.tryParse(amountCtrl.text);
                            if (amount == null || amount <= 0) return;
                            final receiverAccount = allAccounts.firstWhere(
                              (account) => account['id'] == receiverAccountId,
                            );
                            final receiverCategory = incomeCategories.firstWhere(
                              (category) => category['id'] == receiverCategoryId,
                            );
                            final date = paymentDate.toIso8601String().split('T')[0];
                            if (paymentMode == 'EXTERNAL') {
                              final payerName = externalPayerCtrl.text.trim();
                              if (payerName.isEmpty) return;
                              await LocalDbService.insertLocalExternalPaymentIncome(
                                accountId: receiverAccountId,
                                categoryId: receiverCategoryId,
                                accountName: receiverAccount['name'] as String,
                                categoryName: receiverCategory['name'] as String,
                                amount: amount,
                                date: date,
                                payerName: payerName,
                                receiverName: memberName(receiverId),
                                memberId: receiverId,
                                currency:
                                    receiverAccount['currency'] as String? ?? 'PEN',
                                note: noteCtrl.text,
                              );
                            } else {
                              if (payerId == receiverId) return;
                              final payerAccount = allAccounts.firstWhere(
                                (account) => account['id'] == payerAccountId,
                              );
                              final payerCategory = expenseCategories.firstWhere(
                                (category) => category['id'] == payerCategoryId,
                              );
                              await LocalDbService.insertLocalHouseholdSettlement(
                                householdId: profile['id'] as String,
                                fromMemberId: payerId,
                                toMemberId: receiverId,
                                registeredByMemberId: profile['ownerId'] as String,
                                amount: amount,
                                date: date,
                                payerAccountId: payerAccountId,
                                payerCategoryId: payerCategoryId,
                                payerAccountName: payerAccount['name'] as String,
                                payerCategoryName: payerCategory['name'] as String,
                                receiverAccountId: receiverAccountId,
                                receiverCategoryId: receiverCategoryId,
                                receiverAccountName: receiverAccount['name'] as String,
                                receiverCategoryName: receiverCategory['name'] as String,
                                fromName: memberName(payerId),
                                toName: memberName(receiverId),
                                currency:
                                    receiverAccount['currency'] as String? ?? 'PEN',
                                note: noteCtrl.text.trim().isEmpty
                                    ? null
                                    : noteCtrl.text.trim(),
                              );
                            }
                            if (!ctx.mounted) return;
                            Navigator.pop(ctx);
                            await loadLocalData();
                          },
                          child: const Text('Guardar pago y movimientos'),
                        ),
                      ),
                    ],
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;
    final isWide = screenWidth >= 720;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              initialData?['user']?['fullName'] ?? 'Billetera & Hogar',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
            ),
            if (localHouseholdProfile != null)
              InkWell(
                onTap: _showLocalHouseholdProfile,
                borderRadius: BorderRadius.circular(6),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '🏠 ${localHouseholdProfile!['name']}',
                        style: const TextStyle(
                          fontSize: 11,
                          color: AppColors.pastelLavender,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(width: 4),
                      const Icon(
                        Icons.share_outlined,
                        size: 12,
                        color: AppColors.pastelLavender,
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.settings_outlined),
            tooltip: 'Configuración',
            onPressed: _showSettingsScreen,
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: isLoading
          ? const Center(
              child: CircularProgressIndicator(color: AppColors.pastelSage),
            )
          : Row(
              children: [
                if (isWide)
                  NavigationRail(
                    selectedIndex: currentIndex,
                    onDestinationSelected: (i) =>
                        setState(() => currentIndex = i),
                    labelType: NavigationRailLabelType.all,
                    backgroundColor: isDark
                        ? AppColors.darkCard
                        : AppColors.lightCard,
                    leading: Padding(
                      padding: const EdgeInsets.only(bottom: 16, top: 8),
                      child: FloatingActionButton.small(
                        backgroundColor: AppColors.pastelSage,
                        foregroundColor: Colors.white,
                        onPressed: _showAddModal,
                        child: const Icon(Icons.add),
                      ),
                    ),
                    destinations: const [
                      NavigationRailDestination(
                        icon: Icon(Icons.dashboard_outlined),
                        selectedIcon: Icon(Icons.dashboard),
                        label: Text('Resumen'),
                      ),
                      NavigationRailDestination(
                        icon: Icon(Icons.credit_card_outlined),
                        selectedIcon: Icon(Icons.credit_card),
                        label: Text('Cuentas'),
                      ),
                      NavigationRailDestination(
                        icon: Icon(Icons.savings_outlined),
                        selectedIcon: Icon(Icons.savings),
                        label: Text('Planificación'),
                      ),
                      NavigationRailDestination(
                        icon: Icon(Icons.inventory_2_outlined),
                        selectedIcon: Icon(Icons.inventory_2),
                        label: Text('Patrimonio'),
                      ),
                      NavigationRailDestination(
                        icon: Icon(Icons.category_outlined),
                        selectedIcon: Icon(Icons.category),
                        label: Text('Categorías'),
                      ),
                    ],
                  ),
                Expanded(
                  child: RefreshIndicator(
                    onRefresh: loadAll,
                    color: AppColors.pastelSage,
                    child: [
                      _buildDashboardTab(isWide),
                      _buildAccountsTab(isWide),
                      _buildPlanningTab(isWide),
                      _buildAssetsTab(isWide),
                      _buildCategoriesTab(isWide),
                    ][currentIndex],
                  ),
                ),
              ],
            ),
      bottomNavigationBar: isWide
          ? null
          : NavigationBar(
              selectedIndex: currentIndex,
              onDestinationSelected: (i) => setState(() => currentIndex = i),
              destinations: const [
                NavigationDestination(
                  icon: Icon(Icons.dashboard_outlined),
                  selectedIcon: Icon(Icons.dashboard),
                  label: 'Resumen',
                ),
                NavigationDestination(
                  icon: Icon(Icons.credit_card_outlined),
                  selectedIcon: Icon(Icons.credit_card),
                  label: 'Cuentas',
                ),
                NavigationDestination(
                  icon: Icon(Icons.savings_outlined),
                  selectedIcon: Icon(Icons.savings),
                  label: 'Planificación',
                ),
                NavigationDestination(
                  icon: Icon(Icons.inventory_2_outlined),
                  selectedIcon: Icon(Icons.inventory_2),
                  label: 'Patrimonio',
                ),
                NavigationDestination(
                  icon: Icon(Icons.category_outlined),
                  selectedIcon: Icon(Icons.category),
                  label: 'Categorías',
                ),
              ],
            ),
      floatingActionButton: isWide
          ? null
          : FloatingActionButton(
              backgroundColor: AppColors.pastelSage,
              foregroundColor: Colors.white,
              onPressed: _showAddModal,
              child: const Icon(Icons.add),
            ),
    );
  }

  // =========================================================================
  // TAB 1: DASHBOARD / MOVIMIENTOS & COMPENSACIÓN
  // =========================================================================
  Widget _buildDashboardTab(bool isWide) {
    final summary = initialData?['summary'] ?? {};
    final hasActiveFilters =
        filterAccountId != null ||
        filterCategoryId != null ||
        currentType.isNotEmpty ||
        _searchCtrl.text.isNotEmpty;
    final dashboardTransactions = showAllDashboardTransactions
        ? transactions
        : transactions.take(8).toList();

    return ListView(
      padding: EdgeInsets.symmetric(horizontal: isWide ? 28 : 16, vertical: 16),
      children: [
        // KPIs Horizontales
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              AnimatedKpiCard(
                title: 'Disponible',
                amount: summary['liquidBalance'],
                color: AppColors.pastelSage,
                icon: Icons.wallet_outlined,
                index: 0,
              ),
              AnimatedKpiCard(
                title: 'Deuda Tarjetas',
                amount: summary['creditCardDebt'],
                color: AppColors.pastelHoney,
                icon: Icons.credit_card_outlined,
                index: 1,
              ),
              AnimatedKpiCard(
                title: 'Patrimonio Bienes',
                amount: summary['totalAssetsValue'],
                color: AppColors.pastelSky,
                icon: Icons.inventory_2_outlined,
                index: 2,
              ),
              AnimatedKpiCard(
                title: 'Ingresos Mes',
                amount: summary['monthlyIncome'],
                color: AppColors.pastelMint,
                icon: Icons.trending_up,
                index: 3,
              ),
              AnimatedKpiCard(
                title: 'Gastos Mes',
                amount: summary['monthlyExpense'],
                color: AppColors.pastelCoral,
                icon: Icons.trending_down,
                index: 4,
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),

        // Tarjeta Splitwise: Balance de la Casa
        if (settlement != null && localHouseholdProfile != null) ...[
          Card(
            color: AppColors.pastelLavender.withOpacity(0.12),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(
                        Icons.handshake_outlined,
                        color: AppColors.pastelLavender,
                      ),
                      SizedBox(width: 8),
                      Text(
                        'Balance del Hogar este Mes',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 15,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Total gastos comunes: ${_format(settlement!['totalHouseholdExpense'])} (promedio orientativo: ${_format(settlement!['fairSharePerPerson'])} por persona)',
                    style: const TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                  const Divider(height: 20),
                  ...((settlement!['breakdown'] as List<dynamic>?) ?? []).map((
                    m,
                  ) {
                    final b = (m['balance'] as num).toDouble();
                    final owes = b < 0;
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            m['name'],
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          Text(
                            owes
                                ? 'Debe ${_format(b.abs())}'
                                : 'Le deben ${_format(b)}',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: owes
                                  ? AppColors.pastelCoral
                                  : AppColors.pastelMint,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
                   if (((settlement!['debts'] as List<dynamic>?) ?? [])
                       .isNotEmpty) ...[
                     const Divider(height: 24),
                     const Text(
                       'Deudas sugeridas',
                       style: TextStyle(fontWeight: FontWeight.bold),
                     ),
                     const SizedBox(height: 6),
                     ...((settlement!['debts'] as List<dynamic>?) ?? []).map((
                       debt,
                     ) {
                       return ListTile(
                         contentPadding: EdgeInsets.zero,
                         dense: true,
                         leading: const Icon(
                           Icons.arrow_forward_rounded,
                           color: AppColors.pastelLavender,
                         ),
                         title: Text(
                           '${debt['fromName']} → ${debt['toName']}',
                           style: const TextStyle(fontWeight: FontWeight.w600),
                         ),
                         subtitle: Text(
                           'Debe ${_format(debt['amount'] as num)}',
                         ),
                         trailing: TextButton(
                           onPressed: () => _showSettleDebtDialog(
                             debt as Map<String, dynamic>,
                           ),
                           child: const Text('Registrar pago'),
                         ),
                       );
                     }),
                   ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),
        ],

        // Barra de Búsqueda y Botones de Acción (Con Escáner Azure AI)
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _searchCtrl,
                decoration: InputDecoration(
                  hintText: 'Buscar por tienda, nota, lugar...',
                  prefixIcon: const Icon(Icons.search, size: 20),
                  suffixIcon: _searchCtrl.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear, size: 18),
                          onPressed: () {
                            _searchCtrl.clear();
                            loadAll();
                          },
                        )
                      : null,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(vertical: 10),
                ),
                onSubmitted: (_) => loadAll(),
              ),
            ),
            const SizedBox(width: 8),
            // Filtros Avanzados
            Badge(
              isLabelVisible: hasActiveFilters,
              backgroundColor: AppColors.pastelCoral,
              child: IconButton.filledTonal(
                icon: const Icon(Icons.tune, size: 20),
                onPressed: _showFiltersModal,
                tooltip: 'Filtros avanzados',
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),

        // Cabecera Movimientos y Selector de Alcance (Scope)
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('Movimientos recientes', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            if (transactions.length > 8)
              TextButton(
                onPressed: () => setState(() => showAllDashboardTransactions = !showAllDashboardTransactions),
                child: Text(showAllDashboardTransactions ? 'Ver menos' : 'Ver todos'),
              ),
            DropdownButton<String>(
              value: currentScope,
              underline: const SizedBox(),
              items: const [
                DropdownMenuItem(value: 'ALL', child: Text('Todos')),
                DropdownMenuItem(value: 'PERSONAL', child: Text('Privados')),
                DropdownMenuItem(
                  value: 'HOUSEHOLD',
                  child: Text('Del Hogar 🏠'),
                ),
              ],
              onChanged: (val) {
                if (val != null) {
                  currentScope = val;
                  loadAll();
                }
              },
            ),
          ],
        ),
        const SizedBox(height: 8),

        // Lista de Transacciones Paginadas
        if (dashboardTransactions.isEmpty && !isLoading)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(40),
              child: Text(
                'No hay movimientos que coincidan con la búsqueda.',
                style: TextStyle(color: Colors.grey),
              ),
            ),
          )
        else ...[
          ...List.generate(
            dashboardTransactions.length,
            (idx) => AnimatedTransactionTile(
              transaction: dashboardTransactions[idx],
              index: idx,
              onTap: () => _showTransactionDetail(
                dashboardTransactions[idx] as Map<String, dynamic>,
              ),
            ),
          ),
        ],
      ],
    );
  }

  // =========================================================================
  // TAB 2: CUENTAS Y TARJETAS
  // =========================================================================
  // TAB 2: CUENTAS Y TARJETAS (LECTURA DIRECTA DE SQLITE LOCAL)
  void _showAccountDetail(Map<String, dynamic> account) {
    final accountId = account['id'] as int;
    final accountTransactions = allTransactions
        .where((tx) => tx['accountId'] == accountId)
        .map((tx) => Map<String, dynamic>.from(tx as Map))
        .toList();
    final accountCategories = categories
        .map((category) => Map<String, dynamic>.from(category as Map))
        .toList();
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => AccountDetailScreen(
          account: Map<String, dynamic>.from(account),
          transactions: accountTransactions,
          categories: accountCategories,
          onTransactionTap: _showTransactionDetail,
        ),
      ),
    );
  }

  Widget _buildAccountsTab(bool isWide) {
    // 👈 Lee directamente la lista 'accounts' del estado local de SQLite
    final accountsList = accounts.isNotEmpty
        ? accounts
        : ((initialData?['accounts'] as List<dynamic>?) ?? []);

    final crossCount = isWide ? 2 : 1;

    return ListView(
      padding: EdgeInsets.symmetric(horizontal: isWide ? 28 : 16, vertical: 16),
      children: [
        const Text(
          'Mis Tarjetas y Cuentas',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 16),
        if (accountsList.isEmpty)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(40),
              child: Text(
                'No tienes cuentas creadas aún. Presiona + para crear una.',
              ),
            ),
          )
        else if (isWide)
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: crossCount,
              crossAxisSpacing: 16,
              mainAxisSpacing: 16,
              mainAxisExtent: 215,
            ),
            itemCount: accountsList.length,
            itemBuilder: (ctx, idx) => AnimatedBankCard(
              account: accountsList[idx],
              index: idx,
              onTap: () => _showAccountDetail(
                Map<String, dynamic>.from(accountsList[idx] as Map),
              ),
              onEdit: () => _showAccDialog(accountToEdit: accountsList[idx]),
              onDelete: () => _confirmDeleteAccount(
                accountsList[idx]['id'],
                accountsList[idx]['name'],
              ),
            ),
          )
        else
          ...List.generate(
            accountsList.length,
            (idx) => AnimatedBankCard(
              account: accountsList[idx],
              index: idx,
              onTap: () => _showAccountDetail(
                Map<String, dynamic>.from(accountsList[idx] as Map),
              ),
              onEdit: () => _showAccDialog(accountToEdit: accountsList[idx]),
              onDelete: () => _confirmDeleteAccount(
                accountsList[idx]['id'],
                accountsList[idx]['name'],
              ),
            ),
          ),
      ],
    );
  }

  // =========================================================================
  // TAB 3: PATRIMONIO E INVENTARIO (ASSETS)
  // =========================================================================
  Widget _buildAssetsTab(bool isWide) {
    return ListView(
      padding: EdgeInsets.symmetric(horizontal: isWide ? 28 : 16, vertical: 16),
      children: [
        const Text(
          'Inventario y Patrimonio del Hogar',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 14),
        if (assets.isEmpty)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(40),
              child: Text(
                'No has registrado bienes aún. Presiona + para agregar uno.',
              ),
            ),
          )
        else
          ...assets.map(
            (a) => Card(
              margin: const EdgeInsets.only(bottom: 12),
              child: ListTile(
                onTap: () => _showEntityAttachments('ASSET', a['id'] as int, 'Archivos de ${a['name']}'),
                leading: CircleAvatar(
                  backgroundColor: AppColors.pastelSky.withOpacity(0.2),
                  child: const Icon(
                    Icons.chair_outlined,
                    color: AppColors.pastelSky,
                  ),
                ),
                title: Row(
                  children: [
                    Text(
                      a['name'],
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    if (a['isShared'] == true) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.pastelLavender.withOpacity(0.2),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Text(
                          'Casa',
                          style: TextStyle(
                            fontSize: 10,
                            color: AppColors.pastelLavender,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                subtitle: Text(
                  '${a['category']} • Ubicación: ${a['roomLocation']}',
                ),
                trailing: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      _format(a['currentEstimatedValue']),
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        color: AppColors.pastelSage,
                        fontSize: 14,
                      ),
                    ),
                    if (a['warrantyExpirationDate'] != null)
                      Text(
                        'Garantía: ${a['warrantyExpirationDate']}',
                        style: const TextStyle(
                          fontSize: 10,
                          color: Colors.grey,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  // =========================================================================
  // TAB 4: PAGOS FIJOS & METAS DE AHORRO
  // =========================================================================
  List<Map<String, dynamic>> _creditInstallmentPlans() {
    final plans = <String, Map<String, dynamic>>{};
    for (final raw in allTransactions) {
      final tx = Map<String, dynamic>.from(raw as Map);
      if (tx['type'] == 'EXPENSE' && tx['installmentPlanId'] != null) {
        plans[tx['installmentPlanId'] as String] = tx;
      }
    }
    return plans.values.toList();
  }

  Future<void> _registerInstallmentPayment(Map<String, dynamic> plan) async {
    final planId = plan['installmentPlanId'] as String;
    final total = (plan['installmentTotal'] as num).toInt();
    final all = await LocalDbService.getLocalTransactions();
    final paid = (plan['installmentPaid'] as num? ?? 0).toInt() + all.where((tx) => tx['installmentPlanId'] == planId && tx['type'] == 'INCOME' && !(tx['description']?.toString().startsWith('Abono histórico') ?? false)).length;
    if (paid >= total) return;
    final account = accounts.cast<Map<String, dynamic>>().firstWhere((a) => a['id'] == plan['accountId']);
    final member = (localHouseholdProfile!['members'] as List<Map<String, dynamic>>).firstWhere((m) => m['id'] == (localHouseholdProfile!['activeMemberId'] ?? localHouseholdProfile!['ownerId']));
    final amount = (plan['installmentAmount'] as num).toDouble();
    await LocalDbService.insertLocalTransaction(
      accountId: plan['accountId'] as int,
      categoryId: null,
      accountName: account['name'] as String,
      categoryName: 'Abono de tarjeta',
      amount: amount,
      type: 'INCOME',
      date: DateTime.now().toIso8601String().split('T')[0],
      description: 'Abono cuota ${paid + 1}/$total • ${plan['description'] ?? 'Compra en cuotas'}',
      isHouseholdExpense: false,
      householdId: localHouseholdProfile!['id'] as String,
      memberId: member['id'] as String,
      paidBy: member['name'] as String,
      currency: account['currency'] as String? ?? 'PEN',
      installmentPlanId: planId,
    );
    await loadLocalData();
  }

  Future<void> _editInstallmentPlan(Map<String, dynamic> plan) async {
    final totalCtrl = TextEditingController(text: '${plan['installmentTotal']}');
    final paidCtrl = TextEditingController(text: '${plan['installmentPaid'] ?? 0}');
    final amountCtrl = TextEditingController(text: (plan['installmentAmount'] as num).toStringAsFixed(2));
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Editar plan de cuotas'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: totalCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Cuotas totales')),
            TextField(controller: paidCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Cuotas pagadas')),
            TextField(controller: amountCtrl, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Monto de cada cuota')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Guardar')),
        ],
      ),
    );
    if (saved != true) return;
    final total = int.tryParse(totalCtrl.text) ?? 0;
    final paid = int.tryParse(paidCtrl.text) ?? 0;
    final amount = double.tryParse(amountCtrl.text) ?? 0;
    if (total < 2 || paid < 0 || paid > total || amount <= 0) return;
    await LocalDbService.updateLocalInstallmentPlan(planId: plan['installmentPlanId'] as String, total: total, paid: paid, amount: amount);
    await loadLocalData();
  }

  double _creditCardDebtFor(int accountId) {
    return allTransactions
        .where((tx) => tx['accountId'] == accountId)
        .fold<double>(0, (total, tx) {
          final amount = (tx['amount'] as num).toDouble();
          return total + (tx['type'] == 'EXPENSE' ? amount : -amount);
        })
        .clamp(0, double.infinity)
        .toDouble();
  }

  double _estimatedMonthlyCardPayment(int accountId, DateTime cutoff) {
    final month = '${cutoff.year.toString().padLeft(4, '0')}-${cutoff.month.toString().padLeft(2, '0')}';
    final cardTransactions = allTransactions.where((tx) => tx['accountId'] == accountId);
    var total = 0.0;
    for (final tx in cardTransactions) {
      if (tx['type'] != 'EXPENSE' || (tx['date'] as String).compareTo(cutoff.toIso8601String().split('T')[0]) > 0) continue;
      final planId = tx['installmentPlanId'] as String?;
      if (planId != null && tx['installmentAmount'] != null) {
        final plan = tx;
        final paid = (plan['installmentPaid'] as num? ?? 0).toInt() + allTransactions.where((payment) => payment['installmentPlanId'] == planId && payment['type'] == 'INCOME' && !(payment['description']?.toString().startsWith('Abono histórico') ?? false)).length;
        final installments = (plan['installmentTotal'] as num? ?? 0).toInt();
        if (paid < installments) total += (plan['installmentAmount'] as num).toDouble();
      } else if ((tx['date'] as String).startsWith(month)) {
        total += (tx['amount'] as num).toDouble();
      }
    }
    return total.clamp(0, _creditCardDebtFor(accountId)).toDouble();
  }

  DateTime _defaultStatementDate(Map<String, dynamic> account, DateTime now) {
    final day = (account['statementDay'] as num?)?.toInt();
    if (day == null || day < 1) return now;
    final safeDay = day.clamp(1, DateTime(now.year, now.month + 1, 0).day).toInt();
    var result = DateTime(now.year, now.month, safeDay);
    if (result.isAfter(now)) {
      final previousMonth = DateTime(now.year, now.month - 1, 1);
      result = DateTime(
        previousMonth.year,
        previousMonth.month,
        day.clamp(1, DateTime(previousMonth.year, previousMonth.month + 1, 0).day).toInt(),
      );
    }
    return result;
  }

  Future<void> _showCardPaymentSimulator() async {
    final creditCards = accounts
        .where((account) => (account['type'] as String? ?? '').toLowerCase().contains('crédito'))
        .cast<Map<String, dynamic>>()
        .toList();
    if (creditCards.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Crea una tarjeta de crédito antes de registrar un abono.')));
      return;
    }
    var selectedAccountId = creditCards.first['id'] as int;
    var paymentMode = 'MONTHLY';
    var cutoffDate = _defaultStatementDate(creditCards.first, DateTime.now());
    final amountCtrl = TextEditingController();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setM) {
          final debt = _creditCardDebtFor(selectedAccountId);
          final monthly = _estimatedMonthlyCardPayment(selectedAccountId, cutoffDate);
          final selectedAccount = creditCards.firstWhere((account) => account['id'] == selectedAccountId);
          final suggested = paymentMode == 'TOTAL'
              ? debt
              : paymentMode == 'MONTHLY'
                  ? monthly
                  : double.tryParse(amountCtrl.text) ?? 0;
          final after = (debt - suggested).clamp(0, double.infinity).toDouble();
          final isValid = suggested > 0 && suggested <= debt + 0.01;
          return SafeArea(
            child: Padding(
              padding: EdgeInsets.only(left: 20, right: 20, top: 18, bottom: MediaQuery.of(ctx).viewInsets.bottom + 20),
              child: Material(
                color: Theme.of(ctx).cardColor,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
                child: SingleChildScrollView(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Simular pago de tarjeta', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                        const SizedBox(height: 6),
                        const Text('El simulador no guarda nada hasta que confirmes el abono.', style: TextStyle(fontSize: 12, color: Colors.grey)),
                        const SizedBox(height: 16),
                        DropdownButtonFormField<int>(
                          value: selectedAccountId,
                          decoration: const InputDecoration(labelText: 'Tarjeta', prefixIcon: Icon(Icons.credit_card_outlined)),
                          items: creditCards.map((account) => DropdownMenuItem<int>(value: account['id'] as int, child: Text(account['name'] as String))).toList(),
                          onChanged: (value) => setM(() {
                            selectedAccountId = value!;
                            amountCtrl.clear();
                            cutoffDate = _defaultStatementDate(
                              creditCards.firstWhere((account) => account['id'] == value),
                              DateTime.now(),
                            );
                          }),
                        ),
                        const SizedBox(height: 14),
                        SegmentedButton<String>(
                          segments: const [
                            ButtonSegment(value: 'MONTHLY', label: Text('Pago del mes')),
                            ButtonSegment(value: 'TOTAL', label: Text('Pago total')),
                            ButtonSegment(value: 'ADVANCE', label: Text('Adelanto')),
                          ],
                          selected: {paymentMode},
                          onSelectionChanged: (selection) => setM(() {
                            paymentMode = selection.first;
                            if (paymentMode == 'TOTAL') amountCtrl.text = debt.toStringAsFixed(2);
                            if (paymentMode == 'MONTHLY') amountCtrl.clear();
                          }),
                        ),
                        const SizedBox(height: 12),
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.event_outlined),
                          title: const Text('Compras consideradas hasta'),
                          subtitle: Text(
                            'Corte: ${DateFormat('dd/MM/yyyy').format(cutoffDate)}'
                            '${selectedAccount['paymentDueDay'] != null ? ' • Pago límite: día ${selectedAccount['paymentDueDay']}' : ''}',
                          ),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () async {
                            final picked = await showDatePicker(context: ctx, firstDate: DateTime(2020), lastDate: DateTime(2100), initialDate: cutoffDate);
                            if (picked != null) setM(() => cutoffDate = picked);
                          },
                        ),
                        if (paymentMode == 'ADVANCE') ...[
                          TextField(
                            controller: amountCtrl,
                            autofocus: true,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            onChanged: (_) => setM(() {}),
                            decoration: const InputDecoration(labelText: 'Monto del adelanto', prefixText: 'S/ '),
                          ),
                          const SizedBox(height: 8),
                        ],
                        Card(
                          color: AppColors.pastelHoney.withOpacity(0.12),
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Column(
                              children: [
                                _paymentSimulationRow('Deuda actual', debt),
                                _paymentSimulationRow(paymentMode == 'MONTHLY' ? 'Pago del mes estimado' : 'Abono a registrar', suggested),
                                const Divider(),
                                _paymentSimulationRow('Deuda después del pago', after, emphasize: true),
                                if (paymentMode == 'MONTHLY') const Text('Incluye una cuota de cada compra financiada pendiente y gastos no financiados del mes seleccionado.', style: TextStyle(fontSize: 11, color: Colors.grey)),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                            onPressed: isValid
                                ? () async {
                                    final profile = localHouseholdProfile!;
                                    final memberId = profile['activeMemberId'] as String? ?? profile['ownerId'] as String;
                                    final member = (profile['members'] as List<Map<String, dynamic>>).firstWhere((m) => m['id'] == memberId);
                                    final account = creditCards.firstWhere((a) => a['id'] == selectedAccountId);
                                    await LocalDbService.insertLocalTransaction(
                                      accountId: selectedAccountId,
                                      categoryId: null,
                                      accountName: account['name'] as String,
                                      categoryName: 'Abono de tarjeta',
                                      amount: suggested,
                                      type: 'INCOME',
                                      date: DateTime.now().toIso8601String().split('T')[0],
                                      description: paymentMode == 'MONTHLY' ? 'Pago del mes de tarjeta' : paymentMode == 'TOTAL' ? 'Pago total de tarjeta' : 'Adelanto de tarjeta',
                                      isHouseholdExpense: false,
                                      householdId: profile['id'] as String,
                                      memberId: memberId,
                                      paidBy: member['name'] as String,
                                      currency: account['currency'] as String? ?? 'PEN',
                                    );
                                    if (ctx.mounted) Navigator.pop(ctx);
                                    await loadLocalData();
                                  }
                                : null,
                            icon: const Icon(Icons.payments_outlined),
                            label: Text(isValid ? 'Registrar abono de ${_format(suggested)}' : 'Indica un monto válido'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _paymentSimulationRow(String label, double amount, {bool emphasize = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: TextStyle(fontWeight: emphasize ? FontWeight.bold : FontWeight.normal)),
          Text(_format(amount), style: TextStyle(fontWeight: FontWeight.bold, color: emphasize ? AppColors.pastelMint : null)),
        ],
      ),
    );
  }

  Widget _buildBillsAndGoalsTab(bool isWide) {
    return ListView(
      padding: EdgeInsets.symmetric(horizontal: isWide ? 28 : 16, vertical: 16),
      children: [
        _planningSwitcher(),
        const SizedBox(height: 16),
        const Text('Cuotas de tarjetas', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        const Text('El gasto aparece una sola vez por el total. Los abonos de tarjeta reducen la deuda y quedan registrados como pagos.', style: TextStyle(fontSize: 12, color: Colors.grey)),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: _showCardPaymentSimulator,
          icon: const Icon(Icons.calculate_outlined),
          label: const Text('Simular / registrar pago de tarjeta'),
        ),
        const SizedBox(height: 14),
        if (_creditInstallmentPlans().isEmpty)
          const Text('No hay compras en cuotas registradas.', style: TextStyle(color: Colors.grey, fontSize: 13))
        else
          ..._creditInstallmentPlans().map((plan) {
            final planId = plan['installmentPlanId'] as String;
            final total = (plan['installmentTotal'] as num).toInt();
            final paid = (plan['installmentPaid'] as num? ?? 0).toInt() + allTransactions.where((tx) => tx['installmentPlanId'] == planId && tx['type'] == 'INCOME' && !(tx['description']?.toString().startsWith('Abono histórico') ?? false)).length;
            final amount = (plan['installmentAmount'] as num).toDouble();
            final pending = total - paid;
            return Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: ListTile(
                leading: const CircleAvatar(backgroundColor: Color(0x22F6BD60), child: Icon(Icons.credit_card, color: AppColors.pastelHoney)),
                title: Text(plan['description']?.toString().isNotEmpty == true ? plan['description'].toString() : 'Compra en cuotas', style: const TextStyle(fontWeight: FontWeight.bold)),
                subtitle: Text('${plan['account']} • $paid de $total pagadas • ${_format(amount)} por cuota\nPendientes: $pending'),
                isThreeLine: true,
                trailing: Wrap(
                  spacing: 0,
                  children: [
                    IconButton(tooltip: 'Editar cuota', icon: const Icon(Icons.edit_outlined, size: 20), onPressed: () => _editInstallmentPlan(plan)),
                    if (pending > 0) IconButton(tooltip: 'Registrar abono', icon: const Icon(Icons.payments_outlined, color: AppColors.pastelMint), onPressed: () => _registerInstallmentPayment(plan)),
                  ],
                ),
              ),
            );
          }),
        if (planningSection != 0) ...[
        const SizedBox(height: 24),
        // Metas de Ahorro
        const Text(
          'Metas de Ahorro',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 10),
        if (savingsGoals.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text(
              'No hay metas activas. Presiona + para crear una.',
              style: TextStyle(color: Colors.grey, fontSize: 13),
            ),
          )
        else
          ...savingsGoals.map((g) {
            final target = (g['targetAmount'] as num).toDouble();
            final saved = (g['currentSavedAmount'] as num).toDouble();
            final curr = g['currency'] as String? ?? 'PEN';
            final progress = (saved / (target > 0 ? target : 1)).clamp(
              0.0,
              1.0,
            );

            return Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          g['name'],
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 15,
                          ),
                        ),
                        Text(
                          '${(progress * 100).toInt()}%',
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            color: AppColors.pastelMint,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    LinearProgressIndicator(
                      value: progress,
                      backgroundColor: Colors.grey.withOpacity(0.2),
                      color: AppColors.pastelMint,
                      minHeight: 8,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${_format(saved, curr)} de ${_format(target, curr)}',
                      style: const TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                  ],
                ),
              ),
            );
          }),
        ],

        const SizedBox(height: 24),

        // Suscripciones y Pagos Fijos
        const Text(
          'Suscripciones y Pagos Fijos',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 10),
        const Text(
          'Toca un pago para configurar el registro automático. La app registra el gasto al abrirse en o después del vencimiento y avisa ese día; no realiza el cargo bancario.',
          style: TextStyle(fontSize: 12, color: Colors.grey),
        ),
        const SizedBox(height: 10),
        if (subscriptions.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text(
              'No hay suscripciones registradas. Presiona + para agregar una.',
              style: TextStyle(color: Colors.grey, fontSize: 13),
            ),
          )
        else
          ...subscriptions.map((s) {
            final curr = s['currency'] as String? ?? 'PEN';
            final autoPayment = (s['autoPayment'] as int? ?? 0) == 1;
            final variableAmount = (s['amountType'] as String? ?? 'FIXED') == 'VARIABLE';
            final estimatedAmount = (s['amount'] as num?)?.toDouble() ?? 0;
            return Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: ListTile(
                onTap: () => _showSubscriptionAutomationDialog(
                  Map<String, dynamic>.from(s as Map),
                ),
                leading: CircleAvatar(
                  backgroundColor: AppColors.pastelHoney.withOpacity(0.2),
                  child: const Icon(
                    Icons.calendar_month,
                    color: AppColors.pastelHoney,
                  ),
                ),
                title: Text(
                  s['name'],
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                subtitle: Text(
                  'Vence el día ${s['dueDay']} de cada mes • ${s['accountName']}${variableAmount ? ' • Monto variable' : ''}${autoPayment ? ' • Registro automático' : ''}',
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      variableAmount
                          ? (estimatedAmount > 0 ? 'Estimado ${_format(estimatedAmount, curr)}' : 'Monto pendiente')
                          : _format(s['amount'], curr),
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        color: AppColors.pastelCoral,
                      ),
                    ),
                    const SizedBox(width: 4),
                    const Icon(Icons.settings_outlined, size: 18),
                  ],
                ),
              ),
            );
          }),
      ],
    );
  }

  // =========================================================================
  // TAB 5: CATEGORÍAS (INGRESOS, GASTOS/PRODUCTOS Y PATRIMONIO)
  // =========================================================================
  Widget _buildPersonalDebtsTab(bool isWide) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 100),
      children: [
        _planningSwitcher(),
        const SizedBox(height: 16),
        Row(children: [
          Expanded(child: Text('Deudas', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold))),
          FilledButton.icon(onPressed: _showPersonalDebtDialog, icon: const Icon(Icons.add), label: const Text('Nueva')),
        ]),
        const SizedBox(height: 8),
        Text('Registra lo que debes fuera del hogar o lo que debes reponer a tus propias cuentas.', style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Colors.grey)),
        const SizedBox(height: 16),
        if (personalDebts.isEmpty)
          Card(child: Padding(padding: const EdgeInsets.all(24), child: Column(children: const [Icon(Icons.handshake_outlined, size: 44, color: AppColors.pastelSage), SizedBox(height: 10), Text('Aún no tienes deudas registradas'), Text('Usa “Nueva” para registrar una obligación personal.', textAlign: TextAlign.center)])))
        else
          ...personalDebts.map((debt) {
            final total = (debt['amount'] as num).toDouble();
            final paid = (debt['paidAmount'] as num? ?? 0).toDouble();
            final remaining = (total - paid).clamp(0, total).toDouble();
            final self = debt['direction'] == 'TO_SELF';
            return Card(
              child: ListTile(
                leading: CircleAvatar(backgroundColor: (self ? AppColors.pastelSky : AppColors.pastelHoney).withOpacity(.18), child: Icon(self ? Icons.account_balance_wallet_outlined : Icons.person_outline, color: self ? AppColors.pastelSky : AppColors.pastelHoney)),
                title: Text(debt['title'] as String, style: const TextStyle(fontWeight: FontWeight.bold)),
                subtitle: Text('${self ? 'Reponer a' : 'Acreedor'}: ${self ? (debt['accountId'] == null ? 'Mi cuenta' : 'Cuenta vinculada') : (debt['creditorName'] ?? 'Tercero')}\n${debt['status'] == 'PAID' ? 'Pagada' : 'Pendiente: ${_format(remaining, debt['currency'] as String? ?? 'PEN')}'}'),
                isThreeLine: true,
                trailing: debt['status'] == 'PAID' ? const Icon(Icons.check_circle, color: AppColors.pastelMint) : IconButton(tooltip: 'Registrar abono', icon: const Icon(Icons.payments_outlined), onPressed: () => _showDebtPaymentDialog(debt)),
              ),
            );
          }),
      ],
    );
  }

  Future<void> _showPersonalDebtDialog() async {
    final accounts = this.accounts.cast<Map<String, dynamic>>();
    final titleCtrl = TextEditingController();
    final personCtrl = TextEditingController();
    final amountCtrl = TextEditingController();
    final noteCtrl = TextEditingController();
    var direction = 'TO_THIRD_PARTY';
    int? accountId;
    await showModalBottomSheet<void>(context: context, isScrollControlled: true, builder: (ctx) => StatefulBuilder(builder: (ctx, setM) => Padding(
      padding: EdgeInsets.fromLTRB(20, 20, 20, MediaQuery.of(ctx).viewInsets.bottom + 20),
      child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Nueva deuda', style: Theme.of(ctx).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
        const SizedBox(height: 12),
        SegmentedButton<String>(segments: const [ButtonSegment(value: 'TO_THIRD_PARTY', label: Text('A un tercero'), icon: Icon(Icons.person_outline)), ButtonSegment(value: 'TO_SELF', label: Text('A mí mismo'), icon: Icon(Icons.account_balance_wallet_outlined))], selected: {direction}, onSelectionChanged: (v) => setM(() => direction = v.first)),
        const SizedBox(height: 12),
        TextField(controller: titleCtrl, decoration: const InputDecoration(labelText: 'Concepto', hintText: 'Ej. Reponer retiro de ahorro')),
        if (direction == 'TO_THIRD_PARTY') TextField(controller: personCtrl, decoration: const InputDecoration(labelText: 'Persona o entidad')),
        if (direction == 'TO_SELF') DropdownButtonFormField<int>(value: accountId, decoration: const InputDecoration(labelText: 'Cuenta a la que debo reponer'), items: accounts.map((a) => DropdownMenuItem(value: a['id'] as int, child: Text(a['name'] as String))).toList(), onChanged: (v) => setM(() => accountId = v)),
        TextField(controller: amountCtrl, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Monto')),
        TextField(controller: noteCtrl, decoration: const InputDecoration(labelText: 'Nota (opcional)')),
        const SizedBox(height: 16),
        SizedBox(width: double.infinity, child: FilledButton(onPressed: () async { final amount = double.tryParse(amountCtrl.text); if (titleCtrl.text.trim().isEmpty || amount == null || amount <= 0 || (direction == 'TO_SELF' && accountId == null)) return; await LocalDbService.insertLocalPersonalDebt(title: titleCtrl.text, direction: direction, creditorName: direction == 'TO_THIRD_PARTY' ? personCtrl.text : null, accountId: accountId, amount: amount, currency: 'PEN', note: noteCtrl.text); if (ctx.mounted) Navigator.pop(ctx); await loadLocalData(); }, child: const Text('Guardar deuda'))),
      ])),
    )));
  }

  Future<void> _showDebtPaymentDialog(Map<String, dynamic> debt) async {
    final total = (debt['amount'] as num).toDouble();
    final paid = (debt['paidAmount'] as num? ?? 0).toDouble();
    final ctrl = TextEditingController(text: (total - paid).toStringAsFixed(2));
    final saved = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(title: const Text('Registrar abono'), content: TextField(controller: ctrl, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Monto del abono')), actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Guardar'))]));
    if (saved != true) return;
    final payment = double.tryParse(ctrl.text) ?? 0;
    if (payment <= 0) return;
    await LocalDbService.updatePersonalDebtPayment(id: debt['id'] as int, paidAmount: paid + payment);
    await loadLocalData();
  }

  Widget _planningSwitcher() {
    return SegmentedButton<int>(
      segments: const [
        ButtonSegment(value: 0, label: Text('Pagos'), icon: Icon(Icons.event_note_outlined)),
        ButtonSegment(value: 1, label: Text('Metas'), icon: Icon(Icons.savings_outlined)),
        ButtonSegment(value: 2, label: Text('Deudas'), icon: Icon(Icons.handshake_outlined)),
      ],
      selected: {planningSection},
      onSelectionChanged: (value) => setState(() => planningSection = value.first),
    );
  }

  Widget _buildPlanningTab(bool isWide) {
    if (planningSection == 1) return _buildSavingsGoalsTab(isWide);
    if (planningSection == 2) return _buildPersonalDebtsTab(isWide);
    return _buildBillsAndGoalsTab(isWide);
  }

  Widget _buildSavingsGoalsTab(bool isWide) {
    return ListView(
      padding: EdgeInsets.symmetric(horizontal: isWide ? 28 : 16, vertical: 16),
      children: [
        _planningSwitcher(),
        const SizedBox(height: 16),
        const Text('Metas de Ahorro', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        const Text('Aparta objetivos de ahorro y revisa cuánto te falta para alcanzarlos.', style: TextStyle(fontSize: 12, color: Colors.grey)),
        const SizedBox(height: 12),
        if (savingsGoals.isEmpty)
          const Text('No hay metas activas. Presiona + para crear una.', style: TextStyle(color: Colors.grey, fontSize: 13))
        else
          ...savingsGoals.map((g) {
            final target = (g['targetAmount'] as num).toDouble();
            final saved = (g['currentSavedAmount'] as num).toDouble();
            final curr = g['currency'] as String? ?? 'PEN';
            final progress = (saved / (target > 0 ? target : 1)).clamp(0.0, 1.0);
            return Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                    Expanded(child: Text(g['name'], style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15))),
                    Text('${(progress * 100).toInt()}%', style: const TextStyle(fontWeight: FontWeight.bold, color: AppColors.pastelMint)),
                  ]),
                  const SizedBox(height: 8),
                  LinearProgressIndicator(value: progress, minHeight: 8, borderRadius: BorderRadius.circular(4), color: AppColors.pastelMint),
                  const SizedBox(height: 6),
                  Text('${_format(saved, curr)} de ${_format(target, curr)}', style: const TextStyle(fontSize: 12, color: Colors.grey)),
                ]),
              ),
            );
          }),
      ],
    );
  }

  Widget _buildCategoriesTab(bool isWide) {
    final categories = (initialData?['categories'] as List<dynamic>?) ?? [];
    final incomeCats = categories.where((c) => c['type'] == 'INCOME').toList();
    final expenseCats = categories
        .where((c) => c['type'] == 'EXPENSE')
        .toList();
    final assetCats = categories.where((c) => c['type'] == 'ASSET').toList();

    return ListView(
      padding: EdgeInsets.symmetric(horizontal: isWide ? 28 : 16, vertical: 16),
      children: [
        const Text(
          'Mis categorías y tipos',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 16),

        // 1. Ingresos
        const Row(
          children: [
            Icon(Icons.arrow_downward, color: AppColors.pastelMint, size: 18),
            SizedBox(width: 6),
            Text(
              'Categorías de Ingreso (+)',
              style: TextStyle(
                color: AppColors.pastelMint,
                fontWeight: FontWeight.bold,
                fontSize: 15,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: incomeCats
              .map(
                (c) => Chip(
                  backgroundColor: AppColors.pastelMint.withOpacity(0.15),
                  onDeleted: () => _confirmDeleteCategory(c),
                  side: BorderSide(
                    color: AppColors.pastelMint.withOpacity(0.35),
                  ),
                  label: Text(
                    c['name'],
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      color: AppColors.pastelMint,
                    ),
                  ),
                ),
              )
              .toList(),
        ),
        const SizedBox(height: 24),

        // 2. Gastos & Productos
        const Row(
          children: [
            Icon(
              Icons.shopping_cart_outlined,
              color: AppColors.pastelCoral,
              size: 18,
            ),
            SizedBox(width: 6),
            Text(
              'Categorías de Gastos & Productos (-)',
              style: TextStyle(
                color: AppColors.pastelCoral,
                fontWeight: FontWeight.bold,
                fontSize: 15,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: expenseCats
              .map(
                (c) => Chip(
                  backgroundColor: AppColors.pastelCoral.withOpacity(0.15),
                  onDeleted: () => _confirmDeleteCategory(c),
                  side: BorderSide(
                    color: AppColors.pastelCoral.withOpacity(0.35),
                  ),
                  label: Text(
                    c['name'],
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      color: AppColors.pastelCoral,
                    ),
                  ),
                ),
              )
              .toList(),
        ),
        const SizedBox(height: 24),

        // 3. Patrimonio / Bienes
        const Row(
          children: [
            Icon(Icons.chair_outlined, color: AppColors.pastelSky, size: 18),
            SizedBox(width: 6),
            Text(
              'Tipos de Patrimonio & Bienes (🛋️)',
              style: TextStyle(
                color: AppColors.pastelSky,
                fontWeight: FontWeight.bold,
                fontSize: 15,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: assetCats
              .map(
                (c) => Chip(
                  backgroundColor: AppColors.pastelSky.withOpacity(0.15),
                  onDeleted: () => _confirmDeleteCategory(c),
                  side: BorderSide(
                    color: AppColors.pastelSky.withOpacity(0.35),
                  ),
                  label: Text(
                    c['name'],
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      color: AppColors.pastelSky,
                    ),
                  ),
                ),
              )
              .toList(),
        ),
        const SizedBox(height: 24),
        Row(
          children: [
            const Expanded(
              child: Text(
                'Tipos de Cuenta',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
              ),
            ),
            TextButton.icon(
              onPressed: _showAccountTypeDialog,
              icon: const Icon(Icons.add),
              label: const Text('Agregar tipo'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: accountTypes
              .map(
                (type) => Chip(
                  label: Text(type['name'] as String),
                  onDeleted: () => _confirmDeleteAccountType(type),
                ),
              )
              .toList(),
        ),
      ],
    );
  }

  // =========================================================================
  // ENRUTADOR DEL BOTÓN + PRINCIPAL
  // =========================================================================
  void _showAddModal() {
    if (currentIndex == 0) {
      if (accounts.isEmpty) {
        _showAccDialog();
      } else {
        _showTxCreationOptionsSelector();
      }
    } else if (currentIndex == 1) {
      _showAccDialog();
    } else if (currentIndex == 2) {
      if (planningSection == 0) {
        _showBillsOrGoalsSelector();
      } else if (planningSection == 1) {
        _showGoalDialog();
      } else {
        _showPersonalDebtDialog();
      }
    } else if (currentIndex == 3) {
      _showAssetDialog();
    }
  }

  void _showSettingsScreen() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (settingsContext) => Scaffold(
          appBar: AppBar(title: const Text('Configuración')),
          body: Column(
            children: [
              ListTile(
                leading: const Icon(Icons.people_alt_outlined),
                title: const Text('Perfil local y hogar'),
                subtitle: Text(localHouseholdProfile?['name'] as String? ?? 'Configura tu hogar'),
                trailing: const Icon(Icons.chevron_right),
                onTap: _showLocalHouseholdProfile,
              ),
              ListTile(
                leading: const Icon(Icons.description_outlined, color: AppColors.pastelSky),
                title: const Text('Exportar logs'),
                subtitle: const Text('Consulta y exporta los registros técnicos de la app'),
                onTap: _showExportLogModal,
              ),
              ListTile(
                leading: const Icon(Icons.backup_outlined, color: AppColors.pastelMint),
                title: const Text('Exportar base de datos'),
                subtitle: const Text('Guarda una copia de tus cuentas y movimientos'),
                onTap: () => _exportDatabase(settingsContext),
              ),
              ListTile(
                leading: const Icon(Icons.restore_outlined, color: AppColors.pastelHoney),
                title: const Text('Cargar base de datos'),
                subtitle: const Text('Reemplaza los datos locales con una copia exportada'),
                onTap: () => _importDatabase(settingsContext),
              ),
              ListTile(
                leading: Icon(widget.isDarkMode ? Icons.light_mode_outlined : Icons.dark_mode_outlined),
                title: const Text('Tema de la aplicación'),
                subtitle: Text(widget.isDarkMode ? 'Modo oscuro' : 'Modo claro'),
                onTap: widget.onToggleTheme,
              ),
              ListTile(
                leading: const Icon(Icons.category_outlined),
                title: const Text('Categorías y tipos'),
                subtitle: const Text('Ingresos, gastos, patrimonio y cuentas'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => showModalBottomSheet<void>(
                  context: settingsContext,
                  isScrollControlled: true,
                  useSafeArea: true,
                  builder: (_) => SizedBox(
                    height: MediaQuery.of(settingsContext).size.height * .9,
                    child: _buildCategoriesTab(false),
                  ),
                ),
              ),
              const Divider(height: 8),
              ListTile(
                leading: const Icon(Icons.logout_outlined, color: AppColors.pastelCoral),
                title: const Text('Cerrar sesión'),
                onTap: () {
                  Navigator.pop(settingsContext);
                  widget.onLogout();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _exportDatabase(BuildContext settingsContext) async {
    try {
      final source = await LocalDbService.exportDatabase();
      final bytes = await source.readAsBytes();
      final savedPath = await FilePicker.platform.saveFile(
        dialogTitle: 'Guardar copia de la base de datos',
        fileName: 'finanzas_hogar_${DateFormat('yyyyMMdd_HHmm').format(DateTime.now())}.db',
        bytes: bytes,
      );
      if (!mounted || savedPath == null) return;
      ScaffoldMessenger.of(settingsContext).showSnackBar(
        const SnackBar(content: Text('Base de datos exportada correctamente.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(settingsContext).showSnackBar(
        SnackBar(content: Text('No se pudo exportar la base de datos: $error')),
      );
    }
  }

  Future<void> _importDatabase(BuildContext settingsContext) async {
    final selected = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['db', 'sqlite', 'sqlite3'],
      withData: true,
    );
    if (selected == null || selected.files.single.bytes == null) return;
    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: settingsContext,
      builder: (dialogContext) => AlertDialog(
        title: const Text('¿Cargar esta base de datos?'),
        content: const Text(
          'Esta acción reemplazará tus datos locales actuales. Se recomienda exportar una copia antes de continuar.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Cargar copia')),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await LocalDbService.importDatabaseBytes(selected.files.single.bytes!);
      await loadLocalData();
      if (!mounted) return;
      ScaffoldMessenger.of(settingsContext).showSnackBar(
        const SnackBar(content: Text('Base de datos cargada correctamente.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(settingsContext).showSnackBar(
        SnackBar(content: Text('No se pudo cargar la base de datos: $error')),
      );
    }
  }

  void _showBillsOrGoalsSelector() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 450),
          child: Material(
            color: Theme.of(ctx).cardColor,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '¿Qué deseas registrar?',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 16),
                  ListTile(
                    leading: CircleAvatar(
                      backgroundColor: AppColors.pastelMint.withOpacity(0.2),
                      child: const Icon(
                        Icons.savings_outlined,
                        color: AppColors.pastelMint,
                      ),
                    ),
                    title: const Text(
                      'Nueva Meta de Ahorro',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    subtitle: const Text(
                      'Fondos de viaje, emergencia, etc.',
                      style: TextStyle(fontSize: 12),
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    onTap: () {
                      Navigator.pop(ctx);
                      _showGoalDialog();
                    },
                  ),
                  const SizedBox(height: 8),
                  ListTile(
                    leading: CircleAvatar(
                      backgroundColor: AppColors.pastelHoney.withOpacity(0.2),
                      child: const Icon(
                        Icons.calendar_month_outlined,
                        color: AppColors.pastelHoney,
                      ),
                    ),
                    title: const Text(
                      'Nuevo Pago Fijo o Suscripción',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    subtitle: const Text(
                      'Internet, Netflix, alquiler, luz con día de corte',
                      style: TextStyle(fontSize: 12),
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    onTap: () {
                      Navigator.pop(ctx);
                      _showSubDialog();
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // =========================================================================
  // ESCÁNER MULTI-FOTO CON MINIATURAS Y FUSIÓN EN AZURE AI
  // =========================================================================
  void _showScanSourceSelector() {
    List<XFile> capturedPhotos = [];

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 500),
          child: Material(
            color: Theme.of(ctx).cardColor,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: StatefulBuilder(
                builder: (ctx, setM) => Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      children: [
                        Icon(Icons.auto_awesome, color: AppColors.pastelSage),
                        SizedBox(width: 8),
                        Text(
                          'Escanear Boleta (1 o varias fotos)',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Para boletas largas de supermercado, puedes tomar varias fotos continuas (arriba, medio, abajo).',
                      style: TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                    const SizedBox(height: 16),

                    // Vista previa de fotos capturadas
                    if (capturedPhotos.isNotEmpty) ...[
                      const Text(
                        'Fotos capturadas para esta boleta:',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        height: 90,
                        child: ListView.builder(
                          scrollDirection: Axis.horizontal,
                          itemCount: capturedPhotos.length,
                          itemBuilder: (ctx, i) => Stack(
                            children: [
                              Container(
                                width: 75,
                                height: 90,
                                margin: const EdgeInsets.only(right: 10),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: AppColors.pastelSage,
                                    width: 2,
                                  ),
                                  image: DecorationImage(
                                    image: FileImage(
                                      File(capturedPhotos[i].path),
                                    ),
                                    fit: BoxFit.cover,
                                  ),
                                ),
                              ),
                              Positioned(
                                top: 2,
                                right: 12,
                                child: GestureDetector(
                                  onTap: () =>
                                      setM(() => capturedPhotos.removeAt(i)),
                                  child: Container(
                                    padding: const EdgeInsets.all(3),
                                    decoration: const BoxDecoration(
                                      color: Colors.red,
                                      shape: BoxShape.circle,
                                    ),
                                    child: const Icon(
                                      Icons.close,
                                      size: 14,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],

                    // Botones para agregar fotos
                    Row(
                      children: [
                        // Tomar Foto
                        Expanded(
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(vertical: 12),
                            ),
                            icon: const Icon(Icons.camera_alt_outlined),
                            label: Text(
                              capturedPhotos.isEmpty
                                  ? 'Tomar Foto'
                                  : '+ Otra Foto',
                            ),
                            onPressed: () async {
                              final picker = ImagePicker();
                              final photo = await picker.pickImage(
                                source: ImageSource.camera,
                                imageQuality: 80,
                                maxWidth: 1400,
                              );
                              if (photo != null) {
                                setM(() => capturedPhotos.add(photo));
                              }
                            },
                          ),
                        ),
                        const SizedBox(width: 10),

                        // Galería (Multi-selección)
                        Expanded(
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(vertical: 12),
                            ),
                            icon: const Icon(Icons.photo_library_outlined),
                            label: const Text('De Galería'),
                            onPressed: () async {
                              final picker = ImagePicker();
                              final images = await picker.pickMultiImage(
                                imageQuality: 80,
                                maxWidth: 1400,
                              );
                              if (images.isNotEmpty) {
                                setM(() => capturedPhotos.addAll(images));
                              }
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),

                    // Botón Principal: Procesar con Azure AI
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.pastelSage,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        icon: const Icon(Icons.bolt),
                        label: Text(
                          capturedPhotos.isEmpty
                              ? 'Toma al menos 1 foto'
                              : 'Analizar Boleta (${capturedPhotos.length} ${capturedPhotos.length == 1 ? 'foto' : 'fotos'})',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        onPressed: capturedPhotos.isEmpty
                            ? null
                            : () {
                                Navigator.pop(ctx);
                                _processBatchScan(capturedPhotos);
                              },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _processBatchScan(List<XFile> photos) async {
    if (!mounted) return;

    // Diálogo de carga
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        content: Row(
          children: [
            const CircularProgressIndicator(color: AppColors.pastelSage),
            const SizedBox(width: 20),
            Expanded(
              child: Text(
                'Azure AI analizando y fusionando ${photos.length} ${photos.length == 1 ? 'foto' : 'fotos'}...',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );

    // Convertir todas las fotos a Base64
    List<String> base64Images = [];
    for (var photo in photos) {
      final bytes = await photo.readAsBytes();
      base64Images.add(base64Encode(bytes));
    }

    final scanResult = await ApiService.scanReceipt(base64Images);

    if (!mounted) return;
    Navigator.pop(context); // Cerrar diálogo de carga

    if (scanResult != null) {
      // Abre el modal _showTxDialog con todos los productos consolidados
      _showTxDialog(prefilledData: scanResult);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: AppColors.pastelCoral,
          content: Text('No se pudo extraer la información de las fotos.'),
        ),
      );
    }
  }

  Future<void> _pickAndScanImage(ImageSource source) async {
    final picker = ImagePicker();
    final pickedFile = await picker.pickImage(
      source: source,
      imageQuality: 80,
      maxWidth: 1400,
    );

    if (pickedFile == null) return;

    if (!mounted) return;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        content: const Row(
          children: [
            CircularProgressIndicator(color: AppColors.pastelSage),
            SizedBox(width: 20),
            Expanded(
              child: Text(
                'Azure AI analizando boleta y extrayendo productos...',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    );

    final bytes = await pickedFile.readAsBytes();
    final base64String = base64Encode(bytes);

    final scanResult = await ApiService.scanReceipt([base64String]);

    if (!mounted) return;
    Navigator.pop(context); // Cerrar diálogo de carga

    if (scanResult != null) {
      _showTxDialog(prefilledData: scanResult);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: AppColors.pastelCoral,
          content: Text(
            'No se pudo extraer información de la boleta. Intenta con una foto más clara.',
          ),
        ),
      );
    }
  }

  // =========================================================================
  // DIÁLOGOS DE REGISTRO
  // =========================================================================

  // SELECTOR AL TOCAR +: ESCANEAR CON IA O REGISTRO MANUAL
  void _showTxCreationOptionsSelector() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Material(
            color: Theme.of(ctx).cardColor,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Nuevo Movimiento',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 16),

                  // Opción 1: Escáner con IA
                  ListTile(
                    leading: CircleAvatar(
                      backgroundColor: AppColors.pastelSage.withOpacity(0.2),
                      child: const Icon(
                        Icons.camera_alt,
                        color: AppColors.pastelSage,
                      ),
                    ),
                    title: const Text(
                      'Escanear Boleta con Azure AI',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    subtitle: const Text(
                      'Toma 1 o varias fotos para autocompletar productos y total',
                      style: TextStyle(fontSize: 12),
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    onTap: () {
                      Navigator.pop(ctx);
                      _showScanSourceSelector(); // Abre el escáner multi-foto
                    },
                  ),
                  const SizedBox(height: 8),

                  // Opción 2: Registro Manual
                  ListTile(
                    leading: CircleAvatar(
                      backgroundColor: AppColors.pastelSky.withOpacity(0.2),
                      child: const Icon(
                        Icons.edit_note,
                        color: AppColors.pastelSky,
                      ),
                    ),
                    title: const Text(
                      'Registro Manual',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    subtitle: const Text(
                      'Ingresa el monto, cuenta y descripción manualmente',
                      style: TextStyle(fontSize: 12),
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    onTap: () {
                      Navigator.pop(ctx);
                      _showTxDialog(); // Abre el formulario en blanco
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // 1. DIÁLOGO DE TRANSACCIÓN (GASTO VS INGRESO + DESGLOSE DE PRODUCTOS)
  Future<void> _showTxDialog({Map<String, dynamic>? prefilledData}) async {
    final accounts = (initialData?['accounts'] as List<dynamic>?) ?? [];
    final allCategories = (initialData?['categories'] as List<dynamic>?) ?? [];
    final profile = localHouseholdProfile!;
    final members = profile['members'] as List<Map<String, dynamic>>;
    if (accounts.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Crea una cuenta antes de registrar movimientos.'),
        ),
      );
      return;
    }

    var transactionMethods = await LocalDbService.getLocalTransactionMethods();

    String selectedType = prefilledData?['transactionType'] ?? 'EXPENSE';
    int selectedAcc = accounts.any((a) => a['id'] == prefilledData?['accountId'])
        ? prefilledData!['accountId'] as int
        : accounts.first['id'];
    int? transferAccountId;
    final initialMethods = transactionMethods
        .where((m) => m['appliesTo'] == selectedType || m['appliesTo'] == 'BOTH')
        .toList();
    var selectedMethod = initialMethods.isNotEmpty
        ? initialMethods.first['name'] as String
        : 'Efectivo';

    List<dynamic> filteredCats = allCategories
        .where((c) => c['type'] == selectedType)
        .toList();
    int? selectedCat = filteredCats.any((c) => c['id'] == prefilledData?['categoryId'])
        ? prefilledData!['categoryId'] as int
        : (filteredCats.isNotEmpty ? filteredCats.first['id'] : null);

    bool isHome = false;
    final activeMemberId =
        profile['activeMemberId'] as String? ?? profile['ownerId'] as String;
    String selectedMemberId = activeMemberId;
    final isCreditCard = () => (accounts.firstWhere(
          (account) => account['id'] == selectedAcc,
        )['type'] as String? ?? '').toLowerCase().contains('crédito');
    var isInstallmentPurchase = false;
    final installmentTotalCtrl = TextEditingController(text: '1');
    final installmentPaidCtrl = TextEditingController(text: '0');
    final installmentAmountCtrl = TextEditingController();
    final selectedShareMemberIds = members
        .map((member) => member['id'] as String)
        .toSet();
    var customSplit = false;
    final customShareAmounts = <String, String>{};
    final amtCtrl = TextEditingController(
      text: prefilledData?['amount'] is num &&
              (prefilledData!['amount'] as num) > 0
          ? (prefilledData['amount'] as num).toStringAsFixed(2)
          : '',
    );
    final descCtrl = TextEditingController(
      text: prefilledData?['description'] ?? '',
    );
    final storeCtrl = TextEditingController(
      text: prefilledData?['storeName'] ?? '',
    );
    final addressCtrl = TextEditingController();
    SelectedLocation? selectedLocation;
    final pendingAttachments = <LocalAttachmentFile>[];

    List<Map<String, dynamic>> items = [];
    if (prefilledData?['items'] != null) {
      for (var it in (prefilledData!['items'] as List<dynamic>)) {
        items.add({
          'productName': it['productName'] ?? '',
          'quantity': (it['quantity'] as num?)?.toDouble() ?? 1.0,
          'unitPrice': (it['unitPrice'] as num?)?.toDouble() ?? 0.0,
          'totalPrice': (it['totalPrice'] as num?)?.toDouble() ?? 0.0,
          'categoryId': selectedCat,
        });
      }
    }

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 580),
          child: Material(
            color: Theme.of(ctx).cardColor,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            child: Padding(
              padding: EdgeInsets.only(
                top: 20,
                left: 20,
                right: 20,
                bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
              ),
              child: StatefulBuilder(
                builder: (ctx, setM) {
                  final isExpense = selectedType == 'EXPENSE';

                  double calculateItemsTotal() {
                    return items.fold(
                      0.0,
                      (sum, it) =>
                          sum + ((it['totalPrice'] as num?)?.toDouble() ?? 0.0),
                    );
                  }

                  return SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Center(
                          child: SegmentedButton<String>(
                            segments: const [
                              ButtonSegment(
                                value: 'EXPENSE',
                                label: Text('Gasto (-)'),
                                icon: Icon(
                                  Icons.arrow_upward,
                                  color: AppColors.pastelCoral,
                                  size: 18,
                                ),
                              ),
                              ButtonSegment(
                                value: 'INCOME',
                                label: Text('Ingreso (+)'),
                                icon: Icon(
                                  Icons.arrow_downward,
                                  color: AppColors.pastelMint,
                                  size: 18,
                                ),
                              ),
                            ],
                            selected: {selectedType},
                            onSelectionChanged: (s) {
                              setM(() {
                                selectedType = s.first;
                                final compatibleMethods = transactionMethods.where((m) => m['appliesTo'] == selectedType || m['appliesTo'] == 'BOTH').toList();
                                if (!compatibleMethods.any((m) => m['name'] == selectedMethod)) {
                                  selectedMethod = compatibleMethods.isNotEmpty ? compatibleMethods.first['name'] as String : 'Efectivo';
                                }
                                filteredCats = allCategories
                                    .where((c) => c['type'] == selectedType)
                                    .toList();
                                selectedCat = filteredCats.isNotEmpty
                                    ? filteredCats.first['id']
                                    : null;
                                if (!isExpense) items.clear();
                              });
                            },
                          ),
                        ),
                        const SizedBox(height: 16),

                        Row(children: [
                          Expanded(child: DropdownButtonFormField<String>(
                            value: selectedMethod,
                            decoration: const InputDecoration(labelText: 'Medio / tipo de transacción', prefixIcon: Icon(Icons.payments_outlined)),
                            items: transactionMethods.where((m) => m['appliesTo'] == selectedType || m['appliesTo'] == 'BOTH').map((m) => DropdownMenuItem<String>(value: m['name'] as String, child: Text(m['name'] as String))).toList(),
                            onChanged: (v) => setM(() { selectedMethod = v ?? selectedMethod; if (selectedMethod != 'Transferencia entre mis cuentas') transferAccountId = null; }),
                          )),
                          IconButton(tooltip: 'Agregar tipo', icon: const Icon(Icons.add_circle_outline), onPressed: () async {
                            final nameCtrl = TextEditingController();
                            final added = await showDialog<bool>(context: ctx, builder: (dialogCtx) => AlertDialog(title: const Text('Nuevo tipo de transacción'), content: TextField(controller: nameCtrl, autofocus: true, decoration: const InputDecoration(labelText: 'Nombre')), actions: [TextButton(onPressed: () => Navigator.pop(dialogCtx, false), child: const Text('Cancelar')), FilledButton(onPressed: () => Navigator.pop(dialogCtx, nameCtrl.text.trim().isNotEmpty), child: const Text('Agregar'))]));
                            if (added == true) {
                              await LocalDbService.insertLocalTransactionMethod(name: nameCtrl.text, appliesTo: 'BOTH');
                              final refreshed = await LocalDbService.getLocalTransactionMethods();
                              setM(() { transactionMethods = refreshed; selectedMethod = nameCtrl.text.trim(); });
                            }
                          }),
                        ]),
                        if (selectedMethod == 'Transferencia entre mis cuentas') ...[
                          const SizedBox(height: 10),
                          DropdownButtonFormField<int>(
                            value: transferAccountId,
                            decoration: const InputDecoration(labelText: 'Cuenta de destino', prefixIcon: Icon(Icons.account_balance_outlined)),
                            items: accounts.where((a) => a['id'] != selectedAcc).map((a) => DropdownMenuItem<int>(value: a['id'] as int, child: Text(a['name'] as String))).toList(),
                            onChanged: (v) => setM(() => transferAccountId = v),
                          ),
                        ],

                        TextField(
                          controller: amtCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                          ),
                          decoration: InputDecoration(
                            labelText: isExpense
                                ? 'Monto Total del Gasto'
                                : 'Monto Recibido',
                            prefixIcon: const Icon(Icons.attach_money),
                            hintText: '0.00',
                          ),
                        ),
                        const SizedBox(height: 10),

                        DropdownButtonFormField<int>(
                          value: selectedAcc,
                          decoration: InputDecoration(
                            labelText: isExpense
                                ? 'Cuenta de Origen (Sale dinero)'
                                : 'Cuenta de Destino (Entra dinero)',
                            prefixIcon: const Icon(Icons.credit_card),
                          ),
                          items: accounts
                              .map(
                                (a) => DropdownMenuItem<int>(
                                  value: a['id'],
                                  child: Text('${a['name']} (${a['type']})'),
                                ),
                              )
                              .toList(),
                          onChanged: (v) => setM(() {
                            selectedAcc = v!;
                            if (!isCreditCard()) isInstallmentPurchase = false;
                          }),
                        ),
                        const SizedBox(height: 10),

                        if (isExpense && isCreditCard()) ...[
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Compra en cuotas', style: TextStyle(fontWeight: FontWeight.w600)),
                            subtitle: const Text('Registra el gasto total y controla los abonos mensuales de la tarjeta.'),
                            value: isInstallmentPurchase,
                            onChanged: (value) => setM(() {
                              isInstallmentPurchase = value;
                              if (value && installmentAmountCtrl.text.isEmpty) {
                                final total = int.tryParse(installmentTotalCtrl.text) ?? 1;
                                final amount = double.tryParse(amtCtrl.text) ?? 0;
                                final rate = (accounts.firstWhere((item) => item['id'] == selectedAcc)['installmentInterestRate'] as num? ?? 0).toDouble();
                                installmentAmountCtrl.text = total > 0 ? ((amount * (1 + rate / 100)) / total).toStringAsFixed(2) : '';
                              }
                            }),
                          ),
                          if (isInstallmentPurchase)
                            Card(
                              color: AppColors.pastelHoney.withOpacity(0.10),
                              child: Padding(
                                padding: const EdgeInsets.all(12),
                                child: Column(
                                  children: [
                                    const Align(
                                      alignment: Alignment.centerLeft,
                                      child: Text('Plan de cuotas', style: TextStyle(fontWeight: FontWeight.bold)),
                                    ),
                                    const SizedBox(height: 8),
                                    Row(
                                      children: [
                                        Expanded(child: TextField(controller: installmentTotalCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Cuotas totales'))),
                                        const SizedBox(width: 8),
                                        Expanded(child: TextField(controller: installmentPaidCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Ya pagadas'))),
                                        const SizedBox(width: 8),
                                        Expanded(child: TextField(controller: installmentAmountCtrl, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Cuota aprox.'))),
                                      ],
                                    ),
                                    const SizedBox(height: 6),
                                    const Align(
                                      alignment: Alignment.centerLeft,
                                      child: Text('Puedes registrar una deuda ya iniciada: las cuotas pagadas se reflejarán como abonos históricos.', style: TextStyle(fontSize: 11, color: Colors.grey)),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          const SizedBox(height: 8),
                        ],

                        DropdownButtonFormField<int>(
                          value: selectedCat,
                          decoration: InputDecoration(
                            labelText: isExpense
                                ? 'Categoría del Gasto'
                                : 'Categoría del Ingreso',
                            prefixIcon: const Icon(Icons.category),
                          ),
                          items: filteredCats
                              .map(
                                (c) => DropdownMenuItem<int>(
                                  value: c['id'],
                                  child: Text(c['name']),
                                ),
                              )
                              .toList(),
                          onChanged: (v) => setM(() => selectedCat = v),
                        ),
                        const SizedBox(height: 10),

                        if (isExpense) ...[
                          TextField(
                            controller: storeCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Establecimiento / Tienda (Opcional)',
                              prefixIcon: Icon(Icons.storefront_outlined),
                              hintText: 'Ej: Tottus, Wong, Grifo Primax',
                            ),
                          ),
                          const SizedBox(height: 10),
                          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Expanded(child: TextField(
                              controller: addressCtrl,
                              decoration: InputDecoration(
                                labelText: 'Lugar / Dirección (Opcional)',
                                prefixIcon: Icon(Icons.location_on_outlined),
                                hintText: 'Ej: San Isidro, Av. Las Begonias',
                              ),
                            )),
                            const SizedBox(width: 8),
                            IconButton.filledTonal(
                              tooltip: 'Seleccionar en mapa',
                              icon: const Icon(Icons.map_outlined),
                              onPressed: () async {
                                final picked = await Navigator.of(ctx).push<SelectedLocation>(MaterialPageRoute(builder: (_) => LocationPickerScreen(initialLocation: selectedLocation)));
                                if (picked == null) return;
                                setM(() {
                                  selectedLocation = picked;
                                  addressCtrl.text = picked.address;
                                  if (storeCtrl.text.trim().isEmpty) storeCtrl.text = picked.name;
                                });
                              },
                            ),
                          ]),
                          const SizedBox(height: 10),
                        ] else ...[
                          TextField(
                            controller: storeCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Fuente / Pagador (Opcional)',
                              prefixIcon: Icon(Icons.business_outlined),
                              hintText: 'Ej: Empresa Empleadora, Cliente X',
                            ),
                          ),
                          const SizedBox(height: 10),
                        ],

                        TextField(
                          controller: descCtrl,
                          decoration: InputDecoration(
                            labelText: 'Detalle o Descripción',
                            prefixIcon: Icon(Icons.notes_outlined),
                            hintText: 'Ej: Compra quincenal de víveres',
                          ),
                        ),
                        const SizedBox(height: 8),
                        StatefulBuilder(
                          builder: (context, setAttachmentState) => OutlinedButton.icon(
                            onPressed: () async {
                              final selected = await showModalBottomSheet<List<LocalAttachmentFile>>(
                                context: context,
                                builder: (sheetCtx) => SafeArea(
                                  child: Wrap(children: [
                                    ListTile(
                                      leading: const Icon(Icons.camera_alt_outlined),
                                      title: const Text('Tomar foto'),
                                      onTap: () async => Navigator.pop(sheetCtx, await AttachmentService.takePhoto()),
                                    ),
                                    ListTile(
                                      leading: const Icon(Icons.upload_file_outlined),
                                      title: const Text('Elegir foto o documento'),
                                      onTap: () async => Navigator.pop(sheetCtx, await AttachmentService.pickFiles()),
                                    ),
                                  ]),
                                ),
                              );
                              if (selected == null) return;
                              pendingAttachments.addAll(selected);
                              setAttachmentState(() {});
                            },
                            icon: const Icon(Icons.attach_file),
                            label: Text(pendingAttachments.isEmpty
                                ? 'Adjuntar foto o documento'
                                : '${pendingAttachments.length} archivo(s) seleccionado(s)'),
                          ),
                        ),
                        const SizedBox(height: 8),

                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            isExpense
                                ? '🏠 Compartir como Gasto del Hogar'
                                : '🏠 Aporte al Fondo Común de la Casa',
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          value: isHome,
                          activeColor: isExpense
                              ? AppColors.pastelCoral
                              : AppColors.pastelMint,
                          onChanged: (v) => setM(() => isHome = v),
                        ),
                        if (isHome) ...[
                          const SizedBox(height: 8),
                          DropdownButtonFormField<String>(
                            value: selectedMemberId,
                            decoration: const InputDecoration(
                              labelText: '¿Quién realizó este movimiento?',
                              prefixIcon: Icon(Icons.person_outline),
                            ),
                            items: members
                                .where((member) => member['id'] == activeMemberId)
                                .map(
                                  (member) => DropdownMenuItem<String>(
                                    value: member['id'] as String,
                                    child: Text(member['name'] as String),
                                  ),
                                )
                                .toList(),
                            onChanged: (value) {
                              if (value != null) {
                                setM(() => selectedMemberId = value);
                              }
                            },
                          ),
                          if (isExpense) ...[
                            const SizedBox(height: 14),
                            const Text(
                              '¿Quiénes participan en este gasto?',
                              style: TextStyle(fontWeight: FontWeight.bold),
                            ),
                            const SizedBox(height: 4),
                            const Text(
                              'Solo estas personas asumirán una parte del gasto.',
                              style: TextStyle(fontSize: 12, color: Colors.grey),
                            ),
                            ...members.map(
                              (member) => CheckboxListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                title: Text(member['name'] as String),
                                value: selectedShareMemberIds.contains(
                                  member['id'],
                                ),
                                onChanged: (selected) {
                                  setM(() {
                                    if (selected == true) {
                                      selectedShareMemberIds.add(
                                        member['id'] as String,
                                      );
                                    } else {
                                      selectedShareMemberIds.remove(
                                        member['id'] as String,
                                      );
                                    }
                                  });
                                },
                                activeColor: AppColors.pastelLavender,
                              ),
                            ),
                            const SizedBox(height: 8),
                            SegmentedButton<String>(
                              segments: const [
                                ButtonSegment(
                                  value: 'EQUAL',
                                  label: Text('Partes iguales'),
                                ),
                                ButtonSegment(
                                  value: 'CUSTOM',
                                  label: Text('Montos acordados'),
                                ),
                              ],
                              selected: {customSplit ? 'CUSTOM' : 'EQUAL'},
                              onSelectionChanged: (selection) {
                                setM(() => customSplit = selection.first == 'CUSTOM');
                              },
                            ),
                            if (customSplit)
                              ...members
                                  .where(
                                    (member) => selectedShareMemberIds.contains(
                                      member['id'],
                                    ),
                                  )
                                  .map(
                                    (member) => Padding(
                                      padding: const EdgeInsets.only(top: 8),
                                      child: TextFormField(
                                        initialValue: customShareAmounts[
                                            member['id'] as String],
                                        keyboardType:
                                            const TextInputType.numberWithOptions(
                                              decimal: true,
                                            ),
                                        decoration: InputDecoration(
                                          labelText:
                                              'Parte de ${member['name']}',
                                          prefixIcon: const Icon(
                                            Icons.payments_outlined,
                                          ),
                                        ),
                                        onChanged: (value) =>
                                            customShareAmounts[
                                                member['id'] as String] = value,
                                      ),
                                    ),
                                  ),
                          ],
                        ],

                        if (isExpense) ...[
                          const Divider(height: 28),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '📦 Desglose de Productos',
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 14,
                                    ),
                                  ),
                                  Text(
                                    'Detalla cada producto de la boleta',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: Colors.grey,
                                    ),
                                  ),
                                ],
                              ),
                              TextButton.icon(
                                onPressed: () {
                                  setM(() {
                                    items.add({
                                      'productName': '',
                                      'quantity': 1.0,
                                      'unitPrice': 0.0,
                                      'totalPrice': 0.0,
                                      'categoryId': selectedCat,
                                    });
                                  });
                                },
                                icon: const Icon(Icons.add, size: 16),
                                label: const Text('Agregar Ítem'),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),

                          ...items.asMap().entries.map((entry) {
                            final i = entry.key;
                            final item = entry.value;
                            final expenseCats = allCategories
                                .where((c) => c['type'] == 'EXPENSE')
                                .toList();

                            return Container(
                              margin: const EdgeInsets.only(bottom: 10),
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: Theme.of(
                                  ctx,
                                ).scaffoldBackgroundColor.withOpacity(0.6),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: Colors.grey.withOpacity(0.15),
                                ),
                              ),
                              child: Column(
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: TextField(
                                          controller:
                                              TextEditingController(
                                                  text: item['productName'],
                                                )
                                                ..selection =
                                                    TextSelection.collapsed(
                                                      offset:
                                                          (item['productName']
                                                                      as String? ??
                                                                  '')
                                                              .length,
                                                    ),
                                          decoration: const InputDecoration(
                                            hintText:
                                                'Producto (Ej: Leche Gloria 1L)',
                                            isDense: true,
                                            contentPadding:
                                                EdgeInsets.symmetric(
                                                  horizontal: 10,
                                                  vertical: 8,
                                                ),
                                          ),
                                          onChanged: (v) =>
                                              item['productName'] = v,
                                        ),
                                      ),
                                      IconButton(
                                        icon: const Icon(
                                          Icons.delete_outline,
                                          size: 20,
                                          color: AppColors.pastelCoral,
                                        ),
                                        onPressed: () =>
                                            setM(() => items.removeAt(i)),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  Row(
                                    children: [
                                      Expanded(
                                        flex: 2,
                                        child: TextField(
                                          controller:
                                              TextEditingController(
                                                  text: item['quantity']
                                                      .toString(),
                                                )
                                                ..selection =
                                                    TextSelection.collapsed(
                                                      offset: item['quantity']
                                                          .toString()
                                                          .length,
                                                    ),
                                          keyboardType:
                                              const TextInputType.numberWithOptions(
                                                decimal: true,
                                              ),
                                          decoration: const InputDecoration(
                                            labelText: 'Cant.',
                                            isDense: true,
                                            contentPadding:
                                                EdgeInsets.symmetric(
                                                  horizontal: 10,
                                                  vertical: 8,
                                                ),
                                          ),
                                          onChanged: (v) {
                                            setM(() {
                                              item['quantity'] =
                                                  double.tryParse(v) ?? 1.0;
                                              item['totalPrice'] =
                                                  item['quantity'] *
                                                  item['unitPrice'];
                                            });
                                          },
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        flex: 3,
                                        child: TextField(
                                          controller:
                                              TextEditingController(
                                                  text:
                                                      (item['unitPrice']
                                                              as double)
                                                          .toStringAsFixed(2),
                                                )
                                                ..selection =
                                                    TextSelection.collapsed(
                                                      offset:
                                                          (item['unitPrice']
                                                                  as double)
                                                              .toStringAsFixed(
                                                                2,
                                                              )
                                                              .length,
                                                    ),
                                          keyboardType:
                                              const TextInputType.numberWithOptions(
                                                decimal: true,
                                              ),
                                          decoration: const InputDecoration(
                                            labelText: 'P. Unit (S/)',
                                            isDense: true,
                                            contentPadding:
                                                EdgeInsets.symmetric(
                                                  horizontal: 10,
                                                  vertical: 8,
                                                ),
                                          ),
                                          onChanged: (v) {
                                            setM(() {
                                              item['unitPrice'] =
                                                  double.tryParse(v) ?? 0.0;
                                              item['totalPrice'] =
                                                  item['quantity'] *
                                                  item['unitPrice'];
                                            });
                                          },
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        flex: 3,
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            vertical: 10,
                                            horizontal: 8,
                                          ),
                                          decoration: BoxDecoration(
                                            color: AppColors.pastelSage
                                                .withOpacity(0.1),
                                            borderRadius: BorderRadius.circular(
                                              8,
                                            ),
                                          ),
                                          child: Text(
                                            'S/ ${(item['totalPrice'] as double).toStringAsFixed(2)}',
                                            style: const TextStyle(
                                              fontWeight: FontWeight.bold,
                                              color: AppColors.pastelSage,
                                            ),
                                            textAlign: TextAlign.center,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  DropdownButtonFormField<int>(
                                    value: item['categoryId'] ?? selectedCat,
                                    isDense: true,
                                    decoration: const InputDecoration(
                                      labelText: 'Categoría del producto',
                                      contentPadding: EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 8,
                                      ),
                                    ),
                                    items: expenseCats
                                        .map(
                                          (c) => DropdownMenuItem<int>(
                                            value: c['id'],
                                            child: Text(
                                              c['name'],
                                              style: const TextStyle(
                                                fontSize: 12,
                                              ),
                                            ),
                                          ),
                                        )
                                        .toList(),
                                    onChanged: (v) => item['categoryId'] = v,
                                  ),
                                ],
                              ),
                            );
                          }),

                          if (items.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: OutlinedButton.icon(
                                onPressed: () {
                                  final total = calculateItemsTotal();
                                  amtCtrl.text = total.toStringAsFixed(2);
                                },
                                icon: const Icon(Icons.auto_awesome, size: 16),
                                label: Text(
                                  'Aplicar suma de ítems al total (S/ ${calculateItemsTotal().toStringAsFixed(2)})',
                                ),
                              ),
                            ),
                        ],

                        const SizedBox(height: 18),

                        SizedBox(
                          width: double.infinity,
                          height: 50,
                          child: ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: isExpense
                                  ? AppColors.pastelSage
                                  : AppColors.pastelMint,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            onPressed: () async {
                              final a = double.tryParse(amtCtrl.text);
                              if (a != null && a > 0) {
                                final totalInstallments = int.tryParse(installmentTotalCtrl.text) ?? 1;
                                final paidInstallments = int.tryParse(installmentPaidCtrl.text) ?? 0;
                                final installmentAmount = double.tryParse(installmentAmountCtrl.text) ?? (a / totalInstallments);
                                if (isInstallmentPurchase && (totalInstallments < 2 || paidInstallments < 0 || paidInstallments > totalInstallments || installmentAmount <= 0)) {
                                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Revisa las cuotas totales, las ya pagadas y el monto de cuota.')));
                                  return;
                                }
                                List<Map<String, dynamic>>? householdShares;
                                if (isHome && isExpense) {
                                  if (selectedShareMemberIds.isEmpty) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text(
                                          'Selecciona al menos una persona que participe en el gasto.',
                                        ),
                                      ),
                                    );
                                    return;
                                  }
                                  if (customSplit) {
                                    householdShares = [];
                                    var assigned = 0.0;
                                    for (final member in members) {
                                      final id = member['id'] as String;
                                      if (!selectedShareMemberIds.contains(id)) {
                                        continue;
                                      }
                                      final share = double.tryParse(
                                            customShareAmounts[id] ?? '',
                                          ) ??
                                          -1;
                                      if (share < 0) {
                                        ScaffoldMessenger.of(context).showSnackBar(
                                          const SnackBar(
                                            content: Text(
                                              'Indica un monto válido para cada participante.',
                                            ),
                                          ),
                                        );
                                        return;
                                      }
                                      assigned += share;
                                      householdShares.add({
                                        'memberId': id,
                                        'amount': share,
                                      });
                                    }
                                    if ((assigned - a).abs() > 0.01) {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(
                                          content: Text(
                                            'Los montos acordados deben sumar ${_format(a)}.',
                                          ),
                                        ),
                                      );
                                      return;
                                    }
                                  } else {
                                    final share = a / selectedShareMemberIds.length;
                                    householdShares = members
                                        .where(
                                          (member) => selectedShareMemberIds
                                              .contains(member['id']),
                                        )
                                        .map(
                                          (member) => {
                                            'memberId': member['id'],
                                            'amount': share,
                                          },
                                        )
                                        .toList();
                                  }
                                }
                                final account = accounts.firstWhere(
                                  (item) => item['id'] == selectedAcc,
                                );
                                if (isInstallmentPurchase && installmentAmountCtrl.text.trim().isNotEmpty) {
                                  final configuredRate = (account['installmentInterestRate'] as num? ?? 0).toDouble();
                                  if (configuredRate == 0 && totalInstallments > 1 && installmentAmount > (a / totalInstallments) + 0.005) {
                                    final inferredRate = (((installmentAmount * totalInstallments) / a) - 1) * 100;
                                    await LocalDbService.updateLocalAccountInterest(selectedAcc, inferredRate);
                                  }
                                }
                                final category = allCategories
                                    .cast<Map<String, dynamic>?>()
                                    .firstWhere(
                                      (item) => item?['id'] == selectedCat,
                                      orElse: () => null,
                                    );
                                final member = members.firstWhere(
                                  (item) => item['id'] == selectedMemberId,
                                );
                                final planId = isInstallmentPurchase ? 'cc-${DateTime.now().microsecondsSinceEpoch}' : null;
                                final purchaseDate = DateTime.now().toIso8601String().split('T')[0];
                                if (selectedMethod == 'Transferencia entre mis cuentas') {
                                  if (selectedType != 'EXPENSE' || transferAccountId == null || transferAccountId == selectedAcc) {
                                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Selecciona una cuenta de destino distinta.')));
                                    return;
                                  }
                                  final transferId = await LocalDbService.insertLocalTransfer(
                                    fromAccountId: selectedAcc,
                                    toAccountId: transferAccountId!,
                                    amount: a,
                                    date: purchaseDate,
                                    description: descCtrl.text.isEmpty ? 'Transferencia entre mis cuentas' : descCtrl.text,
                                    householdId: profile['id'] as String,
                                    memberId: selectedMemberId,
                                    paidBy: member['name'] as String,
                                    currency: account['currency'] as String? ?? 'PEN',
                                  );
                                  for (final file in pendingAttachments) {
                                    await LocalDbService.insertLocalAttachment(
                                      entityType: 'TRANSACTION',
                                      entityId: transferId,
                                      filePath: file.filePath,
                                      fileName: file.fileName,
                                      mimeType: file.mimeType,
                                    );
                                  }
                                  Navigator.pop(ctx);
                                  await loadLocalData();
                                  return;
                                }
                                final transactionId = await LocalDbService.insertLocalTransaction(
                                  accountId: selectedAcc,
                                  categoryId: selectedCat,
                                  accountName: account['name'] as String,
                                  categoryName:
                                      category?['name'] as String? ?? 'General',
                                  amount: a,
                                  type: selectedType,
                                  date: purchaseDate,
                                  description: descCtrl.text,
                                  isHouseholdExpense: isHome,
                                  householdId: profile['id'] as String,
                                  memberId: selectedMemberId,
                                  paidBy: member['name'] as String,
                                  storeName: storeCtrl.text.isNotEmpty
                                      ? storeCtrl.text
                                      : null,
                                  locationAddress: addressCtrl.text.isNotEmpty
                                      ? addressCtrl.text
                                      : null,
                                  latitude: selectedLocation?.latitude,
                                  longitude: selectedLocation?.longitude,
                                  currency:
                                      account['currency'] as String? ?? 'PEN',
                                  items: (isExpense && items.isNotEmpty)
                                      ? items
                                      : null,
                                  householdShares: householdShares,
                                  installmentPlanId: planId,
                                  installmentTotal: isInstallmentPurchase ? totalInstallments : null,
                                  installmentPaid: isInstallmentPurchase ? paidInstallments : 0,
                                  installmentAmount: isInstallmentPurchase ? installmentAmount : null,
                                  installmentStartDate: isInstallmentPurchase ? purchaseDate : null,
                                  transactionMethod: selectedMethod,
                                );
                                for (final file in pendingAttachments) {
                                  await LocalDbService.insertLocalAttachment(
                                    entityType: 'TRANSACTION',
                                    entityId: transactionId,
                                    filePath: file.filePath,
                                    fileName: file.fileName,
                                    mimeType: file.mimeType,
                                  );
                                }
                                if (isInstallmentPurchase && paidInstallments > 0) {
                                  for (var i = 1; i <= paidInstallments; i++) {
                                    await LocalDbService.insertLocalTransaction(
                                      accountId: selectedAcc,
                                      categoryId: null,
                                      accountName: account['name'] as String,
                                      categoryName: 'Abono de tarjeta',
                                      amount: installmentAmount,
                                      type: 'INCOME',
                                      date: purchaseDate,
                                      description: 'Abono histórico cuota $i/$totalInstallments • ${descCtrl.text}',
                                      isHouseholdExpense: false,
                                      householdId: profile['id'] as String,
                                      memberId: selectedMemberId,
                                      paidBy: member['name'] as String,
                                      currency: account['currency'] as String? ?? 'PEN',
                                      installmentPlanId: planId,
                                    );
                                  }
                                }
                                Navigator.pop(ctx);
                                await loadLocalData();
                              }
                            },
                            child: Text(
                              isExpense ? 'Guardar Gasto' : 'Guardar Ingreso',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 16,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  // 2. DIÁLOGO CREAR / EDITAR CUENTA
  void _showAccDialog({Map<String, dynamic>? accountToEdit}) {
    final isEditing = accountToEdit != null;
    final accountTypes = this.accountTypes;
    final activeMemberId =
        localHouseholdProfile?['activeMemberId'] as String? ??
        localHouseholdProfile?['ownerId'] as String? ??
        '';
    final isActiveHouseholdOwner =
        activeMemberId == localHouseholdProfile?['ownerId'];
    final householdMembers =
        (localHouseholdProfile?['members'] as List<dynamic>?)
            ?.cast<Map<String, dynamic>>() ??
        const <Map<String, dynamic>>[];
    if (accountTypes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Agrega un tipo de cuenta para continuar.'),
        ),
      );
      return;
    }

    final nameCtrl = TextEditingController(
      text: isEditing ? accountToEdit['name'] : '',
    );
    final balCtrl = TextEditingController(
      text: isEditing ? accountToEdit['balance'].toString() : '0.00',
    );
    int selectedTypeId = isEditing
        ? (accountToEdit['accountTypeId'] ?? accountTypes.first['id'])
        : accountTypes.first['id'];
    String selectedCurrency = isEditing
        ? (accountToEdit['currency'] ?? 'PEN')
        : 'PEN';
    bool isShared = isEditing
        ? (accountToEdit['isShared'] == 1 || accountToEdit['isShared'] == true)
        : false;
    String ownerMemberId = isEditing
        ? (accountToEdit['ownerMemberId'] as String? ?? activeMemberId)
        : activeMemberId;
    var allowHouseholdPayments = isEditing
        ? (accountToEdit['allowHouseholdPayments'] == 1 ||
              accountToEdit['allowHouseholdPayments'] == true)
        : false;
    final statementDayCtrl = TextEditingController(
      text: isEditing && accountToEdit['statementDay'] != null
          ? '${accountToEdit['statementDay']}'
          : '',
    );
    final paymentDueDayCtrl = TextEditingController(
      text: isEditing && accountToEdit['paymentDueDay'] != null
          ? '${accountToEdit['paymentDueDay']}'
          : '',
    );
    final interestRateCtrl = TextEditingController(
      text: isEditing ? '${accountToEdit['installmentInterestRate'] ?? 0}' : '0',
    );

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 550),
          child: Material(
            color: Theme.of(ctx).cardColor,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            child: Padding(
              padding: EdgeInsets.only(
                top: 20,
                left: 20,
                right: 20,
                bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
              ),
              child: StatefulBuilder(
                builder: (ctx, setM) => Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isEditing ? 'Editar Cuenta' : 'Nueva Cuenta',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 18,
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: nameCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Nombre de la cuenta',
                        prefixIcon: Icon(Icons.credit_card_outlined),
                      ),
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<int>(
                      value: selectedTypeId,
                      decoration: const InputDecoration(
                        labelText: 'Tipo de Cuenta',
                        prefixIcon: Icon(Icons.account_balance_outlined),
                      ),
                      items: accountTypes
                          .map(
                            (t) => DropdownMenuItem<int>(
                              value: t['id'],
                              child: Text(t['name']),
                            ),
                          )
                          .toList(),
                      onChanged: (v) => setM(() => selectedTypeId = v!),
                    ),
                    if ((accountTypes.firstWhere(
                              (t) => t['id'] == selectedTypeId,
                            )['name'] as String)
                        .toLowerCase()
                        .contains('crédito')) ...[
                      const SizedBox(height: 8),
                      const Text(
                        'Ciclo de facturación de la tarjeta',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: statementDayCtrl,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'Día de corte',
                                hintText: '1–31',
                                prefixIcon: Icon(Icons.event_repeat_outlined),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              controller: paymentDueDayCtrl,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'Día de pago',
                                hintText: '1–31',
                                prefixIcon: Icon(Icons.payments_outlined),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const Text(
                        'El corte separa el estado de cuenta; el día de pago es la fecha límite para evitar mora.',
                        style: TextStyle(fontSize: 11, color: Colors.grey),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: interestRateCtrl,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(
                          labelText: 'Interés por cuota (%)',
                          hintText: '0 si no aplica',
                          prefixIcon: Icon(Icons.percent_outlined),
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      value: selectedCurrency,
                      decoration: const InputDecoration(
                        labelText: 'Moneda',
                        prefixIcon: Icon(Icons.monetization_on_outlined),
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'PEN',
                          child: Text('Soles (PEN - S/)'),
                        ),
                        DropdownMenuItem(
                          value: 'USD',
                          child: Text('Dólares (USD - \$)'),
                        ),
                        DropdownMenuItem(
                          value: 'EUR',
                          child: Text('Euros (EUR - €)'),
                        ),
                      ],
                      onChanged: (v) => setM(() => selectedCurrency = v!),
                    ),
                    if (!isEditing) ...[
                      const SizedBox(height: 8),
                      TextField(
                        controller: balCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Saldo Inicial / Línea Total',
                          prefixIcon: Icon(Icons.attach_money),
                        ),
                      ),
                    ],
                    if (initialData?['household'] != null)
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text(
                          '👥 Fondo Compartido del Hogar',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        value: isShared,
                        activeColor: AppColors.pastelSage,
                        onChanged: (v) => setM(() {
                          isShared = v;
                          if (isShared) allowHouseholdPayments = true;
                          if (!isShared && ownerMemberId.isEmpty) {
                            ownerMemberId = activeMemberId;
                          }
                        }),
                      ),
                    if (!isShared && isActiveHouseholdOwner)
                      DropdownButtonFormField<String>(
                        value: ownerMemberId,
                        decoration: const InputDecoration(
                          labelText: 'Propietario de la cuenta',
                          prefixIcon: Icon(Icons.person_outline),
                        ),
                        items: householdMembers
                            .map(
                              (member) => DropdownMenuItem<String>(
                                value: member['id'] as String,
                                child: Text(member['name'] as String),
                              ),
                            )
                            .toList(),
                        onChanged: (value) {
                          if (value != null) {
                            setM(() => ownerMemberId = value);
                          }
                        },
                      ),
                    if (!isShared)
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text(
                          'Permitir recibir pagos del hogar',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                        subtitle: const Text(
                          'Otros miembros podrán elegir esta cuenta como destino, pero no verla para gastar.',
                          style: TextStyle(fontSize: 11),
                        ),
                        value: allowHouseholdPayments,
                        activeColor: AppColors.pastelLavender,
                        onChanged: (value) =>
                            setM(() => allowHouseholdPayments = value),
                      ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.pastelSage,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onPressed: () async {
                          if (nameCtrl.text.trim().isEmpty) return;
                          final typeName =
                              accountTypes.firstWhere(
                                    (t) => t['id'] == selectedTypeId,
                                  )['name']
                                  as String;
                          final isCreditAccount = typeName.toLowerCase().contains('crédito');
                          final statementDay = int.tryParse(statementDayCtrl.text);
                          final paymentDueDay = int.tryParse(paymentDueDayCtrl.text);
                          final interestRate = double.tryParse(interestRateCtrl.text.replaceAll(',', '.')) ?? 0;
                          if (isCreditAccount &&
                              ((statementDay != null && (statementDay < 1 || statementDay > 31)) ||
                                  (paymentDueDay != null && (paymentDueDay < 1 || paymentDueDay > 31)))) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Los días de corte y pago deben estar entre 1 y 31.')),
                            );
                            return;
                          }
                          if (isEditing) {
                            await LocalDbService.updateLocalAccount(
                              id: accountToEdit['id'],
                              name: nameCtrl.text.trim(),
                              accountTypeId: selectedTypeId,
                              typeName: typeName,
                              currency: selectedCurrency,
                              isShared: isShared,
                              ownerMemberId: ownerMemberId,
                              allowHouseholdPayments: allowHouseholdPayments,
                              statementDay: statementDay,
                              paymentDueDay: paymentDueDay,
                              installmentInterestRate: interestRate,
                            );
                          } else {
                            await LocalDbService.insertLocalAccount(
                              name: nameCtrl.text.trim(),
                              accountTypeId: selectedTypeId,
                              typeName: typeName,
                              initialBalance:
                                  double.tryParse(balCtrl.text) ?? 0.0,
                              currency: selectedCurrency,
                              isShared: isShared,
                              ownerMemberId: ownerMemberId,
                              allowHouseholdPayments: allowHouseholdPayments,
                              statementDay: statementDay,
                              paymentDueDay: paymentDueDay,
                              installmentInterestRate: interestRate,
                            );
                          }
                          Navigator.pop(ctx);
                          loadLocalData();
                        },
                        child: Text(
                          isEditing ? 'Actualizar Cuenta' : 'Crear Cuenta',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // 3. DIÁLOGO CREAR BIEN / PATRIMONIO
  void _showAssetDialog() {
    final nameCtrl = TextEditingController();
    final priceCtrl = TextEditingController();
    final roomCtrl = TextEditingController(text: 'Sala');
    final allCategories = categories;
    final assetCats = allCategories.where((c) => c['type'] == 'ASSET').toList();

    String selectedCategory = assetCats.isNotEmpty
        ? assetCats.first['name']
        : 'Muebles y Decoración';
    bool isShared = initialData?['household'] != null;
    final pendingAttachments = <LocalAttachmentFile>[];

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 550),
          child: Material(
            color: Theme.of(ctx).cardColor,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            child: Padding(
              padding: EdgeInsets.only(
                top: 20,
                left: 20,
                right: 20,
                bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
              ),
              child: StatefulBuilder(
                builder: (ctx, setM) => Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Registrar Bien o Patrimonio',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 18,
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: nameCtrl,
                      decoration: const InputDecoration(
                        labelText:
                            'Nombre del bien (Ej: Cama King, Smart TV 55)',
                        prefixIcon: Icon(Icons.inventory_2_outlined),
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: priceCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Valor Estimado Actual (S/)',
                        prefixIcon: Icon(Icons.attach_money),
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: roomCtrl,
                      decoration: const InputDecoration(
                        labelText:
                            'Habitación / Ubicación (Ej: Dormitorio, Sala)',
                        prefixIcon: Icon(Icons.room_preferences_outlined),
                      ),
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      value: selectedCategory,
                      decoration: const InputDecoration(
                        labelText: 'Tipo de Bien',
                        prefixIcon: Icon(Icons.category_outlined),
                      ),
                      items: assetCats
                          .map(
                            (t) => DropdownMenuItem<String>(
                              value: t['name'] as String,
                              child: Text(t['name']),
                            ),
                          )
                          .toList(),
                      onChanged: (v) => setM(() => selectedCategory = v!),
                    ),
                    const SizedBox(height: 8),
                    if (initialData?['household'] != null)
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text(
                          '👥 Bien compartido del Hogar',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                          ),
                        ),
                        value: isShared,
                        activeColor: AppColors.pastelSage,
                        onChanged: (v) => setM(() => isShared = v),
                      ),
                    OutlinedButton.icon(
                      onPressed: () async {
                        final selected = await showModalBottomSheet<List<LocalAttachmentFile>>(
                          context: ctx,
                          builder: (sheetCtx) => SafeArea(
                            child: Wrap(children: [
                              ListTile(
                                leading: const Icon(Icons.camera_alt_outlined),
                                title: const Text('Tomar foto'),
                                onTap: () async => Navigator.pop(sheetCtx, await AttachmentService.takePhoto()),
                              ),
                              ListTile(
                                leading: const Icon(Icons.upload_file_outlined),
                                title: const Text('Elegir foto o documento'),
                                onTap: () async => Navigator.pop(sheetCtx, await AttachmentService.pickFiles()),
                              ),
                            ]),
                          ),
                        );
                        if (selected != null) setM(() => pendingAttachments.addAll(selected));
                      },
                      icon: const Icon(Icons.attach_file),
                      label: Text(pendingAttachments.isEmpty ? 'Adjuntar foto o documento' : '${pendingAttachments.length} archivo(s) seleccionado(s)'),
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.pastelSage,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onPressed: () async {
                          final p = double.tryParse(priceCtrl.text) ?? 0.0;
                          if (nameCtrl.text.isNotEmpty) {
                            final assetId = await LocalDbService.insertLocalAsset(
                              name: nameCtrl.text.trim(),
                              category: selectedCategory,
                              purchasePrice: p,
                              currentEstimatedValue: p,
                              roomLocation: roomCtrl.text.trim(),
                              isShared: isShared,
                            );
                            for (final file in pendingAttachments) {
                              await LocalDbService.insertLocalAttachment(
                                entityType: 'ASSET',
                                entityId: assetId,
                                filePath: file.filePath,
                                fileName: file.fileName,
                                mimeType: file.mimeType,
                              );
                            }
                            Navigator.pop(ctx);
                            await loadLocalData();
                          }
                        },
                        child: const Text(
                          'Guardar Bien',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // 4. DIÁLOGO CREAR SUSCRIPCIÓN / PAGO FIJO (CON MONEDA DINÁMICA)
  void _showSubDialog() {
    final nameCtrl = TextEditingController();
    final amtCtrl = TextEditingController();
    final dayCtrl = TextEditingController(text: '1');
    final accounts = this.accounts;
    final expenseCategories = categories
        .where((category) => category['type'] == 'EXPENSE')
        .toList();
    if (accounts.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Crea una cuenta antes de registrar un pago fijo.'),
        ),
      );
      return;
    }

    int accId = accounts.first['id'];
    int? categoryId = expenseCategories.isEmpty
        ? null
        : expenseCategories.first['id'] as int;
    String selectedCurrency = 'PEN';
    bool variableAmount = false;
    bool autoPayment = false;
    bool reminderEnabled = true;
    final reminderDaysCtrl = TextEditingController(text: '5');

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 500),
          child: Material(
            color: Theme.of(ctx).cardColor,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            child: Padding(
              padding: EdgeInsets.only(
                top: 20,
                left: 20,
                right: 20,
                bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
              ),
              child: StatefulBuilder(
                builder: (ctx, setM) => SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Nuevo Pago Fijo o Suscripción',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 18,
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: nameCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Servicio / Gasto Fijo',
                          hintText: 'Ej: Netflix, Internet Fibra, Alquiler',
                          prefixIcon: Icon(Icons.receipt_long_outlined),
                        ),
                      ),
                      const SizedBox(height: 8),
                      SegmentedButton<bool>(
                        segments: const [
                          ButtonSegment(value: false, label: Text('Monto fijo'), icon: Icon(Icons.lock_outline)),
                          ButtonSegment(value: true, label: Text('Monto variable'), icon: Icon(Icons.tune_outlined)),
                        ],
                        selected: {variableAmount},
                        onSelectionChanged: (value) => setM(() {
                          variableAmount = value.first;
                          if (variableAmount) autoPayment = false;
                        }),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            flex: 3,
                            child: TextField(
                              controller: amtCtrl,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                              decoration: InputDecoration(
                                labelText: variableAmount ? 'Monto estimado (opcional)' : 'Monto Mensual',
                                prefixIcon: Icon(Icons.attach_money),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            flex: 2,
                            child: DropdownButtonFormField<String>(
                              initialValue: selectedCurrency,
                              decoration: const InputDecoration(
                                labelText: 'Moneda',
                              ),
                              items: const [
                                DropdownMenuItem(
                                  value: 'PEN',
                                  child: Text('Soles (S/)'),
                                ),
                                DropdownMenuItem(
                                  value: 'USD',
                                  child: Text('USD (\$)'),
                                ),
                                DropdownMenuItem(
                                  value: 'EUR',
                                  child: Text('EUR (€)'),
                                ),
                              ],
                              onChanged: (value) {
                                if (value != null) {
                                  setM(() => selectedCurrency = value);
                                }
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: dayCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Día de vencimiento (1 al 31)',
                          prefixIcon: Icon(Icons.calendar_today_outlined),
                        ),
                      ),
                      const SizedBox(height: 8),
                      DropdownButtonFormField<int>(
                        initialValue: accId,
                        decoration: const InputDecoration(
                          labelText: 'Cuenta asociada al cobro',
                          prefixIcon: Icon(Icons.credit_card),
                        ),
                        items: accounts
                            .map(
                              (account) => DropdownMenuItem<int>(
                                value: account['id'] as int,
                                child: Text(account['name'] as String),
                              ),
                            )
                            .toList(),
                        onChanged: (value) {
                          if (value != null) setM(() => accId = value);
                        },
                      ),
                      const SizedBox(height: 8),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Registrar gasto automáticamente'),
                        subtitle: const Text(
                          'Al abrir la app en o después del vencimiento. No realiza el cargo bancario.',
                        ),
                        value: autoPayment,
                        onChanged: variableAmount ? null : (value) => setM(() => autoPayment = value),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Avisarme antes del vencimiento'),
                        subtitle: const Text('Recibirás un recordatorio sin registrar ni descontar el pago.'),
                        value: reminderEnabled,
                        onChanged: (value) => setM(() => reminderEnabled = value),
                      ),
                      if (reminderEnabled)
                        TextField(
                          controller: reminderDaysCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Avisar con cuántos días de anticipación',
                            prefixIcon: Icon(Icons.notifications_active_outlined),
                            suffixText: 'días',
                          ),
                        ),
                      if (autoPayment || variableAmount) ...[
                        DropdownButtonFormField<int>(
                          initialValue: categoryId,
                          decoration: InputDecoration(
                            labelText: variableAmount ? 'Categoría del gasto' : 'Categoría del gasto automático',
                            prefixIcon: Icon(Icons.category_outlined),
                          ),
                          items: expenseCategories
                              .map(
                                (category) => DropdownMenuItem<int>(
                                  value: category['id'] as int,
                                  child: Text(category['name'] as String),
                                ),
                              )
                              .toList(),
                          onChanged: (value) {
                            setM(() => categoryId = value);
                          },
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'La notificación del vencimiento depende del permiso del sistema. Los vencimientos pendientes se registrarán al abrir la app.',
                          style: TextStyle(fontSize: 12, color: Colors.grey),
                        ),
                      ],
                      const SizedBox(height: 16),
                      SizedBox(
                        width: double.infinity,
                        height: 48,
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.pastelSage,
                            foregroundColor: Colors.white,
                          ),
                          onPressed: () async {
                            final amount = double.tryParse(amtCtrl.text) ?? 0.0;
                            final dueDay = int.tryParse(dayCtrl.text);
                            final reminderDays = int.tryParse(reminderDaysCtrl.text) ?? 5;
                            if (nameCtrl.text.trim().isEmpty ||
                                (!variableAmount && amount <= 0) ||
                                dueDay == null ||
                                dueDay < 1 ||
                                dueDay > 31 ||
                                (reminderEnabled && (reminderDays < 0 || reminderDays > 30)) ||
                                ((autoPayment || variableAmount) && categoryId == null) ||
                                (variableAmount && autoPayment)) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Completa el nombre, monto, vencimiento (1–31) y categoría del gasto automático.',
                                  ),
                                ),
                              );
                              return;
                            }

                            final selectedCategory = (autoPayment || variableAmount)
                                ? expenseCategories.firstWhere(
                                    (category) => category['id'] == categoryId,
                                  )
                                : null;
                            final nextAutomaticDate = (autoPayment || reminderEnabled)
                                ? AutomaticPaymentSchedule.formatDate(
                                    AutomaticPaymentSchedule.firstDueDateOnOrAfter(
                                      DateTime.now(),
                                      dueDay,
                                    ),
                                  )
                                : null;
                            final permission = (autoPayment || reminderEnabled)
                                ? await _requestPaymentNotificationPermission()
                                : null;
                            await LocalDbService.insertLocalSubscription(
                              name: nameCtrl.text.trim(),
                              amount: amount,
                              amountType: variableAmount ? 'VARIABLE' : 'FIXED',
                              currency: selectedCurrency,
                              dueDay: dueDay,
                              accountId: accId,
                              accountName:
                                  accounts.firstWhere(
                                        (account) => account['id'] == accId,
                                      )['name']
                                      as String,
                              isShared: initialData?['household'] != null,
                              autoPayment: autoPayment,
                              categoryId: selectedCategory?['id'] as int?,
                              categoryName:
                                  selectedCategory?['name'] as String?,
                              nextAutomaticDate: nextAutomaticDate,
                              reminderEnabled: reminderEnabled,
                              reminderDaysBefore: reminderDays,
                            );
                            if (!mounted || !ctx.mounted) return;
                            Navigator.pop(ctx);
                            await loadLocalData();
                            _showNotificationPermissionWarning(permission);
                          },
                          child: const Text(
                            'Guardar Pago Fijo',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _showSubscriptionAutomationDialog(Map<String, dynamic> subscription) {
    final expenseCategories = categories
        .where((category) => category['type'] == 'EXPENSE')
        .toList();
    var autoPayment = (subscription['autoPayment'] as int? ?? 0) == 1;
    var variableAmount = (subscription['amountType'] as String? ?? 'FIXED') == 'VARIABLE';
    var reminderEnabled = (subscription['reminderEnabled'] as int? ?? 1) == 1;
    final reminderDaysCtrl = TextEditingController(
      text: '${subscription['reminderDaysBefore'] ?? 5}',
    );
    int? categoryId =
        subscription['categoryId'] as int? ??
        (expenseCategories.isEmpty
            ? null
            : expenseCategories.first['id'] as int);

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            20,
            20,
            MediaQuery.of(ctx).viewInsets.bottom + 20,
          ),
          child: StatefulBuilder(
            builder: (ctx, setM) => SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    subscription['name'] as String,
                    style: Theme.of(ctx).textTheme.titleLarge,
                  ),
                  SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(value: false, label: Text('Monto fijo'), icon: Icon(Icons.lock_outline)),
                      ButtonSegment(value: true, label: Text('Monto variable'), icon: Icon(Icons.tune_outlined)),
                    ],
                    selected: {variableAmount},
                    onSelectionChanged: (value) => setM(() {
                      variableAmount = value.first;
                      if (variableAmount) autoPayment = false;
                    }),
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Registrar gasto automáticamente'),
                    subtitle: const Text(
                      'Al abrir la app en o después del vencimiento.',
                    ),
                    value: autoPayment,
                    onChanged: (value) => setM(() => autoPayment = value),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Avisarme antes del vencimiento'),
                    subtitle: const Text('Recibirás un recordatorio sin registrar ni descontar el pago.'),
                    value: reminderEnabled,
                    onChanged: (value) => setM(() => reminderEnabled = value),
                  ),
                  if (reminderEnabled)
                    TextField(
                      controller: reminderDaysCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Avisar con cuántos días de anticipación',
                        prefixIcon: Icon(Icons.notifications_active_outlined),
                        suffixText: 'días',
                      ),
                    ),
                  if (autoPayment) ...[
                    DropdownButtonFormField<int>(
                      initialValue: categoryId,
                      decoration: const InputDecoration(
                        labelText: 'Categoría del gasto automático',
                        prefixIcon: Icon(Icons.category_outlined),
                      ),
                      items: expenseCategories
                          .map(
                            (category) => DropdownMenuItem<int>(
                              value: category['id'] as int,
                              child: Text(category['name'] as String),
                            ),
                          )
                          .toList(),
                      onChanged: (value) {
                        setM(() => categoryId = value);
                      },
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Al activarlo, el primer gasto será en el próximo vencimiento. Si la app no se abre durante varios meses, registrará todos los vencimientos pendientes. No realiza el cargo bancario; la configuración automática queda guardada en este dispositivo.',
                      style: TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                  ],
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: () async {
                        if (autoPayment && categoryId == null) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Selecciona una categoría de gasto.',
                              ),
                            ),
                          );
                          return;
                        }
                        final selectedCategory = autoPayment
                            ? expenseCategories.firstWhere(
                                (category) => category['id'] == categoryId,
                              )
                            : null;
                        final reminderDays = int.tryParse(reminderDaysCtrl.text) ?? 5;
                        if (reminderEnabled && (reminderDays < 0 || reminderDays > 30)) {
                          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Los días de anticipación deben estar entre 0 y 30.')));
                          return;
                        }
                        final nextAutomaticDate = (autoPayment || reminderEnabled)
                            ? (subscription['nextAutomaticDate'] as String? ?? AutomaticPaymentSchedule.formatDate(AutomaticPaymentSchedule.firstDueDateOnOrAfter(DateTime.now(), subscription['dueDay'] as int)))
                            : null;
                        final permission = (autoPayment || reminderEnabled)
                            ? await _requestPaymentNotificationPermission()
                            : null;
                        await LocalDbService.updateLocalSubscriptionAutomation(
                          id: subscription['id'] as int,
                          autoPayment: autoPayment,
                          categoryId: selectedCategory?['id'] as int?,
                          categoryName: selectedCategory?['name'] as String?,
                          nextAutomaticDate: nextAutomaticDate,
                          reminderEnabled: reminderEnabled,
                          amountType: variableAmount ? 'VARIABLE' : 'FIXED',
                          reminderDaysBefore: reminderDays,
                        );
                        if (!mounted || !ctx.mounted) return;
                        Navigator.pop(ctx);
                        await loadLocalData();
                        _showNotificationPermissionWarning(permission);
                      },
                      child: const Text('Guardar configuración'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<bool?> _requestPaymentNotificationPermission() async {
    try {
      return await PaymentNotificationService.requestPermission();
    } catch (error, stackTrace) {
      debugPrint('No se pudo solicitar permiso para avisos: $error');
      debugPrintStack(stackTrace: stackTrace);
      return false;
    }
  }

  void _showNotificationPermissionWarning(bool? permissionGranted) {
    if (permissionGranted == false && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'El gasto automático quedó activado, pero el sistema no autorizó las notificaciones.',
          ),
        ),
      );
    }
  }

  // 5. DIÁLOGO CREAR META DE AHORRO (CON MONEDA DINÁMICA)
  void _showGoalDialog() {
    final nameCtrl = TextEditingController();
    final targetCtrl = TextEditingController();
    final savedCtrl = TextEditingController(text: '0.00');
    String selectedCurrency = 'PEN';

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 500),
          child: Material(
            color: Theme.of(ctx).cardColor,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            child: Padding(
              padding: EdgeInsets.only(
                top: 20,
                left: 20,
                right: 20,
                bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
              ),
              child: StatefulBuilder(
                builder: (ctx, setM) => Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Nueva Meta de Ahorro',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 18,
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: nameCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Nombre de la Meta',
                        hintText: 'Ej: Vacaciones Europa, Fondo Emergencia',
                        prefixIcon: Icon(Icons.flag_outlined),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: TextField(
                            controller: targetCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Monto Objetivo',
                              prefixIcon: Icon(Icons.attach_money),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 2,
                          child: DropdownButtonFormField<String>(
                            value: selectedCurrency,
                            decoration: const InputDecoration(
                              labelText: 'Moneda',
                            ),
                            items: const [
                              DropdownMenuItem(
                                value: 'PEN',
                                child: Text('Soles (S/)'),
                              ),
                              DropdownMenuItem(
                                value: 'USD',
                                child: Text('USD (\$)'),
                              ),
                              DropdownMenuItem(
                                value: 'EUR',
                                child: Text('EUR (€)'),
                              ),
                            ],
                            onChanged: (v) => setM(() => selectedCurrency = v!),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: savedCtrl,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Ahorro Inicial Acumulado',
                        prefixIcon: Icon(Icons.savings_outlined),
                      ),
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.pastelMint,
                          foregroundColor: Colors.white,
                        ),
                        onPressed: () async {
                          final t = double.tryParse(targetCtrl.text) ?? 0.0;
                          final s = double.tryParse(savedCtrl.text) ?? 0.0;
                          if (nameCtrl.text.isNotEmpty && t > 0) {
                            await LocalDbService.insertLocalSavingsGoal(
                              name: nameCtrl.text.trim(),
                              targetAmount: t,
                              currentSavedAmount: s,
                              currency: selectedCurrency,
                              isShared: initialData?['household'] != null,
                            );
                            Navigator.pop(ctx);
                            await loadLocalData();
                          }
                        },
                        child: const Text(
                          'Crear Meta',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _confirmDeleteCategory(Map<String, dynamic> category) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('¿Quitar categoría?'),
        content: Text(
          '“${category['name']}” dejará de aparecer como opción. Los movimientos guardados conservarán su categoría.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () async {
              await LocalDbService.deleteLocalCategory(category['id'] as int);
              if (!ctx.mounted) return;
              Navigator.pop(ctx);
              await loadLocalData();
            },
            child: const Text('Quitar'),
          ),
        ],
      ),
    );
  }

  void _confirmDeleteAccountType(Map<String, dynamic> accountType) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('¿Quitar tipo de cuenta?'),
        content: Text(
          'Se quitará “${accountType['name']}” de las opciones. No se puede quitar mientras haya cuentas que lo utilicen.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () async {
              final deleted = await LocalDbService.deleteLocalAccountType(
                accountType['id'] as int,
              );
              if (!ctx.mounted) return;
              Navigator.pop(ctx);
              if (!deleted) {
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text(
                      'No se puede quitar: hay cuentas que usan este tipo.',
                    ),
                  ),
                );
                return;
              }
              await loadLocalData();
            },
            child: const Text('Quitar'),
          ),
        ],
      ),
    );
  }

  void _showAccountTypeDialog() {
    final nameCtrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Nuevo tipo de cuenta'),
        content: TextField(
          controller: nameCtrl,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            labelText: 'Nombre',
            hintText: 'Ej: Billetera digital',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () async {
              final name = nameCtrl.text.trim();
              if (name.isEmpty) return;
              try {
                await LocalDbService.insertLocalAccountType(name);
                if (!ctx.mounted) return;
                Navigator.pop(ctx);
                await loadLocalData();
              } on StateError catch (error) {
                if (!ctx.mounted) return;
                ScaffoldMessenger.of(ctx).showSnackBar(
                  SnackBar(content: Text(error.message.toString())),
                );
              }
            },
            child: const Text('Agregar'),
          ),
        ],
      ),
    );
  }

  // 6. DIÁLOGO CREAR CATEGORÍA
  void _showCatDialog() {
    final nameCtrl = TextEditingController();
    String selectedType = 'EXPENSE';

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 500),
          child: Material(
            color: Theme.of(ctx).cardColor,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            child: Padding(
              padding: EdgeInsets.only(
                top: 20,
                left: 20,
                right: 20,
                bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
              ),
              child: StatefulBuilder(
                builder: (ctx, setM) => Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Nueva Categoría',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 18,
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: nameCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Nombre de la Categoría',
                        hintText: 'Ej: Carnes, Herramientas, Freelance',
                        prefixIcon: Icon(Icons.label_outline),
                      ),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      value: selectedType,
                      decoration: const InputDecoration(
                        labelText: 'Tipo de Categoría',
                        prefixIcon: Icon(Icons.category_outlined),
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'EXPENSE',
                          child: Text('Gasto o Producto de Boleta (-)'),
                        ),
                        DropdownMenuItem(
                          value: 'INCOME',
                          child: Text('Ingreso (+)'),
                        ),
                        DropdownMenuItem(
                          value: 'ASSET',
                          child: Text('Tipo de Patrimonio / Bien (🛋️)'),
                        ),
                      ],
                      onChanged: (v) => setM(() => selectedType = v!),
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.pastelSage,
                          foregroundColor: Colors.white,
                        ),
                        onPressed: () async {
                          if (nameCtrl.text.trim().isNotEmpty) {
                            try {
                              await LocalDbService.insertLocalCategory(
                                name: nameCtrl.text.trim(),
                                type: selectedType,
                              );
                              if (!ctx.mounted) return;
                              Navigator.pop(ctx);
                              await loadLocalData();
                            } on StateError catch (error) {
                              if (!ctx.mounted) return;
                              ScaffoldMessenger.of(ctx).showSnackBar(
                                SnackBar(
                                  content: Text(error.message.toString()),
                                ),
                              );
                            }
                          }
                        },
                        child: const Text(
                          'Guardar Categoría',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // 7. DIÁLOGO DE FILTROS AVANZADOS
  void _showFiltersModal() {
    final accounts = this.accounts;
    final categories = this.categories;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 500),
          child: Material(
            color: Theme.of(ctx).cardColor,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: StatefulBuilder(
                builder: (ctx, setM) => Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Filtros Avanzados',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        TextButton(
                          onPressed: () {
                            setM(() {
                              currentType = '';
                              filterAccountId = null;
                              filterCategoryId = null;
                              _searchCtrl.clear();
                            });
                          },
                          child: const Text('Limpiar'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),

                    const Text(
                      'Tipo de Transacción',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: Colors.grey,
                      ),
                    ),
                    const SizedBox(height: 6),
                    SegmentedButton<String>(
                      segments: const [
                        ButtonSegment(value: '', label: Text('Ambos')),
                        ButtonSegment(
                          value: 'INCOME',
                          label: Text('+ Ingresos'),
                        ),
                        ButtonSegment(
                          value: 'EXPENSE',
                          label: Text('- Gastos'),
                        ),
                      ],
                      selected: {currentType},
                      onSelectionChanged: (s) =>
                          setM(() => currentType = s.first),
                    ),
                    const SizedBox(height: 14),

                    const Text(
                      'Filtrar por Cuenta / Tarjeta',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: Colors.grey,
                      ),
                    ),
                    const SizedBox(height: 6),
                    DropdownButtonFormField<int?>(
                      value: filterAccountId,
                      decoration: const InputDecoration(
                        hintText: 'Todas las cuentas',
                        isDense: true,
                      ),
                      items: [
                        const DropdownMenuItem(
                          value: null,
                          child: Text('Todas las cuentas'),
                        ),
                        ...accounts.map(
                          (a) => DropdownMenuItem<int?>(
                            value: a['id'],
                            child: Text(a['name']),
                          ),
                        ),
                      ],
                      onChanged: (v) => setM(() => filterAccountId = v),
                    ),
                    const SizedBox(height: 14),

                    const Text(
                      'Filtrar por Categoría',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: Colors.grey,
                      ),
                    ),
                    const SizedBox(height: 6),
                    DropdownButtonFormField<int?>(
                      value: filterCategoryId,
                      decoration: const InputDecoration(
                        hintText: 'Todas las categorías',
                        isDense: true,
                      ),
                      items: [
                        const DropdownMenuItem(
                          value: null,
                          child: Text('Todas las categorías'),
                        ),
                        ...categories.map(
                          (c) => DropdownMenuItem<int?>(
                            value: c['id'],
                            child: Text(c['name']),
                          ),
                        ),
                      ],
                      onChanged: (v) => setM(() => filterCategoryId = v),
                    ),
                    const SizedBox(height: 20),

                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.pastelSage,
                          foregroundColor: Colors.white,
                        ),
                        onPressed: () {
                          Navigator.pop(ctx);
                          loadAll();
                        },
                        child: const Text(
                          'Aplicar Filtros',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // 8. DIÁLOGO CONFIRMAR ELIMINAR CUENTA
  void _confirmDeleteAccount(int accountId, String name) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('¿Eliminar cuenta?'),
        content: Text('¿Deseas eliminar "$name" de tu celular?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.pastelCoral,
              foregroundColor: Colors.white,
            ),
            onPressed: () async {
              Navigator.pop(ctx);
              await LocalDbService.deleteLocalAccount(accountId);
              loadAll();
            },
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
  }

  void _showLocalHouseholdProfile() {
    final profile = localHouseholdProfile;
    if (profile == null) return;
    final householdId = profile['id'] as String;
    final ownerId = profile['ownerId'] as String;
    var householdName = profile['name'] as String;
    var ownerName = profile['ownerName'] as String;
    var newMemberName = '';
    var members = profile['members'] as List<Map<String, dynamic>>;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => SafeArea(
          child: Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(ctx).viewInsets.bottom,
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Material(
                  color: Theme.of(ctx).cardColor,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(24),
                  ),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Perfil local y hogar',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'Este perfil y sus miembros se guardan en este dispositivo. No necesitan una cuenta.',
                          style: TextStyle(color: Colors.grey, fontSize: 12),
                        ),
                        const SizedBox(height: 18),
                        TextFormField(
                          initialValue: householdName,
                          textCapitalization: TextCapitalization.words,
                          decoration: const InputDecoration(
                            labelText: 'Nombre del hogar',
                            prefixIcon: Icon(Icons.home_outlined),
                          ),
                          onChanged: (value) => householdName = value,
                        ),
                        const SizedBox(height: 10),
                        TextFormField(
                          initialValue: ownerName,
                          textCapitalization: TextCapitalization.words,
                          decoration: const InputDecoration(
                            labelText: 'Tu nombre',
                            prefixIcon: Icon(Icons.person_outline),
                          ),
                          onChanged: (value) => ownerName = value,
                        ),
                        const SizedBox(height: 14),
                        DropdownButtonFormField<String>(
                          value: profile['activeMemberId'] as String? ?? ownerId,
                          decoration: const InputDecoration(
                            labelText: 'Persona activa en este dispositivo',
                            prefixIcon: Icon(Icons.verified_user_outlined),
                          ),
                          items: members
                              .map(
                                (member) => DropdownMenuItem<String>(
                                  value: member['id'] as String,
                                  child: Text(member['name'] as String),
                                ),
                              )
                              .toList(),
                          onChanged: (value) async {
                            if (value == null) return;
                            await LocalDbService.setActiveHouseholdMemberId(
                              value,
                            );
                            if (!ctx.mounted) return;
                            Navigator.pop(ctx);
                            await loadLocalData();
                          },
                        ),
                        const SizedBox(height: 20),
                        const Text(
                          'Personas del hogar',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 6),
                        ...members.map(
                          (member) => ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: CircleAvatar(
                              child: Text(
                                (member['name'] as String).characters.first
                                    .toUpperCase(),
                              ),
                            ),
                            title: Text(member['name'] as String),
                            subtitle: Text(
                              member['isOwner'] == 1
                                  ? 'Propietario del perfil local'
                                  : 'Miembro local',
                            ),
                            trailing: member['isOwner'] == 1
                                ? null
                                : IconButton(
                                    tooltip: 'Quitar miembro',
                                    icon: const Icon(
                                      Icons.person_remove_outlined,
                                    ),
                                    onPressed: () async {
                                      final confirmed = await showDialog<bool>(
                                        context: ctx,
                                        builder: (dialogContext) => AlertDialog(
                                          title: const Text('¿Quitar miembro?'),
                                          content: Text(
                                            '${member['name']} dejará de aparecer como opción. Los movimientos existentes conservarán su registro.',
                                          ),
                                          actions: [
                                            TextButton(
                                              onPressed: () => Navigator.pop(
                                                dialogContext,
                                                false,
                                              ),
                                              child: const Text('Cancelar'),
                                            ),
                                            FilledButton(
                                              onPressed: () => Navigator.pop(
                                                dialogContext,
                                                true,
                                              ),
                                              child: const Text('Quitar'),
                                            ),
                                          ],
                                        ),
                                      );
                                      if (confirmed != true) return;
                                      await LocalDbService.deactivateLocalHouseholdMember(
                                        member['id'] as String,
                                      );
                                      final updatedProfile =
                                          await LocalDbService.getLocalHouseholdProfile();
                                      if (!ctx.mounted) return;
                                      setModalState(() {
                                        members =
                                            updatedProfile['members']
                                                as List<Map<String, dynamic>>;
                                      });
                                      await loadLocalData();
                                    },
                                  ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                textCapitalization: TextCapitalization.words,
                                decoration: const InputDecoration(
                                  labelText: 'Agregar persona',
                                  prefixIcon: Icon(Icons.person_add_outlined),
                                ),
                                onChanged: (value) => newMemberName = value,
                              ),
                            ),
                            const SizedBox(width: 8),
                            IconButton.filledTonal(
                              tooltip: 'Agregar miembro',
                              icon: const Icon(Icons.add),
                              onPressed: () async {
                                final name = newMemberName.trim();
                                if (name.isEmpty) return;
                                await LocalDbService.insertLocalHouseholdMember(
                                  householdId: householdId,
                                  name: name,
                                );
                                final updatedProfile =
                                    await LocalDbService.getLocalHouseholdProfile();
                                if (!ctx.mounted) return;
                                setModalState(() {
                                  members =
                                      updatedProfile['members']
                                          as List<Map<String, dynamic>>;
                                  newMemberName = '';
                                });
                                await loadLocalData();
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: 18),
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton(
                            onPressed: () async {
                              if (householdName.trim().isEmpty ||
                                  ownerName.trim().isEmpty) {
                                ScaffoldMessenger.of(ctx).showSnackBar(
                                  const SnackBar(
                                    content: Text(
                                      'Indica el nombre del hogar y tu nombre.',
                                    ),
                                  ),
                                );
                                return;
                              }
                              await LocalDbService.updateLocalHouseholdProfile(
                                householdId: householdId,
                                ownerId: ownerId,
                                householdName: householdName,
                                ownerName: ownerName,
                              );
                              if (!ctx.mounted) return;
                              Navigator.pop(ctx);
                              await loadLocalData();
                            },
                            child: const Text('Guardar perfil'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // 10. MODAL EXPORTAR LOGS
  void _showExportLogModal() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 500),
          child: Material(
            color: Theme.of(ctx).cardColor,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.terminal, color: AppColors.pastelSage),
                      SizedBox(width: 8),
                      Text(
                        'Registro de Diagnóstico',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Puedes guardar el archivo de texto en tu carpeta Descargas o copiar todo el contenido.',
                    style: TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                  const SizedBox(height: 16),

                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.pastelSage,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      icon: const Icon(Icons.download),
                      label: const Text(
                        'Guardar archivo en Descargas (Download)',
                      ),
                      onPressed: () async {
                        final path = await ApiService.saveLogToDownloads();
                        Navigator.pop(ctx);
                        if (path != null) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              backgroundColor: AppColors.pastelMint,
                              content: Text('✅ Archivo guardado en:\n$path'),
                              duration: const Duration(seconds: 5),
                            ),
                          );
                        } else {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              backgroundColor: AppColors.pastelCoral,
                              content: Text(
                                'No se pudo guardar el archivo. Usa el botón de copiar.',
                              ),
                            ),
                          );
                        }
                      },
                    ),
                  ),
                  const SizedBox(height: 10),

                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.copy),
                      label: const Text('Copiar todo el texto al Portapapeles'),
                      onPressed: () {
                        Clipboard.setData(
                          ClipboardData(text: ApiService.allLogs),
                        );
                        Navigator.pop(ctx);
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              '📋 Registro completo copiado al portapapeles.',
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
