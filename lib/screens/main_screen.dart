import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:file_picker/file_picker.dart';
import 'package:open_filex/open_filex.dart';
import 'package:intl/intl.dart';
import 'package:speech_to_text/speech_to_text.dart';
import '../services/api_service.dart';
import '../services/ai_financial_assistant_service.dart';
import '../services/voice_transaction_service.dart';
import '../services/local_db_service.dart';
import '../services/financial_summary_service.dart';
import '../services/automatic_payment_schedule.dart';
import '../services/card_payment_schedule.dart';
import '../services/card_installment_calculator.dart';
import '../services/card_debt_settlement_service.dart';
import '../services/payment_notification_service.dart';
import '../services/attachment_service.dart';
import '../services/exchange_rate_service.dart';
import '../services/notion_asset_csv_import_service.dart';
import '../services/personal_debt_service.dart';
import 'dart:io';
import '../theme/app_theme.dart';
import '../widgets/animated_bank_card.dart';
import '../widgets/animated_kpi_card.dart';
import '../widgets/asset_analytics_section.dart';
import '../widgets/category_icon.dart';
import '../widgets/transaction_history_list.dart';
import 'financial_charts_screen.dart';
import 'ai_assistant_screen.dart';
import 'location_picker_screen.dart';
import 'account_detail_screen.dart';
import 'transaction_history_screen.dart';

Widget _categoryIconWidget(
  Map<String, dynamic> category, {
  double size = 18,
  Color? color,
}) => buildCategoryIcon(category, size: size, color: color);

Color _categoryAccent(String type) => switch (type) {
  'INCOME' => AppColors.pastelMint,
  'ASSET' => AppColors.pastelSky,
  _ => AppColors.pastelCoral,
};

String _formatTransactionDate(Object? value) {
  final rawDate = value as String? ?? '';
  final date = DateTime.tryParse(rawDate);
  if (date == null) return rawDate;
  final format = rawDate.contains('T') || rawDate.contains(' ')
      ? 'dd/MM/yyyy HH:mm'
      : 'dd/MM/yyyy';
  return DateFormat(format, 'es_PE').format(date);
}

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
  bool _showSettledInstallmentPlans = false;
  bool isLoading = true;

  // Datos globales
  Map<String, dynamic>? initialData;
  List<dynamic> accounts = [];
  List<dynamic> categories = [];
  List<dynamic> accountTypes = [];
  List<dynamic> transactions = [];
  List<dynamic> allTransactions = [];
  List<dynamic> assets = [];
  List<dynamic> assetLocations = [];
  List<dynamic> assetRooms = [];
  List<dynamic> subscriptions = [];
  List<dynamic> savingsGoals = [];
  List<Map<String, dynamic>> personalDebts = [];
  List<Map<String, dynamic>> householdDebts = [];
  Map<String, dynamic>? settlement;
  Map<String, dynamic>? localHouseholdProfile;
  final Set<int> _openingSubscriptionPayments = {};

  // Controladores de búsqueda y filtros locales
  final TextEditingController _searchCtrl = TextEditingController();
  final TextEditingController _assetSearchCtrl = TextEditingController();
  String _assetSearchQuery = '';
  String? _assetCategoryFilter;
  int? _assetLocationFilter;

  String currentScope = 'ALL';
  String currentType = '';
  int? filterAccountId;
  int? filterCategoryId;

  @override
  void initState() {
    super.initState();
    PaymentNotificationService.onNotificationTap = _handlePaymentNotification;
    loadLocalData().then((_) {
      if (!mounted || widget.quickAction == null) return;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _applyQuickAction(widget.quickAction!),
      );
    });
  }

  Future<void> _handlePaymentNotification(String? payload) async {
    await loadLocalData();
    if (!mounted || payload == null) return;
    if (payload.startsWith('card-payment:')) {
      await _showCardPaymentSimulator();
      return;
    }
    if (!payload.startsWith('fixed-payment:')) return;
    final id = int.tryParse(payload.substring('fixed-payment:'.length));
    if (id == null) return;
    final subscription = subscriptions.cast<Map<String, dynamic>?>().firstWhere(
      (item) => item?['id'] == id,
      orElse: () => null,
    );
    if (subscription == null) return;
    await _registerSubscriptionPayment(subscription);
  }

  DateTime _nextSubscriptionDueDate(Map<String, dynamic> subscription) {
    final today = DateTime.now();
    final dueDay = (subscription['dueDay'] as num).toInt();
    final upcomingDueDate = AutomaticPaymentSchedule.firstDueDateOnOrAfter(
      today,
      dueDay,
    );
    final scheduledDate = DateTime.tryParse(
      subscription['nextAutomaticDate'] as String? ?? '',
    );
    if (scheduledDate == null) {
      return upcomingDueDate;
    }
    if (scheduledDate.isBefore(upcomingDueDate) &&
        upcomingDueDate.difference(scheduledDate).inDays > 31) {
      return upcomingDueDate;
    }
    return scheduledDate;
  }

  Map<String, dynamic>? _subscriptionPaymentForDueDate(
    int subscriptionId,
    DateTime dueDate,
  ) {
    final dueDateString = AutomaticPaymentSchedule.formatDate(dueDate);
    for (final raw in allTransactions) {
      final transaction = Map<String, dynamic>.from(raw as Map);
      if (transaction['type'] == 'EXPENSE' &&
          transaction['subscriptionId'] == subscriptionId &&
          transaction['subscriptionDueDate'] == dueDateString) {
        return transaction;
      }
    }
    return null;
  }

  List<Map<String, dynamic>> _subscriptionPaymentHistory(int subscriptionId) {
    final payments = allTransactions
        .map((raw) => Map<String, dynamic>.from(raw as Map))
        .where(
          (transaction) =>
              transaction['type'] == 'EXPENSE' &&
              transaction['subscriptionId'] == subscriptionId,
        )
        .toList();
    payments.sort(
      (first, second) =>
          (second['date'] as String).compareTo(first['date'] as String),
    );
    return payments;
  }

  Future<void> _registerSubscriptionPayment(
    Map<String, dynamic> subscription,
  ) async {
    final subscriptionId = subscription['id'] as int;
    if (!_openingSubscriptionPayments.add(subscriptionId)) return;
    try {
      final dueDate = _nextSubscriptionDueDate(subscription);
      final existingPayment = _subscriptionPaymentForDueDate(
        subscriptionId,
        dueDate,
      );
      if (existingPayment != null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Este vencimiento ya figura pagado.')),
          );
        }
        return;
      }
      final dueDateLabel = DateFormat('dd/MM/yyyy').format(dueDate);
      await _showTxDialog(
        prefilledData: {
          'transactionType': 'EXPENSE',
          'accountId': subscription['accountId'],
          'categoryId': subscription['categoryId'],
          'amount': (subscription['amount'] as num?)?.toDouble() ?? 0,
          'currency': subscription['currency'] as String? ?? 'PEN',
          'date': DateFormat('yyyy-MM-dd').format(DateTime.now()),
          'storeName': subscription['name'],
          'description':
              'Pago de ${subscription['name']} • Vencimiento $dueDateLabel',
          'isHousehold': subscription['isShared'],
          'subscriptionId': subscriptionId,
          'subscriptionDueDate': AutomaticPaymentSchedule.formatDate(dueDate),
        },
      );
    } finally {
      _openingSubscriptionPayments.remove(subscriptionId);
    }
  }

  Future<void> _linkExistingSubscriptionPayment(
    Map<String, dynamic> subscription,
  ) async {
    final subscriptionId = subscription['id'] as int;
    if (!_openingSubscriptionPayments.add(subscriptionId)) return;
    try {
      final dueDate = _nextSubscriptionDueDate(subscription);
      if (_subscriptionPaymentForDueDate(subscriptionId, dueDate) != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Este vencimiento ya figura pagado.')),
        );
        return;
      }

      final expenses = await LocalDbService.getLocalTransactions(
        type: 'EXPENSE',
      );
      if (!mounted) return;
      final availableExpenses = expenses
          .where(
            (expense) =>
                expense['subscriptionId'] == null &&
                expense['transferId'] == null,
          )
          .toList();
      final selectedExpense = await _showExistingSubscriptionExpensePicker(
        expenses: availableExpenses,
        dueDate: dueDate,
      );
      if (selectedExpense == null || !mounted) return;

      final expenseDate = DateTime.tryParse(
        selectedExpense['date'] as String? ?? '',
      );
      final expenseDateLabel = expenseDate == null
          ? selectedExpense['date'] as String? ?? 'fecha desconocida'
          : DateFormat('dd/MM/yyyy').format(expenseDate);
      final selectedDescription = (selectedExpense['description'] as String?)
          ?.trim();
      final selectedStoreName = (selectedExpense['storeName'] as String?)
          ?.trim();
      final selectedCategory = (selectedExpense['category'] as String?)?.trim();
      final expenseTitle = selectedDescription?.isNotEmpty == true
          ? selectedDescription!
          : selectedStoreName?.isNotEmpty == true
          ? selectedStoreName!
          : selectedCategory?.isNotEmpty == true
          ? selectedCategory!
          : 'Gasto';
      final expenseAmountLabel = _format(
        selectedExpense['amount'] as num? ?? 0,
        selectedExpense['currency'] as String? ?? 'PEN',
      );
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Vincular gasto al vencimiento'),
          content: Text(
            'El gasto "$expenseTitle" por $expenseAmountLabel, del '
            '$expenseDateLabel, se asociará al vencimiento del '
            '${DateFormat('dd/MM/yyyy').format(dueDate)}. No se creará otro gasto.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Vincular'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;

      await LocalDbService.linkExistingExpenseToSubscription(
        transactionId: selectedExpense['id'] as int,
        subscriptionId: subscriptionId,
        dueDate: AutomaticPaymentSchedule.formatDate(dueDate),
      );
      await loadLocalData();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Gasto vinculado a la suscripción.')),
        );
      }
    } on StateError catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(error.toString().replaceFirst('Bad state: ', '')),
          ),
        );
      }
    } finally {
      _openingSubscriptionPayments.remove(subscriptionId);
    }
  }

  Future<Map<String, dynamic>?> _showExistingSubscriptionExpensePicker({
    required List<Map<String, dynamic>> expenses,
    required DateTime dueDate,
  }) {
    var searchQuery = '';
    return showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      builder: (_) => StatefulBuilder(
        builder: (sheetContext, setSheetState) {
          final normalizedQuery = searchQuery.trim().toLowerCase();
          final filteredExpenses = expenses.where((expense) {
            if (normalizedQuery.isEmpty) return true;
            final searchable = [
              expense['description'],
              expense['storeName'],
              expense['category'],
              expense['account'],
              expense['date'],
              expense['amount'],
            ].whereType<Object>().join(' ').toLowerCase();
            return searchable.contains(normalizedQuery);
          }).toList();

          return SafeArea(
            child: SizedBox(
              height: MediaQuery.sizeOf(sheetContext).height * 0.78,
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  16,
                  16,
                  16,
                  MediaQuery.viewInsetsOf(sheetContext).bottom + 16,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Vincular gasto existente',
                      style: Theme.of(sheetContext).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Se asociará al vencimiento del '
                      '${DateFormat('dd/MM/yyyy').format(dueDate)}.',
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      autofocus: false,
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search),
                        labelText: 'Buscar gasto',
                      ),
                      onChanged: (value) {
                        setSheetState(() => searchQuery = value);
                      },
                    ),
                    const SizedBox(height: 8),
                    Expanded(
                      child: filteredExpenses.isEmpty
                          ? Center(
                              child: Text(
                                expenses.isEmpty
                                    ? 'No hay gastos disponibles para vincular.'
                                    : 'No se encontraron gastos.',
                                textAlign: TextAlign.center,
                              ),
                            )
                          : ListView.builder(
                              itemCount: filteredExpenses.length,
                              itemBuilder: (context, index) {
                                final expense = filteredExpenses[index];
                                final description =
                                    (expense['description'] as String?)?.trim();
                                final storeName =
                                    (expense['storeName'] as String?)?.trim();
                                final category =
                                    (expense['category'] as String?)?.trim();
                                final title = description?.isNotEmpty == true
                                    ? description!
                                    : storeName?.isNotEmpty == true
                                    ? storeName!
                                    : category?.isNotEmpty == true
                                    ? category!
                                    : 'Gasto';
                                final dateLabel = _formatTransactionDate(
                                  expense['date'],
                                );
                                final currency =
                                    expense['currency'] as String? ?? 'PEN';
                                final subtitleParts = [
                                  dateLabel,
                                  if (category?.isNotEmpty == true) category,
                                  if ((expense['account'] as String?)
                                          ?.isNotEmpty ==
                                      true)
                                    expense['account'] as String,
                                ];

                                return ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  title: Text(
                                    title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  subtitle: Text(
                                    subtitleParts.join(' • '),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  trailing: Text(
                                    _format(
                                      expense['amount'] as num? ?? 0,
                                      currency,
                                    ),
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  onTap: () =>
                                      Navigator.pop(sheetContext, expense),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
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

  void _openFinancialCharts({
    bool showAssets = false,
    String? initialAssetCategory,
    int? initialAssetLocationId,
  }) {
    if (isLoading) return;
    final chartTransactions = allTransactions
        .where((transaction) {
          final isHousehold =
              transaction['isHousehold'] == true ||
              transaction['isHousehold'] == 1;
          return currentScope == 'ALL' ||
              (currentScope == 'HOUSEHOLD' && isHousehold) ||
              (currentScope == 'PERSONAL' && !isHousehold);
        })
        .map((transaction) => Map<String, dynamic>.from(transaction))
        .toList();

    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('Gráficos')),
          body: FinancialChartsScreen(
            accounts: accounts.cast<Map<String, dynamic>>(),
            transactions: chartTransactions,
            assets: assets
                .map((asset) => Map<String, dynamic>.from(asset as Map))
                .toList(),
            assetLocations: assetLocations
                .map((location) => Map<String, dynamic>.from(location as Map))
                .toList(),
            initialSection: showAssets ? 'ASSETS' : 'CASHFLOW',
            initialCategory: initialAssetCategory,
            initialLocationId: initialAssetLocationId,
          ),
        ),
      ),
    );
  }

  Future<void> _openAiAssistant() async {
    if (isLoading) return;

    if (!await AiFinancialAssistantService.hasConsent()) {
      if (!mounted) return;
      final accepted = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Asistente financiero con IA'),
          content: const SingleChildScrollView(
            child: Text(
              'Para responder consultas personalizadas, la app enviará tu '
              'pregunta y un contexto financiero reducido a Groq a través de '
              'la API autenticada. El contexto puede incluir movimientos '
              'recientes (fecha, importe, categoría y comercio), saldos y tipo '
              'de cuentas, categoría y valor de bienes, nombres e importes de '
              'pagos fijos y metas, y montos/estado/fechas de deudas. No se envían '
              'contraseñas, tokens, ubicaciones, descripciones de movimientos, '
              'identificadores ni nombres de miembros. El historial de chat '
              'no se persiste en la app. Consulta las políticas de Groq sobre '
              'el tratamiento y retención de solicitudes. Los gráficos se '
              'calculan localmente. '
              'Puedes revocar el permiso desde el asistente; revocarlo no '
              'retira información ya enviada al proveedor.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Ahora no'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Acepto y continuar'),
            ),
          ],
        ),
      );
      if (accepted != true) return;
      await AiFinancialAssistantService.setConsent(true);
    }

    if (!mounted) return;
    final scopedTransactions = allTransactions
        .cast<Map<String, dynamic>>()
        .where((transaction) {
          final isHousehold =
              transaction['isHousehold'] == true ||
              transaction['isHousehold'] == 1;
          return currentScope == 'ALL' ||
              (currentScope == 'HOUSEHOLD' && isHousehold) ||
              (currentScope == 'PERSONAL' && !isHousehold);
        })
        .map(Map<String, dynamic>.from)
        .toList();

    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => AiAssistantScreen(
          transactions: scopedTransactions,
          accounts: accounts.cast<Map<String, dynamic>>(),
          assets: assets.cast<Map<String, dynamic>>(),
          subscriptions: subscriptions.cast<Map<String, dynamic>>(),
          savingsGoals: savingsGoals.cast<Map<String, dynamic>>(),
          debts: personalDebts,
          scope: currentScope,
          onRevokeConsent: () async {
            await AiFinancialAssistantService.setConsent(false);
            if (mounted) Navigator.of(context).pop();
          },
        ),
      ),
    );
  }

  @override
  void dispose() {
    PaymentNotificationService.onNotificationTap = null;
    _searchCtrl.dispose();
    _assetSearchCtrl.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant MainScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.quickAction != null &&
        widget.quickAction != oldWidget.quickAction) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _applyQuickAction(widget.quickAction!),
      );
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
      final activeMemberId = await LocalDbService.getActiveHouseholdMemberId(
        localProfile,
      );
      localProfile['activeMemberId'] = activeMemberId;
      final localAccounts = await LocalDbService.getLocalAccountsForMember(
        activeMemberId,
      );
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
      final localAssetLocations = await LocalDbService.getLocalAssetLocations();
      final localAssetRooms = await LocalDbService.getLocalAssetRooms();
      final localSubscriptions = await LocalDbService.getLocalSubscriptions();
      try {
        await PaymentNotificationService.synchronize(localSubscriptions);
        await PaymentNotificationService.synchronizeCardPayments(localAccounts);
      } catch (error, stackTrace) {
        debugPrint('No se pudieron programar los avisos: $error');
        debugPrintStack(stackTrace: stackTrace);
        notificationError = error.toString();
      }
      final localSavingsGoals = await LocalDbService.getLocalSavingsGoals();
      final localPersonalDebts = await LocalDbService.getLocalPersonalDebts();
      final reimbursementsByExpense = {
        for (final debt in localPersonalDebts)
          if (debt['expenseTransactionId'] != null)
            debt['expenseTransactionId']: debt,
      };
      final month = DateFormat('yyyy-MM').format(DateTime.now());
      final monthlyTransactions = visibleTransactions
          .where(
            (transaction) => (transaction['date'] as String).startsWith(month),
          )
          .toList();
      final householdMembers =
          localProfile['members'] as List<Map<String, dynamic>>;
      final activeMember = householdMembers.firstWhere(
        (member) => member['id'] == activeMemberId,
        orElse: () => {'name': localProfile['ownerName']},
      );
      final localSettlement = await LocalDbService.getLocalHouseholdSettlement(
        householdProfile: localProfile,
      );
      final localHouseholdDebts = await LocalDbService.getLocalHouseholdDebts(
        householdProfile: localProfile,
      );
      final liquidBalancesByCurrency = <String, num>{};
      for (final account in localAccounts) {
        final isCredit = (account['type'] as String? ?? '')
            .toLowerCase()
            .contains('crédito');
        final available =
            account['availableForUse'] == null ||
            account['availableForUse'] == 1 ||
            account['availableForUse'] == true;
        if (isCredit || !available) continue;
        final currency = account['currency'] as String? ?? 'PEN';
        liquidBalancesByCurrency[currency] =
            (liquidBalancesByCurrency[currency] ?? 0) +
            (account['balance'] as num);
      }
      Map<String, num> monthlyTotalsByCurrency(String type) {
        final totals = <String, num>{};
        for (final transaction in monthlyTransactions.where(
          (transaction) =>
              transaction['type'] == type &&
              transaction['transferId'] == null &&
              transaction['transactionMethod'] != 'Pago de tarjeta' &&
              transaction['category'] != 'Pago de tarjeta' &&
              transaction['category'] != 'Abono de tarjeta',
        )) {
          final account = localAccounts.firstWhere(
            (account) => account['id'] == transaction['accountId'],
            orElse: () => {'currency': transaction['currency'] ?? 'PEN'},
          );
          final currency = account['currency'] as String? ?? 'PEN';
          final amount =
              (transaction['accountAmount'] as num?) ??
              (transaction['amount'] as num);
          totals[currency] = (totals[currency] ?? 0) + amount;
        }
        return totals;
      }

      final creditCardDebtsByCurrency =
          FinancialSummaryService.calculateCreditCardDebtByTransactionCurrency(
            accounts: localAccounts,
            transactions: visibleTransactions.toList(),
          );
      final localSummary = {
        'liquidBalance': localAccounts
            .where(
              (account) =>
                  !(account['type'] as String).toLowerCase().contains(
                    'crédito',
                  ) &&
                  (account['availableForUse'] == null ||
                      account['availableForUse'] == 1 ||
                      account['availableForUse'] == true),
            )
            .fold<num>(
              0,
              (total, account) => total + (account['balance'] as num),
            ),
        'creditCardDebt': FinancialSummaryService.calculateCreditCardDebt(
          accounts: localAccounts,
          transactions: visibleTransactions.toList(),
        ),
        'liquidBalancesByCurrency': liquidBalancesByCurrency,
        'creditCardDebtsByCurrency': creditCardDebtsByCurrency,
        'totalAssetsValue': localAssets.fold<num>(
          0,
          (total, asset) => total + (asset['currentEstimatedValue'] as num),
        ),
        'monthlyIncomeByCurrency': monthlyTotalsByCurrency('INCOME'),
        'monthlyExpenseByCurrency': monthlyTotalsByCurrency('EXPENSE'),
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
              'linkedReimbursement': reimbursementsByExpense[transaction['id']],
              'isHousehold':
                  transaction['isHousehold'] == 1 ||
                  transaction['isHousehold'] == true,
              'isHouseholdShared':
                  transaction['isHouseholdShared'] == 1 ||
                  transaction['isHouseholdShared'] == true,
            },
          )
          .toList();
      this.allTransactions = visibleTransactions
          .map(
            (transaction) => {
              ...transaction,
              'linkedReimbursement': reimbursementsByExpense[transaction['id']],
            },
          )
          .toList();
      assets = localAssets
          .map(
            (asset) => {
              ...asset,
              'isShared': asset['isShared'] == 1 || asset['isShared'] == true,
            },
          )
          .toList();
      assetLocations = localAssetLocations;
      assetRooms = localAssetRooms;
      subscriptions = localSubscriptions;
      savingsGoals = localSavingsGoals;
      personalDebts = localPersonalDebts;
      householdDebts = localHouseholdDebts;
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

  String _formatCurrencyTotals(Object? rawTotals) {
    if (rawTotals is! Map) return _format(0);
    final totals =
        rawTotals.entries
            .where((entry) => entry.value is num && (entry.value as num) != 0)
            .toList()
          ..sort((a, b) => a.key.toString().compareTo(b.key.toString()));
    if (totals.isEmpty) return _format(0);
    return totals
        .map((entry) => _format(entry.value as num, entry.key as String))
        .join(' · ');
  }

  void _showTransactionDetail(Map<String, dynamic> transaction) {
    final rawItems = transaction['itemsJson'] as String?;
    final items = rawItems == null
        ? <dynamic>[]
        : jsonDecode(rawItems) as List<dynamic>;
    final isIncome =
        transaction['type'] == 'INCOME' ||
        transaction['type'] == 'REIMBURSEMENT';
    final isReimbursement = transaction['type'] == 'REIMBURSEMENT';
    final isCardPayment =
        transaction['transactionMethod'] == 'Pago de tarjeta' ||
        transaction['category'] == 'Pago de tarjeta' ||
        transaction['category'] == 'Abono de tarjeta';
    final isTransfer = transaction['transferId'] != null && !isCardPayment;
    final rawLinkedReimbursement = transaction['linkedReimbursement'];
    final linkedReimbursement = rawLinkedReimbursement is Map
        ? rawLinkedReimbursement
        : null;
    final reimbursementTotal =
        (linkedReimbursement?['amount'] as num?)?.toDouble() ?? 0;
    final reimbursementPaid =
        (linkedReimbursement?['paidAmount'] as num?)?.toDouble() ?? 0;
    final reimbursementRemaining = (reimbursementTotal - reimbursementPaid)
        .clamp(0, reimbursementTotal)
        .toDouble();
    final currency = transaction['currency'] as String? ?? 'PEN';
    final reimbursementCurrency =
        linkedReimbursement?['currency'] as String? ?? currency;
    final reimbursementStatus = reimbursementRemaining <= 0.005
        ? 'Reembolsado ${_format(reimbursementTotal, reimbursementCurrency)}'
        : '${reimbursementPaid > 0 ? 'Recibido ${_format(reimbursementPaid, reimbursementCurrency)} • ' : ''}Pendiente ${_format(reimbursementRemaining, reimbursementCurrency)}';
    final accountCurrency =
        accounts.cast<Map<String, dynamic>>().firstWhere(
              (account) => account['id'] == transaction['accountId'],
              orElse: () => {'currency': currency},
            )['currency']
            as String? ??
        currency;
    final displayAmount = isTransfer || isCardPayment
        ? transaction['accountAmount'] as num? ?? transaction['amount'] as num
        : transaction['amount'] as num;
    final displayCurrency = isTransfer || isCardPayment
        ? accountCurrency
        : currency;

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
                  '${isCardPayment ? (isIncome ? '+' : '-') : (isIncome ? '+' : '-')}${_format(displayAmount, displayCurrency)}',
                  style: TextStyle(
                    color: isCardPayment
                        ? AppColors.pastelHoney
                        : isTransfer
                        ? AppColors.pastelLavender
                        : isIncome
                        ? AppColors.pastelMint
                        : AppColors.pastelCoral,
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                if (transaction['exchangeRate'] != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    'Tipo de cambio ${transaction['exchangeRateSource'] == 'DAILY' ? 'del día' : 'manual'}: 1 $currency = ${transaction['exchangeRate']} $accountCurrency',
                    style: Theme.of(ctx).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    isTransfer
                        ? 'Monto de la transferencia: ${_format(transaction['amount'] as num, currency)}'
                        : 'Aplicado: ${_format(transaction['accountAmount'] as num? ?? transaction['amount'] as num, accountCurrency)}',
                    style: Theme.of(ctx).textTheme.bodySmall,
                  ),
                  if (transaction['exchangeRateSource'] == 'DAILY' &&
                      transaction['exchangeRateProvider'] != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      'Fuente: ${transaction['exchangeRateProvider']}',
                      style: Theme.of(ctx).textTheme.bodySmall,
                    ),
                    if (transaction['exchangeRateDate'] != null)
                      Text(
                        'Cotización efectiva: ${transaction['exchangeRateDate']}',
                        style: Theme.of(ctx).textTheme.bodySmall,
                      ),
                  ],
                ],
                const Divider(height: 24),
                FutureBuilder<List<Map<String, dynamic>>>(
                  future: LocalDbService.getLocalAttachments(
                    entityType: 'TRANSACTION',
                    entityId: transaction['id'] as int,
                  ),
                  builder: (context, snapshot) {
                    final attachments =
                        snapshot.data ?? const <Map<String, dynamic>>[];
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
                                await _addAttachments(
                                  'TRANSACTION',
                                  transaction['id'] as int,
                                );
                                if (ctx.mounted) Navigator.pop(ctx);
                                if (mounted)
                                  _showTransactionDetail(transaction);
                              },
                              icon: const Icon(Icons.attach_file),
                              label: const Text('Adjuntar'),
                            ),
                          ],
                        ),
                        ...attachments.map(
                          (file) => ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(
                              _isImageAttachment(file)
                                  ? Icons.image_outlined
                                  : Icons.description_outlined,
                            ),
                            title: Text(file['fileName'] as String),
                            onTap: () => _viewAttachment(file),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: 'Ver archivo',
                                  icon: const Icon(Icons.visibility_outlined),
                                  onPressed: () => _viewAttachment(file),
                                ),
                                IconButton(
                                  tooltip: 'Eliminar archivo',
                                  icon: const Icon(Icons.delete_outline),
                                  onPressed: () async {
                                    await LocalDbService.deleteLocalAttachment(
                                      file['id'] as int,
                                    );
                                    if (ctx.mounted) Navigator.pop(ctx);
                                    if (mounted) {
                                      _showTransactionDetail(transaction);
                                    }
                                  },
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
                _transactionDetailRow(
                  'Fecha',
                  _formatTransactionDate(transaction['date']),
                ),
                _transactionDetailRow(
                  'Tipo',
                  isCardPayment
                      ? 'Pago de tarjeta'
                      : isTransfer
                      ? 'Transferencia entre cuentas propias'
                      : isReimbursement
                      ? 'Reembolso'
                      : isIncome
                      ? 'Ingreso'
                      : 'Gasto',
                ),
                if (linkedReimbursement != null)
                  _transactionDetailRow(
                    'Reembolso',
                    '${linkedReimbursement['creditorName']} • $reimbursementStatus',
                  ),
                _transactionDetailRow('Categoría', transaction['category']),
                _transactionDetailRow(
                  'Medio',
                  transaction['transactionMethod'],
                ),
                _transactionDetailRow(
                  'Cuenta / tarjeta',
                  transaction['account'],
                ),
                _transactionDetailRow(
                  'Cuenta relacionada',
                  transaction['transferAccountId'],
                ),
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
                const SizedBox(height: 12),
                Row(
                  children: [
                    if (transaction['transferId'] == null &&
                        transaction['reimbursementDebtId'] == null &&
                        !isReimbursement &&
                        !isCardPayment)
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () {
                            Navigator.pop(ctx);
                            if (mounted) {
                              _showTxDialog(
                                prefilledData: Map<String, dynamic>.from(
                                  transaction,
                                ),
                              );
                            }
                          },
                          icon: const Icon(Icons.edit_outlined),
                          label: const Text('Editar'),
                        ),
                      ),
                    if (transaction['transferId'] == null &&
                        transaction['reimbursementDebtId'] == null &&
                        !isReimbursement &&
                        !isCardPayment)
                      const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.tonalIcon(
                        style: FilledButton.styleFrom(
                          foregroundColor: AppColors.pastelCoral,
                        ),
                        onPressed: () async {
                          final linkedDescription =
                              transaction['transferId'] != null
                              ? transaction['reimbursementDebtId'] != null
                                    ? 'La transferencia completa se eliminará, se corregirán los saldos de ambas cuentas y el abono volverá a quedar pendiente en la deuda.'
                                    : 'La transferencia completa se eliminará y se corregirán los saldos de ambas cuentas.'
                              : transaction['installmentPlanId'] != null &&
                                    transaction['type'] == 'EXPENSE'
                              ? 'También se eliminarán los abonos registrados para este plan y se corregirá el saldo de la cuenta.'
                              : transaction['reimbursementDebtId'] != null &&
                                    transaction['type'] == 'EXPENSE'
                              ? 'El saldo de la cuenta se corregirá y el abono volverá a quedar pendiente en la deuda.'
                              : isReimbursement
                              ? (transaction['reimbursementDebtId'] != null
                                    ? 'El saldo de la cuenta se corregirá y el monto volverá a quedar pendiente en la deuda.'
                                    : 'El saldo de la cuenta se corregirá automáticamente.')
                              : 'El saldo de la cuenta y la división del hogar se recalcularán automáticamente.';
                          final confirmed = await showDialog<bool>(
                            context: context,
                            builder: (dialogContext) => AlertDialog(
                              title: const Text('¿Eliminar movimiento?'),
                              content: Text(
                                'Esta acción no se puede deshacer. $linkedDescription',
                              ),
                              actions: [
                                TextButton(
                                  onPressed: () =>
                                      Navigator.pop(dialogContext, false),
                                  child: const Text('Cancelar'),
                                ),
                                FilledButton(
                                  style: FilledButton.styleFrom(
                                    backgroundColor: AppColors.pastelCoral,
                                  ),
                                  onPressed: () =>
                                      Navigator.pop(dialogContext, true),
                                  child: const Text('Eliminar'),
                                ),
                              ],
                            ),
                          );
                          if (confirmed != true) return;
                          await LocalDbService.deleteLocalTransaction(
                            transaction['id'] as int,
                          );
                          if (!ctx.mounted) return;
                          Navigator.pop(ctx);
                          await loadLocalData();
                        },
                        icon: const Icon(Icons.delete_outline),
                        label: const Text('Eliminar'),
                      ),
                    ),
                  ],
                ),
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
              onTap: () async =>
                  Navigator.pop(ctx, await AttachmentService.takePhoto()),
            ),
            ListTile(
              leading: const Icon(Icons.upload_file_outlined),
              title: const Text('Elegir foto o documento'),
              onTap: () async =>
                  Navigator.pop(ctx, await AttachmentService.pickFiles()),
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

  bool _isImageAttachment(Map<String, dynamic> attachment) {
    final mimeType = attachment['mimeType'] as String? ?? '';
    final fileName = attachment['fileName'] as String? ?? '';
    final extension = fileName.split('.').last.toLowerCase();
    return mimeType.startsWith('image/') ||
        const {'jpg', 'jpeg', 'png'}.contains(extension);
  }

  Future<void> _viewAttachment(Map<String, dynamic> attachment) async {
    final filePath = attachment['filePath'] as String?;
    if (filePath == null || !await File(filePath).exists()) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('El archivo adjunto no está disponible.')),
        );
      }
      return;
    }

    if (_isImageAttachment(attachment)) {
      if (!mounted) return;
      final fileName = attachment['fileName'] as String? ?? 'Imagen adjunta';
      await showDialog<void>(
        context: context,
        builder: (ctx) => Dialog(
          child: SizedBox(
            width: MediaQuery.sizeOf(ctx).width * 0.9,
            height: MediaQuery.sizeOf(ctx).height * 0.8,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.only(left: 16, top: 8, right: 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          fileName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(ctx).textTheme.titleMedium,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Cerrar',
                        onPressed: () => Navigator.pop(ctx),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: InteractiveViewer(
                    child: Image.file(
                      File(filePath),
                      fit: BoxFit.contain,
                      errorBuilder: (context, error, stackTrace) =>
                          const Center(
                            child: Text('No se pudo cargar la imagen adjunta.'),
                          ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      return;
    }

    final result = await OpenFilex.open(filePath);
    if (result.type != ResultType.done && mounted) {
      final message = switch (result.type) {
        ResultType.fileNotFound => 'No se encontró el documento adjunto.',
        ResultType.noAppToOpen =>
          'No hay una aplicación para abrir este documento.',
        ResultType.permissionDenied =>
          'No hay permiso para abrir este documento.',
        _ => 'No se pudo abrir el documento adjunto.',
      };
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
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
            future: LocalDbService.getLocalAttachments(
              entityType: entityType,
              entityId: entityId,
            ),
            builder: (ctx, snapshot) {
              final files = snapshot.data ?? const <Map<String, dynamic>>[];
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: Theme.of(ctx).textTheme.titleLarge),
                  const SizedBox(height: 12),
                  if (files.isEmpty)
                    const Text('Aún no hay fotos ni documentos asociados.'),
                  ...files.map(
                    (file) => ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        _isImageAttachment(file)
                            ? Icons.image_outlined
                            : Icons.description_outlined,
                      ),
                      title: Text(file['fileName'] as String),
                      onTap: () => _viewAttachment(file),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: 'Ver archivo',
                            icon: const Icon(Icons.visibility_outlined),
                            onPressed: () => _viewAttachment(file),
                          ),
                          IconButton(
                            tooltip: 'Eliminar archivo',
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () async {
                              await LocalDbService.deleteLocalAttachment(
                                file['id'] as int,
                              );
                              if (ctx.mounted) Navigator.pop(ctx);
                              if (mounted) {
                                _showEntityAttachments(
                                  entityType,
                                  entityId,
                                  title,
                                );
                              }
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: () async {
                        await _addAttachments(entityType, entityId);
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (mounted)
                          _showEntityAttachments(entityType, entityId, title);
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
    final householdMembers = (profile['members'] as List<dynamic>)
        .cast<Map<String, dynamic>>();
    final allAccounts = await LocalDbService.getLocalAccounts();
    final activeMemberId =
        profile['activeMemberId'] as String? ?? profile['ownerId'] as String;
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
                (isActiveOwner ||
                    activeMemberId == memberId ||
                    allowsPayments));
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
        SnackBar(
          content: Text(
            'Necesitas cuentas y categorías para registrar el pago.',
          ),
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
    String memberName(String id) =>
        householdMembers.firstWhere(
              (member) => member['id'] == id,
              orElse: () => {'name': 'Miembro'},
            )['name']
            as String;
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
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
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
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.bold,
                          ),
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
                              prefixIcon: Icon(
                                Icons.account_balance_wallet_outlined,
                              ),
                            ),
                            items: payerAccounts
                                .map(
                                  (account) => DropdownMenuItem<int>(
                                    value: account['id'] as int,
                                    child: Text(account['name'] as String),
                                  ),
                                )
                                .toList(),
                            onChanged: (value) =>
                                setM(() => payerAccountId = value!),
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
                              if (amount == null ||
                                  amount <= 0 ||
                                  amount > (debt['amount'] as num) + 0.005) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      'Ingresa un monto mayor que cero y no superior a ${_format(debt['amount'] as num)}.',
                                    ),
                                  ),
                                );
                                return;
                              }
                              final receiverAccount = allAccounts.firstWhere(
                                (account) => account['id'] == receiverAccountId,
                              );
                              final receiverCategory = incomeCategories
                                  .firstWhere(
                                    (category) =>
                                        category['id'] == receiverCategoryId,
                                  );
                              final date = paymentDate.toIso8601String().split(
                                'T',
                              )[0];
                              if (paymentMode == 'EXTERNAL') {
                                final payerName = externalPayerCtrl.text.trim();
                                if (payerName.isEmpty) return;
                                await LocalDbService.insertLocalExternalPaymentIncome(
                                  householdId: profile['id'] as String,
                                  fromMemberId: payerId,
                                  toMemberId: receiverId,
                                  registeredByMemberId:
                                      profile['ownerId'] as String,
                                  accountId: receiverAccountId,
                                  categoryId: receiverCategoryId,
                                  accountName:
                                      receiverAccount['name'] as String,
                                  categoryName:
                                      receiverCategory['name'] as String,
                                  amount: amount,
                                  date: date,
                                  payerName: payerName,
                                  receiverName: memberName(receiverId),
                                  memberId: receiverId,
                                  currency:
                                      receiverAccount['currency'] as String? ??
                                      'PEN',
                                  note: noteCtrl.text,
                                );
                              } else {
                                if (payerId == receiverId) return;
                                final payerAccount = allAccounts.firstWhere(
                                  (account) => account['id'] == payerAccountId,
                                );
                                final payerCategory = expenseCategories
                                    .firstWhere(
                                      (category) =>
                                          category['id'] == payerCategoryId,
                                    );
                                await LocalDbService.insertLocalHouseholdSettlement(
                                  householdId: profile['id'] as String,
                                  fromMemberId: payerId,
                                  toMemberId: receiverId,
                                  registeredByMemberId:
                                      profile['ownerId'] as String,
                                  amount: amount,
                                  date: date,
                                  payerAccountId: payerAccountId,
                                  payerCategoryId: payerCategoryId,
                                  payerAccountName:
                                      payerAccount['name'] as String,
                                  payerCategoryName:
                                      payerCategory['name'] as String,
                                  receiverAccountId: receiverAccountId,
                                  receiverCategoryId: receiverCategoryId,
                                  receiverAccountName:
                                      receiverAccount['name'] as String,
                                  receiverCategoryName:
                                      receiverCategory['name'] as String,
                                  fromName: memberName(payerId),
                                  toName: memberName(receiverId),
                                  currency:
                                      receiverAccount['currency'] as String? ??
                                      'PEN',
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
            icon: const Icon(Icons.insert_chart_outlined),
            tooltip: 'Gráficos',
            onPressed: isLoading ? null : _openFinancialCharts,
          ),
          IconButton(
            icon: const Icon(Icons.auto_awesome_outlined),
            tooltip: 'Asistente financiero con IA',
            onPressed: isLoading ? null : _openAiAssistant,
          ),
          IconButton(
            icon: const Icon(Icons.add_circle_outline),
            tooltip: 'Agregar',
            onPressed: _showAddModal,
          ),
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
              ],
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
    final dashboardTransactions = transactions
        .take(8)
        .cast<Map<String, dynamic>>()
        .toList();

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
                displayAmount: _formatCurrencyTotals(
                  summary['liquidBalancesByCurrency'],
                ),
                color: AppColors.pastelSage,
                icon: Icons.wallet_outlined,
                index: 0,
              ),
              AnimatedKpiCard(
                title: 'Deuda Tarjetas',
                amount: summary['creditCardDebt'],
                displayAmount: _formatCurrencyTotals(
                  summary['creditCardDebtsByCurrency'],
                ),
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
                displayAmount: _formatCurrencyTotals(
                  summary['monthlyIncomeByCurrency'],
                ),
                color: AppColors.pastelMint,
                icon: Icons.trending_up,
                index: 3,
              ),
              AnimatedKpiCard(
                title: 'Gastos Mes',
                amount: summary['monthlyExpense'],
                displayAmount: _formatCurrencyTotals(
                  summary['monthlyExpenseByCurrency'],
                ),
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
                  if (((settlement!['totalHouseholdUndividedExpense'] as num?)
                              ?.toDouble() ??
                          0) >
                      0)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        'Gastos del hogar no divididos: ${_format(settlement!['totalHouseholdUndividedExpense'])}',
                        style: const TextStyle(
                          fontSize: 12,
                          color: Colors.grey,
                        ),
                      ),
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
            const Text(
              'Movimientos recientes',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
            if (transactions.length > 8)
              TextButton(
                onPressed: _showAllTransactions,
                child: const Text('Ver todos'),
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
          TransactionHistoryList(
            transactions: dashboardTransactions,
            categories: categories.cast<Map<String, dynamic>>(),
            accountCurrencies: {
              for (final account in accounts.cast<Map<String, dynamic>>())
                account['id'] as int: account['currency'] as String? ?? 'PEN',
            },
            onTransactionTap: _showTransactionDetail,
          ),
        ],
      ],
    );
  }

  void _showAllTransactions() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => TransactionHistoryScreen(
          transactions: transactions.cast<Map<String, dynamic>>(),
          categories: categories.cast<Map<String, dynamic>>(),
          accounts: accounts.cast<Map<String, dynamic>>(),
          accountCurrencies: {
            for (final account in accounts.cast<Map<String, dynamic>>())
              account['id'] as int: account['currency'] as String? ?? 'PEN',
          },
          onTransactionTap: _showTransactionDetail,
        ),
      ),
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
          onRegisterCardPayment: () => _showCardPaymentSimulator(
            initialCardAccountId: account['id'] as int,
          ),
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
          'Mis cuentas y tarjetas',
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
              mainAxisExtent: 230,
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
  Map<String, dynamic>? _findAssetLocation(int? id) {
    if (id == null) return null;
    for (final rawLocation in assetLocations) {
      final location = Map<String, dynamic>.from(rawLocation as Map);
      if (location['id'] == id) return location;
    }
    return null;
  }

  List<String> _assetRoomNamesForLocation(int? locationId, {String? preserve}) {
    if (locationId == null) return [];
    final names = assetRooms
        .map((room) => Map<String, dynamic>.from(room as Map))
        .where((room) => room['locationId'] == locationId)
        .map((room) => room['name'] as String)
        .toList();
    if (preserve?.trim().isNotEmpty == true && !names.contains(preserve)) {
      names.add(preserve!);
    }
    return names;
  }

  String _assetLocationName(Map<String, dynamic> asset) =>
      _findAssetLocation(asset['locationId'] as int?)?['name'] as String? ??
      'Ubicación sin especificar';

  String _assetLocationStatusLabel(String? status) => switch (status) {
    'STORED' => 'Guardado',
    'IN_CUSTODY' => 'Encargado a otra persona',
    'IN_TRANSIT' => 'En tránsito',
    _ => 'En esta ubicación',
  };

  Widget _assetCategoryIcon(
    Map<String, dynamic> asset, {
    double size = 20,
    Color? color,
  }) {
    final assetCategories = _assetCategories(asset);
    final primaryName =
        (asset['category'] as String? ??
                (assetCategories.isEmpty
                    ? 'Otros bienes'
                    : assetCategories.first))
            .trim();
    for (final rawCategory in categories) {
      final category = Map<String, dynamic>.from(rawCategory as Map);
      if (category['type'] == 'ASSET' &&
          (category['name'] as String).trim().toLowerCase() ==
              primaryName.toLowerCase()) {
        return _categoryIconWidget(category, size: size, color: color);
      }
    }
    return _categoryIconWidget(
      {'name': primaryName, 'type': 'ASSET'},
      size: size,
      color: color,
    );
  }

  Widget _buildAssetsTab(bool isWide) {
    final allAssets = assets
        .map((asset) => Map<String, dynamic>.from(asset as Map))
        .toList();
    final totalValue = allAssets.fold<num>(
      0,
      (total, asset) => total + ((asset['currentEstimatedValue'] as num?) ?? 0),
    );
    final totalPurchasePrice = allAssets.fold<num>(
      0,
      (total, asset) => total + ((asset['purchasePrice'] as num?) ?? 0),
    );
    final availableCategories = <String>{};
    for (final asset in allAssets) {
      availableCategories.addAll(_assetCategories(asset));
      final customCategory = (asset['customCategory'] as String?)?.trim();
      if (customCategory?.isNotEmpty == true) {
        availableCategories.add(customCategory!);
      }
    }
    final sortedCategories = availableCategories.toList()
      ..sort(
        (first, second) => first.toLowerCase().compareTo(second.toLowerCase()),
      );
    final filteredAssets = allAssets.where((asset) {
      final itemCategories = _assetCategories(asset);
      final queryMatches =
          _assetSearchQuery.isEmpty ||
          <Object?>[
                asset['name'],
                asset['origin'],
                asset['roomLocation'],
                _assetLocationName(asset),
                asset['responsiblePerson'],
                ...itemCategories,
                asset['customCategory'],
              ]
              .whereType<String>()
              .join(' ')
              .toLowerCase()
              .contains(_assetSearchQuery);
      final categoryMatches =
          _assetCategoryFilter == null ||
          itemCategories.contains(_assetCategoryFilter) ||
          asset['customCategory'] == _assetCategoryFilter;
      final locationMatches =
          _assetLocationFilter == null ||
          asset['locationId'] == _assetLocationFilter;
      return queryMatches && categoryMatches && locationMatches;
    }).toList();

    return ListView(
      padding: EdgeInsets.symmetric(horizontal: isWide ? 28 : 16, vertical: 16),
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Patrimonio',
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
                  ),
                  Text(
                    '${allAssets.length} ${allAssets.length == 1 ? 'bien registrado' : 'bienes registrados'}',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Gestionar ubicaciones',
              onPressed: _showAssetLocationsDialog,
              icon: const Icon(Icons.location_on_outlined),
            ),
            IconButton(
              tooltip: 'Importar CSV de Notion',
              onPressed: _importNotionAssetsCsv,
              icon: const Icon(Icons.upload_file_outlined),
            ),
            const SizedBox(width: 4),
            FilledButton.tonalIcon(
              onPressed: () => _showAssetDialog(),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Agregar'),
            ),
          ],
        ),
        const SizedBox(height: 18),
        Card(
          color: AppColors.pastelSky.withOpacity(0.14),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: AppColors.pastelSky.withOpacity(0.22),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: const Icon(
                        Icons.account_balance_wallet_outlined,
                        color: AppColors.pastelSky,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Valor estimado actual',
                            style: TextStyle(
                              color: Theme.of(
                                context,
                              ).colorScheme.onSurfaceVariant,
                              fontSize: 13,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _format(totalValue),
                            style: const TextStyle(
                              fontSize: 26,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Divider(color: AppColors.pastelSky.withOpacity(0.3), height: 1),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 20,
                  runSpacing: 8,
                  children: [
                    _assetSummaryValue(
                      'Costo de compra',
                      _format(totalPurchasePrice),
                    ),
                    _assetSummaryValue('Bienes', allAssets.length.toString()),
                  ],
                ),
              ],
            ),
          ),
        ),
        if (allAssets.isNotEmpty) ...[
          const SizedBox(height: 12),
          AssetQuickOverviewCard(
            assets: filteredAssets,
            onViewAnalysis: () => _openFinancialCharts(
              showAssets: true,
              initialAssetCategory: _assetCategoryFilter,
              initialAssetLocationId: _assetLocationFilter,
            ),
          ),
        ],
        const SizedBox(height: 16),
        TextField(
          controller: _assetSearchCtrl,
          onChanged: (value) =>
              setState(() => _assetSearchQuery = value.trim().toLowerCase()),
          decoration: InputDecoration(
            hintText: 'Buscar por nombre, categoría, origen o ubicación',
            prefixIcon: const Icon(Icons.search),
            suffixIcon: _assetSearchQuery.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Limpiar búsqueda',
                    onPressed: () {
                      _assetSearchCtrl.clear();
                      setState(() => _assetSearchQuery = '');
                    },
                    icon: const Icon(Icons.close),
                  ),
            filled: true,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(16),
              borderSide: BorderSide.none,
            ),
          ),
        ),
        if (sortedCategories.isNotEmpty) ...[
          const SizedBox(height: 12),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: const Text('Todas'),
                    selected: _assetCategoryFilter == null,
                    onSelected: (_) =>
                        setState(() => _assetCategoryFilter = null),
                  ),
                ),
                ...sortedCategories.map(
                  (category) => Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(category),
                      selected: _assetCategoryFilter == category,
                      onSelected: (selected) => setState(
                        () => _assetCategoryFilter = selected ? category : null,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        if (assetLocations.isNotEmpty) ...[
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: const Text('Todas las ubicaciones'),
                    selected: _assetLocationFilter == null,
                    onSelected: (_) =>
                        setState(() => _assetLocationFilter = null),
                  ),
                ),
                ...assetLocations.map((rawLocation) {
                  final location = Map<String, dynamic>.from(
                    rawLocation as Map,
                  );
                  final id = location['id'] as int;
                  final count = allAssets
                      .where((asset) => asset['locationId'] == id)
                      .length;
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text('${location['name']} · $count'),
                      selected: _assetLocationFilter == id,
                      onSelected: (selected) => setState(
                        () => _assetLocationFilter = selected ? id : null,
                      ),
                    ),
                  );
                }),
              ],
            ),
          ),
        ],
        const SizedBox(height: 12),
        if (allAssets.isEmpty)
          _assetEmptyState(
            title: 'Tu inventario empieza aquí',
            message:
                'Agrega bienes uno por uno o importa tu lista desde un archivo CSV.',
          )
        else if (filteredAssets.isEmpty)
          _assetEmptyState(
            title: 'No encontramos bienes',
            message: 'Prueba con otro nombre o cambia el filtro de categoría.',
          )
        else
          LayoutBuilder(
            builder: (context, constraints) {
              final columns = constraints.maxWidth >= 1000
                  ? 3
                  : constraints.maxWidth >= 640
                  ? 2
                  : 1;
              if (columns == 1) {
                return ListView.separated(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: filteredAssets.length,
                  itemBuilder: (context, index) =>
                      _buildAssetCard(filteredAssets[index], compact: true),
                  separatorBuilder: (context, index) =>
                      const SizedBox(height: 12),
                );
              }
              return GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: filteredAssets.length,
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                  mainAxisExtent: 254,
                ),
                itemBuilder: (context, index) =>
                    _buildAssetCard(filteredAssets[index]),
              );
            },
          ),
      ],
    );
  }

  Widget _assetSummaryValue(String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
            fontSize: 12,
          ),
        ),
        const SizedBox(height: 2),
        Text(value, style: const TextStyle(fontWeight: FontWeight.w700)),
      ],
    );
  }

  Widget _assetEmptyState({required String title, required String message}) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
        child: Column(
          children: [
            const Icon(
              Icons.inventory_2_outlined,
              size: 42,
              color: AppColors.pastelSky,
            ),
            const SizedBox(height: 12),
            Text(
              title,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text(message, textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }

  Widget _buildAssetCard(Map<String, dynamic> asset, {bool compact = false}) {
    final categories = _assetCategories(
      asset,
    ).where((category) => category != asset['customCategory']).toList();
    final customCategory = (asset['customCategory'] as String?)?.trim();
    if (customCategory?.isNotEmpty == true &&
        !categories.contains(customCategory)) {
      categories.add(customCategory!);
    }
    final isShared = asset['isShared'] == 1 || asset['isShared'] == true;
    final purchaseDate = asset['purchaseDate'] as String?;
    final roomLocation = (asset['roomLocation'] as String?)?.trim();
    final origin = (asset['origin'] as String?)?.trim();

    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _showAssetDetails(asset),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    backgroundColor: AppColors.pastelSky.withOpacity(0.18),
                    foregroundColor: AppColors.pastelSky,
                    child: _assetCategoryIcon(
                      asset,
                      size: 23,
                      color: AppColors.pastelSky,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          asset['name'] as String? ?? 'Bien sin nombre',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                          ),
                        ),
                        if (isShared)
                          const Text(
                            'Compartido en el hogar',
                            style: TextStyle(
                              color: AppColors.pastelLavender,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                      ],
                    ),
                  ),
                  PopupMenuButton<String>(
                    tooltip: 'Acciones del bien',
                    onSelected: (action) {
                      switch (action) {
                        case 'edit':
                          _showAssetDialog(assetToEdit: asset);
                          break;
                        case 'attachments':
                          _showEntityAttachments(
                            'ASSET',
                            asset['id'] as int,
                            'Archivos de ${asset['name']}',
                          );
                          break;
                        case 'delete':
                          _confirmDeleteAsset(asset);
                          break;
                      }
                    },
                    itemBuilder: (context) => const [
                      PopupMenuItem(
                        value: 'edit',
                        child: ListTile(
                          dense: true,
                          leading: Icon(Icons.edit_outlined),
                          title: Text('Editar'),
                        ),
                      ),
                      PopupMenuItem(
                        value: 'attachments',
                        child: ListTile(
                          dense: true,
                          leading: Icon(Icons.attach_file),
                          title: Text('Archivos'),
                        ),
                      ),
                      PopupMenuItem(
                        value: 'delete',
                        child: ListTile(
                          dense: true,
                          leading: Icon(Icons.delete_outline),
                          title: Text('Eliminar'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  ...categories
                      .take(3)
                      .map((category) => _assetCategoryTag(category)),
                  if (categories.length > 3)
                    _assetCategoryTag('+${categories.length - 3}'),
                ],
              ),
              if (compact) const SizedBox(height: 14) else const Spacer(),
              Row(
                children: [
                  Expanded(
                    child: _assetPrice(
                      'VALOR ACTUAL',
                      asset['currentEstimatedValue'],
                      highlight: true,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _assetPrice(
                      'PRECIO DE COMPRA',
                      asset['purchasePrice'],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 12,
                runSpacing: 5,
                children: [
                  if (roomLocation?.isNotEmpty == true)
                    _assetDetail(Icons.room_outlined, roomLocation!),
                  _assetDetail(
                    Icons.location_on_outlined,
                    _assetLocationName(asset),
                  ),
                  if (asset['locationStatus'] != null &&
                      asset['locationStatus'] != 'AT_LOCATION')
                    _assetDetail(
                      Icons.local_shipping_outlined,
                      _assetLocationStatusLabel(
                        asset['locationStatus'] as String?,
                      ),
                    ),
                  if (origin?.isNotEmpty == true)
                    _assetDetail(Icons.storefront_outlined, origin!),
                  if (purchaseDate?.isNotEmpty == true)
                    _assetDetail(
                      Icons.calendar_month_outlined,
                      _formatTransactionDate(purchaseDate!),
                    ),
                  if ((asset['warrantyExpirationDate'] as String?)
                          ?.isNotEmpty ==
                      true)
                    _assetDetail(
                      Icons.verified_user_outlined,
                      'Garantía ${_formatTransactionDate(asset['warrantyExpirationDate'])}',
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showAssetDetails(Map<String, dynamic> asset) {
    final categories = _assetCategories(
      asset,
    ).where((category) => category != asset['customCategory']).toList();
    final customCategory = (asset['customCategory'] as String?)?.trim();
    if (customCategory?.isNotEmpty == true &&
        !categories.contains(customCategory)) {
      categories.add(customCategory!);
    }
    final purchaseDate = asset['purchaseDate'] as String?;
    final warrantyDate = asset['warrantyExpirationDate'] as String?;
    final isShared = asset['isShared'] == 1 || asset['isShared'] == true;
    final assetName = asset['name'] as String? ?? 'Bien sin nombre';
    final assetId = asset['id'] as int;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => SafeArea(
        child: Align(
          alignment: Alignment.bottomCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 600,
              maxHeight: MediaQuery.of(ctx).size.height * 0.88,
            ),
            child: Material(
              color: Theme.of(ctx).cardColor,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(24),
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(22, 24, 22, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        CircleAvatar(
                          radius: 25,
                          backgroundColor: AppColors.pastelSky.withOpacity(
                            0.18,
                          ),
                          foregroundColor: AppColors.pastelSky,
                          child: _assetCategoryIcon(
                            asset,
                            size: 25,
                            color: AppColors.pastelSky,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                assetName,
                                style: Theme.of(ctx).textTheme.titleLarge
                                    ?.copyWith(fontWeight: FontWeight.w800),
                              ),
                              if (isShared)
                                const Padding(
                                  padding: EdgeInsets.only(top: 4),
                                  child: Text(
                                    'Compartido en el hogar',
                                    style: TextStyle(
                                      color: AppColors.pastelLavender,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Cerrar detalle',
                          onPressed: () => Navigator.pop(ctx),
                          icon: const Icon(Icons.close),
                        ),
                      ],
                    ),
                    const SizedBox(height: 22),
                    Row(
                      children: [
                        Expanded(
                          child: _assetValuePanel(
                            context: ctx,
                            label: 'VALOR ESTIMADO ACTUAL',
                            value: asset['currentEstimatedValue'],
                            highlighted: true,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _assetValuePanel(
                            context: ctx,
                            label: 'PRECIO DE COMPRA',
                            value: asset['purchasePrice'],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 22),
                    Text(
                      'Categorías',
                      style: Theme.of(ctx).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: categories.map(_assetCategoryTag).toList(),
                    ),
                    const SizedBox(height: 18),
                    _transactionDetailRow(
                      'Vivienda o ubicación',
                      _assetLocationName(asset),
                    ),
                    _transactionDetailRow(
                      'Ambiente',
                      (asset['roomLocation'] as String?)?.trim().isNotEmpty ==
                              true
                          ? asset['roomLocation']
                          : 'No especificado',
                    ),
                    _transactionDetailRow(
                      'Situación',
                      _assetLocationStatusLabel(
                        asset['locationStatus'] as String?,
                      ),
                    ),
                    if ((asset['responsiblePerson'] as String?)
                            ?.trim()
                            .isNotEmpty ==
                        true)
                      _transactionDetailRow(
                        'Encargado',
                        asset['responsiblePerson'],
                      ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: () {
                          Navigator.pop(ctx);
                          _showAssetDialog(assetToEdit: asset);
                        },
                        icon: const Icon(Icons.drive_file_move_outlined),
                        label: const Text('Cambiar ubicación o situación'),
                      ),
                    ),
                    _transactionDetailRow(
                      'Origen',
                      (asset['origin'] as String?)?.trim().isNotEmpty == true
                          ? asset['origin']
                          : 'Sin especificar',
                    ),
                    _transactionDetailRow(
                      'Fecha de compra',
                      purchaseDate?.isNotEmpty == true
                          ? _formatTransactionDate(purchaseDate!)
                          : 'No registrada',
                    ),
                    _transactionDetailRow(
                      'Garantía',
                      warrantyDate?.isNotEmpty == true
                          ? _formatTransactionDate(warrantyDate!)
                          : 'No registrada',
                    ),
                    _transactionDetailRow(
                      'Bien compartido',
                      isShared ? 'Sí' : 'No',
                    ),
                    const SizedBox(height: 18),
                    Text(
                      'Últimos movimientos',
                      style: Theme.of(ctx).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    FutureBuilder<List<Map<String, dynamic>>>(
                      future: LocalDbService.getLocalAssetMovements(assetId),
                      builder: (context, snapshot) {
                        if (snapshot.hasError) {
                          return Text(
                            'No se pudo cargar el historial: ${snapshot.error}',
                          );
                        }
                        if (!snapshot.hasData) {
                          return const LinearProgressIndicator();
                        }
                        final movements = snapshot.data!;
                        if (movements.isEmpty) {
                          return const Text(
                            'Aún no hay movimientos registrados.',
                          );
                        }
                        return Column(
                          children: movements.take(4).map((movement) {
                            final from =
                                movement['fromLocationName'] as String?;
                            final to = movement['toLocationName'] as String?;
                            final fromRoom =
                                movement['fromRoomLocation'] as String?;
                            final toRoom =
                                movement['toRoomLocation'] as String?;
                            final destination = [
                              to ?? 'Ubicación eliminada',
                              if (toRoom?.trim().isNotEmpty == true) toRoom,
                            ].join(' · ');
                            final origin = from == null
                                ? 'Registro inicial'
                                : [
                                    from,
                                    if (fromRoom?.trim().isNotEmpty == true)
                                      fromRoom,
                                  ].join(' · ');
                            return ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              leading: const Icon(Icons.swap_horiz),
                              title: Text('$origin → $destination'),
                              subtitle: Text(
                                '${_formatTransactionDate(movement['movedAt'])} · '
                                '${_assetLocationStatusLabel(movement['toStatus'] as String?)}'
                                '${(movement['toResponsiblePerson'] as String?)?.trim().isNotEmpty == true ? ' · ${movement['toResponsiblePerson']}' : ''}',
                              ),
                            );
                          }).toList(),
                        );
                      },
                    ),
                    const SizedBox(height: 18),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: () {
                          Navigator.pop(ctx);
                          _showEntityAttachments(
                            'ASSET',
                            assetId,
                            'Archivos de $assetName',
                          );
                        },
                        icon: const Icon(Icons.attach_file),
                        label: const Text('Ver fotos y documentos'),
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

  Widget _assetValuePanel({
    required BuildContext context,
    required String label,
    required num? value,
    bool highlighted = false,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: highlighted
            ? AppColors.pastelSage.withOpacity(0.12)
            : Theme.of(
                context,
              ).colorScheme.surfaceContainerHighest.withOpacity(0.45),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 10,
              letterSpacing: 0.4,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            _format(value ?? 0),
            style: TextStyle(
              color: highlighted ? AppColors.pastelSage : null,
              fontSize: 18,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }

  Widget _assetCategoryTag(String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: AppColors.pastelSky.withOpacity(0.13),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(label, style: const TextStyle(fontSize: 11)),
    );
  }

  Widget _assetPrice(String label, num? value, {bool highlight = false}) {
    return Column(
      crossAxisAlignment: highlight
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.end,
      children: [
        Text(
          label,
          style: TextStyle(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
            fontSize: 9,
            letterSpacing: 0.4,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          _format(value ?? 0),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: highlight ? AppColors.pastelSage : null,
            fontSize: 15,
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    );
  }

  Widget _assetDetail(IconData icon, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          icon,
          size: 13,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
        const SizedBox(width: 4),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 130),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              fontSize: 11,
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _confirmDeleteAsset(Map<String, dynamic> asset) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Eliminar bien'),
        content: Text(
          '¿Eliminar "${asset['name']}" del patrimonio? Esta acción no se puede deshacer.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.pastelCoral,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    late final ({bool deleted, List<String> attachmentPaths}) result;
    try {
      result = await LocalDbService.deleteLocalAsset(asset['id'] as int);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo eliminar el bien: $error')),
      );
      return;
    }
    if (!result.deleted) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('El bien ya no está en el inventario.')),
      );
      return;
    }
    await loadLocalData();
    try {
      await AttachmentService.deletePersistedFiles(result.attachmentPaths);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Bien eliminado del patrimonio.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'El bien se eliminó, pero no se pudieron borrar todos sus archivos: $error',
          ),
        ),
      );
    }
  }

  List<String> _assetCategories(Map<String, dynamic> asset) {
    final raw = asset['categoriesJson'] as String?;
    if (raw != null) {
      final decoded = jsonDecode(raw);
      if (decoded is List && decoded.isNotEmpty) return decoded.cast<String>();
    }
    return [asset['category'] as String? ?? 'Otros bienes'];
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
    if (!mounted) return;
    final paid = CardDebtSettlementService.paidInstallmentsCount(
      plan,
      all.cast<Map<String, dynamic>>(),
    );
    if (paid >= total) return;
    final account = accounts.cast<Map<String, dynamic>>().firstWhere(
      (a) => a['id'] == plan['accountId'],
    );
    final member =
        (localHouseholdProfile!['members'] as List<Map<String, dynamic>>)
            .firstWhere(
              (m) =>
                  m['id'] ==
                  (localHouseholdProfile!['activeMemberId'] ??
                      localHouseholdProfile!['ownerId']),
            );
    final accountCurrency = account['currency'] as String? ?? 'PEN';
    final installmentCurrency =
        plan['installmentCurrency'] as String? ?? accountCurrency;
    final hasOriginalInstallmentAmount =
        plan['installmentOriginalAmount'] is num;
    final amount = hasOriginalInstallmentAmount
        ? (plan['installmentOriginalAmount'] as num).toDouble()
        : (plan['installmentAmount'] as num).toDouble();
    if (!ExchangeRateService.accountSupportsCurrency(
      accountCurrency: accountCurrency,
      transactionCurrency: installmentCurrency,
      multiCurrency:
          account['multiCurrency'] == 1 || account['multiCurrency'] == true,
    )) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'La cuenta ya no admite movimientos en $installmentCurrency.',
          ),
        ),
      );
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Confirmar abono'),
        content: Text(
          'Se registrará el abono de la cuota ${paid + 1}/$total por '
          '${_format(amount, installmentCurrency)} en ${account['name']}.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Registrar abono'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final paymentDate = DateTime.now();
    final paymentDateString = paymentDate.toIso8601String().split('T')[0];
    var accountAmount = amount;
    double? exchangeRate;
    var exchangeRateSource = 'SAME_CURRENCY';
    ExchangeRateQuote? exchangeRateQuote;
    if (accountCurrency.toUpperCase() != installmentCurrency.toUpperCase()) {
      try {
        exchangeRateQuote = await ExchangeRateService.getUsdToPenQuote(
          date: paymentDate,
        );
        accountAmount = ExchangeRateService.convert(
          amount: amount,
          from: installmentCurrency,
          to: accountCurrency,
          usdToPen: exchangeRateQuote.usdToPen,
        );
        exchangeRate = accountAmount / amount;
        exchangeRateSource = 'DAILY';
      } catch (error) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('No se pudo obtener el cambio del día: $error'),
          ),
        );
        return;
      }
    }
    if (!mounted) return;
    final annualTea =
        (plan['installmentTea'] as num?)?.toDouble() ??
        (account['installmentTea'] as num? ?? 0).toDouble();
    final principalBeforePayment =
        CardDebtSettlementService.estimatedRemainingPrincipal(
          plan: plan,
          transactions: all.cast<Map<String, dynamic>>(),
          fallbackAnnualTeaPercent: annualTea,
        );
    final interestAmount = CardInstallmentCalculator.installmentInterest(
      principal: principalBeforePayment,
      annualTeaPercent: annualTea,
    );
    var principalAfterPayment =
        principalBeforePayment + interestAmount - amount;
    if (principalAfterPayment < 0) principalAfterPayment = 0;
    principalAfterPayment = (principalAfterPayment * 100).roundToDouble() / 100;
    final accountInterestAmount = accountAmount / amount * interestAmount;
    await LocalDbService.recordCardDebtPayment(
      cardAccountId: plan['accountId'] as int,
      paymentCurrency: installmentCurrency,
      paymentAmount: amount,
      cardPaymentAccountAmount: accountAmount,
      debtAdjustmentAmount: interestAmount,
      cardAdjustmentAccountAmount: accountInterestAmount,
      settlementInstallmentPlanId: planId,
      installmentPrincipalBalanceAfterPayment: principalAfterPayment,
      date: paymentDateString,
      description:
          'Abono cuota ${paid + 1}/$total • ${plan['description'] ?? 'Compra en cuotas'}',
      adjustmentDescription:
          'Interés cuota ${paid + 1}/$total • ${plan['description'] ?? 'Compra en cuotas'}',
      householdId: localHouseholdProfile!['id'] as String,
      memberId: member['id'] as String,
      paidBy: member['name'] as String,
      cardExchangeRate: exchangeRate,
      exchangeRateSource: exchangeRateSource,
      exchangeRateProvider: exchangeRateQuote?.provider,
      exchangeRateDate: exchangeRateQuote?.date
          .toIso8601String()
          .split('T')
          .first,
    );
    await loadLocalData();
  }

  Future<void> _editInstallmentPlan(Map<String, dynamic> plan) async {
    final account = accounts.cast<Map<String, dynamic>>().firstWhere(
      (item) => item['id'] == plan['accountId'],
    );
    final accountCurrency = account['currency'] as String? ?? 'PEN';
    final hasOriginalInstallmentAmount =
        plan['installmentOriginalAmount'] is num;
    final installmentCurrency =
        plan['installmentCurrency'] as String? ?? accountCurrency;
    final totalCtrl = TextEditingController(
      text: '${plan['installmentTotal']}',
    );
    final paidCtrl = TextEditingController(
      text: '${plan['installmentPaid'] ?? 0}',
    );
    final amountCtrl = TextEditingController(
      text:
          (hasOriginalInstallmentAmount
                  ? plan['installmentOriginalAmount'] as num
                  : plan['installmentAmount'] as num)
              .toStringAsFixed(2),
    );
    final all = allTransactions.cast<Map<String, dynamic>>();
    final annualTea =
        (plan['installmentTea'] as num?)?.toDouble() ??
        (account['installmentTea'] as num? ?? 0).toDouble();
    final estimatedPrincipal =
        CardDebtSettlementService.estimatedRemainingPrincipal(
          plan: plan,
          transactions: all,
          fallbackAnnualTeaPercent: annualTea,
        );
    final principalCtrl = TextEditingController(
      text: plan['installmentPrincipalRemaining'] is num
          ? (plan['installmentPrincipalRemaining'] as num).toStringAsFixed(2)
          : '',
    );
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Editar plan de cuotas'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: totalCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Cuotas totales'),
            ),
            TextField(
              controller: paidCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Cuotas pagadas'),
            ),
            TextField(
              controller: amountCtrl,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText: 'Monto de cada cuota ($installmentCurrency)',
              ),
            ),
            TextField(
              controller: principalCtrl,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText: 'Capital pendiente real ($installmentCurrency)',
                helperText:
                    'Opcional. Estimado actual: ${_format(estimatedPrincipal, installmentCurrency)}. Ingresa aquí el capital confirmado por el banco.',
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
    );
    if (saved != true) return;
    final total = int.tryParse(totalCtrl.text) ?? 0;
    final paid = int.tryParse(paidCtrl.text) ?? 0;
    final amount = double.tryParse(amountCtrl.text.replaceAll(',', '.')) ?? 0;
    final principalText = principalCtrl.text.trim().replaceAll(',', '.');
    final principalRemaining = principalText.isEmpty
        ? null
        : double.tryParse(principalText);
    if (total < 2 ||
        paid < 0 ||
        paid > total ||
        amount <= 0 ||
        (principalText.isNotEmpty &&
            (principalRemaining == null ||
                !principalRemaining.isFinite ||
                principalRemaining < 0))) {
      return;
    }
    final conversionFactor = hasOriginalInstallmentAmount
        ? ((plan['exchangeRate'] as num?)?.toDouble() ?? 1)
        : 1;
    await LocalDbService.updateLocalInstallmentPlan(
      planId: plan['installmentPlanId'] as String,
      total: total,
      paid: paid,
      accountAmount: amount * conversionFactor,
      originalAmount: amount,
      currency: installmentCurrency,
      annualTeaPercent: annualTea,
      principalRemaining: principalRemaining,
    );
    await loadLocalData();
  }

  Map<String, double> _creditCardDebtByCurrency(int accountId) {
    final balances = <String, double>{};
    for (final transaction in allTransactions.where(
      (tx) => tx['accountId'] == accountId,
    )) {
      final currency = transaction['currency'] as String? ?? 'PEN';
      final amount = (transaction['amount'] as num).toDouble();
      final signedAmount = transaction['type'] == 'EXPENSE' ? amount : -amount;
      balances.update(
        currency,
        (balance) => balance + signedAmount,
        ifAbsent: () => signedAmount,
      );
    }
    return balances.map(
      (currency, balance) => MapEntry(
        currency,
        balance < 0.005 ? 0.0 : (balance * 100).roundToDouble() / 100,
      ),
    );
  }

  List<Map<String, dynamic>> _monthlyCardPaymentDetails(
    int accountId,
    DateTime cutoff,
    String currency,
  ) {
    final periodStart = CardPaymentSchedule.periodStart(cutoff);
    final cutoffDay = DateTime(cutoff.year, cutoff.month, cutoff.day);
    final account = accounts.cast<Map<String, dynamic>?>().firstWhere(
      (item) => item?['id'] == accountId,
      orElse: () => null,
    );
    final details = <Map<String, dynamic>>[];
    for (final tx in allTransactions.where(
      (transaction) => transaction['accountId'] == accountId,
    )) {
      final transactionDate = DateTime.tryParse(tx['date'] as String? ?? '');
      final transactionDay = transactionDate == null
          ? null
          : DateTime(
              transactionDate.year,
              transactionDate.month,
              transactionDate.day,
            );
      if (tx['type'] != 'EXPENSE' ||
          transactionDay == null ||
          transactionDay.isAfter(cutoffDay)) {
        continue;
      }
      final planId = tx['installmentPlanId'] as String?;
      if (planId != null) {
        if (tx['installmentAmount'] == null) continue;
        final plan = tx;
        final planCurrency =
            plan['installmentCurrency'] as String? ??
            account?['currency'] as String? ??
            'PEN';
        final paid = CardDebtSettlementService.paidInstallmentsCount(
          plan,
          allTransactions.cast<Map<String, dynamic>>(),
        );
        final installments = (plan['installmentTotal'] as num? ?? 0).toInt();
        if (paid < installments && planCurrency == currency) {
          details.add({
            'title': plan['description']?.toString().isNotEmpty == true
                ? plan['description'].toString()
                : 'Compra en cuotas',
            'subtitle':
                'Cuota ${paid + 1}/$installments • ${installments - paid} cuotas pendientes',
            'amount':
                ((plan['installmentOriginalAmount'] as num?) ??
                        (plan['installmentAmount'] as num))
                    .toDouble(),
            'currency': planCurrency,
            'sourceDate': plan['date'],
            'sourceId': plan['id'],
          });
        }
      } else {
        final transactionDate = DateTime.tryParse(tx['date'] as String? ?? '');
        if (transactionDate != null &&
            !transactionDate.isBefore(periodStart) &&
            !transactionDate.isAfter(cutoff) &&
            (tx['currency'] as String? ?? 'PEN') == currency) {
          final transactionDescription =
              tx['description']?.toString().trim() ?? '';
          final category = tx['category']?.toString().trim() ?? '';
          details.add({
            'title': transactionDescription.isNotEmpty
                ? transactionDescription
                : 'Gasto de tarjeta',
            'subtitle': [
              DateFormat('dd/MM/yyyy').format(transactionDate),
              if (category.isNotEmpty) category,
            ].join(' • '),
            'amount': (tx['amount'] as num).toDouble(),
            'currency': currency,
            'sourceDate': tx['date'],
            'sourceId': tx['id'],
          });
        }
      }
    }
    final latestFullPayment =
        CardDebtSettlementService.latestFullPaymentTransaction(
          accountId: accountId,
          currency: currency,
          throughDate: DateTime.now(),
          transactions: allTransactions.cast<Map<String, dynamic>>(),
        );
    if (latestFullPayment != null) {
      final paidThroughDate = latestFullPayment['date'] as String? ?? '';
      final paidThroughId = (latestFullPayment['id'] as num?)?.toInt() ?? 0;
      details.removeWhere((detail) {
        final itemDate = detail['sourceDate'] as String? ?? '';
        final itemId = (detail['sourceId'] as num?)?.toInt() ?? 0;
        return itemDate.compareTo(paidThroughDate) < 0 ||
            (itemDate == paidThroughDate && itemId <= paidThroughId);
      });
    }
    for (final detail in details) {
      detail.remove('sourceDate');
      detail.remove('sourceId');
    }
    return details;
  }

  double _estimatedMonthlyCardPayment(
    int accountId,
    DateTime cutoff,
    String currency,
  ) {
    final total = _monthlyCardPaymentDetails(accountId, cutoff, currency)
        .fold<double>(
          0,
          (sum, detail) => sum + (detail['amount'] as num).toDouble(),
        );
    return total
        .clamp(0, _creditCardDebtByCurrency(accountId)[currency] ?? 0)
        .toDouble();
  }

  DateTime _defaultStatementDate(Map<String, dynamic> account, DateTime now) {
    final day = (account['statementDay'] as num?)?.toInt();
    if (day == null || day < 1) return now;
    final safeDay = day
        .clamp(1, DateTime(now.year, now.month + 1, 0).day)
        .toInt();
    var result = DateTime(now.year, now.month, safeDay);
    if (result.isAfter(now)) {
      final previousMonth = DateTime(now.year, now.month - 1, 1);
      result = DateTime(
        previousMonth.year,
        previousMonth.month,
        day
            .clamp(
              1,
              DateTime(previousMonth.year, previousMonth.month + 1, 0).day,
            )
            .toInt(),
      );
    }
    return result;
  }

  DateTime _cardPaymentDueDate(
    Map<String, dynamic> account,
    DateTime cutoff,
    Map<int, Map<String, dynamic>> schedules,
  ) {
    final schedule =
        schedules[account['id'] as int]?[CardPaymentSchedule.billingMonth(
          cutoff,
        )];
    if (schedule != null) {
      final savedPayment = DateTime.tryParse(
        schedule['paymentDueDate'] as String? ?? '',
      );
      if (savedPayment != null) return savedPayment;
    }
    final day = (account['paymentDueDay'] as num?)?.toInt();
    if (day == null || day < 1) return cutoff;
    return CardPaymentSchedule.paymentDate(
      statement: cutoff,
      paymentDueDay: day,
    );
  }

  DateTime _cardStatementDate(
    Map<String, dynamic> account,
    DateTime fallback,
    Map<int, Map<String, dynamic>> schedules,
  ) {
    final accountId = account['id'] as int;
    final monthKey = CardPaymentSchedule.billingMonth(fallback);
    final schedule = schedules[accountId]?[monthKey];
    if (schedule != null) {
      final savedStatement = DateTime.tryParse(
        schedule['statementDate'] as String? ?? '',
      );
      if (savedStatement != null) return savedStatement;
    }
    return fallback;
  }

  double? _cardMinimumPaymentAmount(
    Map<String, dynamic> account,
    DateTime cutoff,
    Map<int, Map<String, dynamic>> schedules,
  ) {
    final schedule =
        schedules[account['id'] as int]?[CardPaymentSchedule.billingMonth(
          cutoff,
        )];
    final amount = schedule?['minimumPaymentAmount'] as num?;
    if (amount == null || amount < 0) return null;
    return amount.toDouble();
  }

  Future<void> _editCardPaymentSchedule(
    Map<String, dynamic> account,
    DateTime cutoff,
    DateTime paymentDue,
    Map<int, Map<String, dynamic>> schedulesByAccount,
    StateSetter setModalState,
    void Function(DateTime statement, DateTime payment) onSaved,
  ) async {
    var selectedCutoff = cutoff;
    var selectedPaymentDue = paymentDue;
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('Fechas reales del ciclo'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.event_repeat_outlined),
                title: const Text('Fecha de corte'),
                subtitle: Text(DateFormat('dd/MM/yyyy').format(selectedCutoff)),
                onTap: () async {
                  final picked = await showDatePicker(
                    context: dialogContext,
                    firstDate: DateTime(2020),
                    lastDate: DateTime(2100),
                    initialDate: selectedCutoff,
                  );
                  if (picked != null) {
                    setDialogState(() => selectedCutoff = picked);
                  }
                },
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.payments_outlined),
                title: const Text('Fecha de pago'),
                subtitle: Text(
                  DateFormat('dd/MM/yyyy').format(selectedPaymentDue),
                ),
                onTap: () async {
                  final picked = await showDatePicker(
                    context: dialogContext,
                    firstDate: DateTime(2020),
                    lastDate: DateTime(2100),
                    initialDate: selectedPaymentDue,
                  );
                  if (picked != null) {
                    setDialogState(() => selectedPaymentDue = picked);
                  }
                },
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

    final accountId = account['id'] as int;
    final month = CardPaymentSchedule.billingMonth(selectedCutoff);
    await LocalDbService.upsertCardPaymentSchedule(
      accountId: accountId,
      billingMonth: month,
      statementDate: selectedCutoff,
      paymentDueDate: selectedPaymentDue,
    );
    schedulesByAccount[accountId] ??= <String, dynamic>{};
    schedulesByAccount[accountId]![month] = {
      'accountId': accountId,
      'billingMonth': month,
      'statementDate':
          '${selectedCutoff.year.toString().padLeft(4, '0')}-'
          '${selectedCutoff.month.toString().padLeft(2, '0')}-'
          '${selectedCutoff.day.toString().padLeft(2, '0')}',
      'paymentDueDate':
          '${selectedPaymentDue.year.toString().padLeft(4, '0')}-'
          '${selectedPaymentDue.month.toString().padLeft(2, '0')}-'
          '${selectedPaymentDue.day.toString().padLeft(2, '0')}',
    };
    onSaved(selectedCutoff, selectedPaymentDue);
    setModalState(() {});
  }

  List<Map<String, dynamic>> _eligibleCardPaymentSourceAccounts({
    required int cardAccountId,
    required String paymentCurrency,
  }) {
    final eligible = accounts.cast<Map<String, dynamic>>().where((account) {
      if (account['id'] == cardAccountId) return false;
      final sourceCurrency = account['currency'] as String? ?? 'PEN';
      final multiCurrency =
          account['multiCurrency'] == 1 || account['multiCurrency'] == true;
      return ExchangeRateService.accountSupportsCurrency(
            accountCurrency: sourceCurrency,
            transactionCurrency: paymentCurrency,
            multiCurrency: multiCurrency,
          ) ||
          ExchangeRateService.supportsConversion(
            from: paymentCurrency,
            to: sourceCurrency,
          );
    }).toList();
    eligible.sort((a, b) {
      final aCredit = (a['type'] as String? ?? '').toLowerCase().contains(
        'crédito',
      );
      final bCredit = (b['type'] as String? ?? '').toLowerCase().contains(
        'crédito',
      );
      if (aCredit != bCredit) return aCredit ? 1 : -1;
      final aSameCurrency =
          (a['currency'] as String? ?? 'PEN').toUpperCase() ==
          paymentCurrency.toUpperCase();
      final bSameCurrency =
          (b['currency'] as String? ?? 'PEN').toUpperCase() ==
          paymentCurrency.toUpperCase();
      if (aSameCurrency != bSameCurrency) return aSameCurrency ? -1 : 1;
      return (a['name'] as String? ?? '').compareTo(b['name'] as String? ?? '');
    });
    return eligible;
  }

  int? _defaultCardPaymentSourceAccountId(
    List<Map<String, dynamic>> sources,
    String paymentCurrency,
  ) {
    final nonCredit = sources.where(
      (account) =>
          !(account['type'] as String? ?? '').toLowerCase().contains('crédito'),
    );
    if (nonCredit.isNotEmpty) return nonCredit.first['id'] as int;
    return null;
  }

  List<Map<String, dynamic>> _pendingPlansForCard(
    int cardAccountId,
    String currency,
  ) {
    final card = accounts.cast<Map<String, dynamic>?>().firstWhere(
      (account) => account?['id'] == cardAccountId,
      orElse: () => null,
    );
    final cardCurrency = card?['currency'] as String? ?? 'PEN';
    final txList = allTransactions.cast<Map<String, dynamic>>();
    return _creditInstallmentPlans().where((plan) {
      if (plan['accountId'] != cardAccountId) return false;
      final planCurrency = CardDebtSettlementService.installmentCurrency(
        plan,
        cardCurrency,
      );
      if (planCurrency.toUpperCase() != currency.toUpperCase()) return false;
      return CardDebtSettlementService.pendingInstallmentsCount(plan, txList) >
          0;
    }).toList();
  }

  Widget _buildCardPaymentSourceSelector({
    required List<Map<String, dynamic>> sourceAccounts,
    required int? selectedSourceAccountId,
    required String cardName,
    required ValueChanged<int?> onChanged,
  }) {
    final selectedSource = sourceAccounts
        .cast<Map<String, dynamic>?>()
        .firstWhere(
          (account) => account?['id'] == selectedSourceAccountId,
          orElse: () => null,
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DropdownButtonFormField<int?>(
          key: ValueKey('card-source-${selectedSource?['id']}'),
          initialValue: selectedSource == null ? null : selectedSourceAccountId,
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'Desde qué cuenta pago',
            prefixIcon: Icon(Icons.account_balance_wallet_outlined),
          ),
          items: [
            const DropdownMenuItem<int?>(
              value: null,
              child: Text('Sin cuenta origen (solo tarjeta)'),
            ),
            ...sourceAccounts.map((account) {
              final curr = account['currency'] as String? ?? 'PEN';
              final bal = (account['balance'] as num? ?? 0).toDouble();
              return DropdownMenuItem<int?>(
                value: account['id'] as int,
                child: Text(
                  '${account['name']} • $curr (${_format(bal, curr)})',
                  overflow: TextOverflow.ellipsis,
                ),
              );
            }),
          ],
          onChanged: onChanged,
        ),
        const SizedBox(height: 4),
        Text(
          selectedSource != null
              ? 'Se descontará el pago de ${selectedSource['name']} y se abonará a $cardName.'
              : 'Solo registrará el abono en $cardName sin descontar saldo de otra cuenta.',
          style: const TextStyle(fontSize: 12, color: Colors.grey),
        ),
      ],
    );
  }

  Future<bool> _executeCardDebtPayment({
    required BuildContext modalContext,
    required Map<String, dynamic> cardAccount,
    required int? sourceAccountId,
    required String paymentCurrency,
    required double paymentAmount,
    required double debtAdjustmentAmount,
    required String description,
    String? adjustmentDescription,
    String? manualRateText,
    List<String> settledPlanIds = const [],
    String? settlementInstallmentPlanId,
    double? installmentPrincipalBalanceAfterPayment,
  }) async {
    final profile = localHouseholdProfile!;
    final memberId =
        profile['activeMemberId'] as String? ?? profile['ownerId'] as String;
    final member = (profile['members'] as List<Map<String, dynamic>>)
        .firstWhere((m) => m['id'] == memberId);
    final cardAccountId = cardAccount['id'] as int;
    final cardCurrency = cardAccount['currency'] as String? ?? 'PEN';
    final sourceAccount = sourceAccountId == null
        ? null
        : accounts.cast<Map<String, dynamic>?>().firstWhere(
            (account) => account?['id'] == sourceAccountId,
            orElse: () => null,
          );
    final sourceCurrency =
        sourceAccount?['currency'] as String? ?? paymentCurrency;
    final needsCardConversion =
        cardCurrency.toUpperCase() != paymentCurrency.toUpperCase();
    final needsSourceConversion =
        sourceAccount != null &&
        sourceCurrency.toUpperCase() != paymentCurrency.toUpperCase();

    final paymentDate = DateTime.now();
    double? usdToPen;
    var exchangeRateSource = 'SAME_CURRENCY';
    ExchangeRateQuote? exchangeRateQuote;

    if (needsCardConversion || needsSourceConversion) {
      final cleanedRate = (manualRateText ?? '').trim().replaceAll(',', '.');
      if (cleanedRate.isNotEmpty) {
        final parsed = double.tryParse(cleanedRate);
        if (parsed == null || !parsed.isFinite || parsed <= 0) {
          if (modalContext.mounted) {
            ScaffoldMessenger.of(modalContext).showSnackBar(
              const SnackBar(
                content: Text('Ingresa un tipo de cambio USD/PEN válido.'),
              ),
            );
          }
          return false;
        }
        usdToPen = parsed;
        exchangeRateSource = 'MANUAL';
      } else {
        try {
          exchangeRateQuote = await ExchangeRateService.getUsdToPenQuote(
            date: paymentDate,
          );
          usdToPen = exchangeRateQuote.usdToPen;
          exchangeRateSource = 'DAILY';
        } catch (error) {
          if (modalContext.mounted) {
            ScaffoldMessenger.of(modalContext).showSnackBar(
              SnackBar(
                content: Text(
                  'No se pudo obtener el cambio del día ($error). Puedes ingresar el tipo de cambio manualmente.',
                ),
              ),
            );
          }
          return false;
        }
      }
    }

    double convertToCurrency(double value, String targetCurrency) {
      if (value <= 0 ||
          targetCurrency.toUpperCase() == paymentCurrency.toUpperCase()) {
        return value;
      }
      return ExchangeRateService.convert(
        amount: value,
        from: paymentCurrency,
        to: targetCurrency,
        usdToPen: usdToPen!,
      );
    }

    final cardPaymentAccountAmount = convertToCurrency(
      paymentAmount,
      cardCurrency,
    );
    final sourcePaymentAccountAmount = sourceAccount == null
        ? null
        : convertToCurrency(paymentAmount, sourceCurrency);
    final cardAdjustmentAccountAmount = debtAdjustmentAmount.abs() <= 0.005
        ? 0.0
        : convertToCurrency(debtAdjustmentAmount.abs(), cardCurrency);
    final cardExchangeRate = needsCardConversion
        ? (paymentAmount > 0
              ? cardPaymentAccountAmount / paymentAmount
              : cardAdjustmentAccountAmount / debtAdjustmentAmount.abs())
        : null;
    final sourceExchangeRate =
        needsSourceConversion &&
            paymentAmount > 0 &&
            sourcePaymentAccountAmount != null
        ? sourcePaymentAccountAmount / paymentAmount
        : null;

    if (!modalContext.mounted) return false;
    await LocalDbService.recordCardDebtPayment(
      cardAccountId: cardAccountId,
      sourceAccountId: sourceAccountId,
      paymentCurrency: paymentCurrency,
      paymentAmount: paymentAmount,
      cardPaymentAccountAmount: cardPaymentAccountAmount,
      sourcePaymentAccountAmount: sourcePaymentAccountAmount,
      debtAdjustmentAmount: debtAdjustmentAmount,
      cardAdjustmentAccountAmount: cardAdjustmentAccountAmount,
      date: paymentDate.toIso8601String().split('T')[0],
      description: description,
      adjustmentDescription: adjustmentDescription,
      householdId: profile['id'] as String,
      memberId: memberId,
      paidBy: member['name'] as String,
      cardExchangeRate: cardExchangeRate,
      sourceExchangeRate: sourceExchangeRate,
      exchangeRateSource: exchangeRateSource,
      exchangeRateProvider: exchangeRateQuote?.provider,
      exchangeRateDate: exchangeRateQuote?.date
          .toIso8601String()
          .split('T')
          .first,
      settledPlanIds: settledPlanIds,
      settlementInstallmentPlanId: settlementInstallmentPlanId,
      installmentPrincipalBalanceAfterPayment:
          installmentPrincipalBalanceAfterPayment,
    );
    return true;
  }

  Future<void> _liquidateInstallmentPlan(Map<String, dynamic> plan) async {
    final planId = plan['installmentPlanId'] as String;
    final txList = allTransactions.cast<Map<String, dynamic>>();
    final total = (plan['installmentTotal'] as num).toInt();
    final pending = CardDebtSettlementService.pendingInstallmentsCount(
      plan,
      txList,
    );
    if (pending <= 0) return;

    final cardAccount = accounts.cast<Map<String, dynamic>>().firstWhere(
      (a) => a['id'] == plan['accountId'],
    );
    final cardId = cardAccount['id'] as int;
    final cardCurrency = cardAccount['currency'] as String? ?? 'PEN';
    final installmentCurrency = CardDebtSettlementService.installmentCurrency(
      plan,
      cardCurrency,
    );
    if (!ExchangeRateService.accountSupportsCurrency(
      accountCurrency: cardCurrency,
      transactionCurrency: installmentCurrency,
      multiCurrency:
          cardAccount['multiCurrency'] == 1 ||
          cardAccount['multiCurrency'] == true,
    )) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'La cuenta ya no admite movimientos en $installmentCurrency.',
          ),
        ),
      );
      return;
    }

    final debtBalances = _creditCardDebtByCurrency(cardId);
    final currentCardDebt = debtBalances[installmentCurrency] ?? 0;
    final cardTxInCurrency = txList.where(
      (tx) =>
          tx['accountId'] == cardId &&
          (tx['currency'] as String? ?? cardCurrency).toUpperCase() ==
              installmentCurrency.toUpperCase(),
    );
    final planRemainingDebt = CardDebtSettlementService.planRemainingLedgerDebt(
      currentCardDebt: currentCardDebt,
      plan: plan,
      transactions: cardTxInCurrency,
    );
    final otherCardDebt = CardDebtSettlementService.otherCardDebtForPlan(
      currentCardDebt: currentCardDebt,
      plan: plan,
      transactions: cardTxInCurrency,
    );
    final annualTea =
        (plan['installmentTea'] as num?)?.toDouble() ??
        (cardAccount['installmentTea'] as num? ?? 0).toDouble();
    final estimatedPrincipal =
        CardDebtSettlementService.estimatedRemainingPrincipal(
          plan: plan,
          transactions: txList,
          fallbackAnnualTeaPercent: annualTea,
        );

    final payoffCtrl = TextEditingController(
      text: estimatedPrincipal.toStringAsFixed(2),
    );
    final manualRateCtrl = TextEditingController();
    final sourceAccounts = _eligibleCardPaymentSourceAccounts(
      cardAccountId: cardId,
      paymentCurrency: installmentCurrency,
    );
    int? selectedSourceAccountId = _defaultCardPaymentSourceAccountId(
      sourceAccounts,
      installmentCurrency,
    );

    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setM) {
          final parsedPayoff =
              double.tryParse(payoffCtrl.text.replaceAll(',', '.')) ?? 0;
          final calculation =
              CardDebtSettlementService.computePlanOnlyLiquidation(
                planRemainingDebt: estimatedPrincipal,
                recordedPlanDebt: planRemainingDebt,
                paymentAmount: parsedPayoff,
              );
          final sourceAccount = selectedSourceAccountId == null
              ? null
              : sourceAccounts.cast<Map<String, dynamic>?>().firstWhere(
                  (a) => a?['id'] == selectedSourceAccountId,
                  orElse: () => null,
                );
          final sourceCurrency =
              sourceAccount?['currency'] as String? ?? installmentCurrency;
          final needsExchangeRate =
              cardCurrency.toUpperCase() != installmentCurrency.toUpperCase() ||
              (sourceAccount != null &&
                  sourceCurrency.toUpperCase() !=
                      installmentCurrency.toUpperCase());
          final isValid = parsedPayoff > 0 && parsedPayoff.isFinite;
          final planTitle = plan['description']?.toString().isNotEmpty == true
              ? plan['description'].toString()
              : 'Compra en cuotas';

          return SafeArea(
            child: Padding(
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 18,
                bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
              ),
              child: Material(
                color: Theme.of(ctx).cardColor,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(24),
                ),
                child: SingleChildScrollView(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Liquidar cuotas pendientes',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '$planTitle • ${cardAccount['name']} • $pending de $total cuotas pendientes',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Colors.grey,
                          ),
                        ),
                        const SizedBox(height: 14),
                        _buildCardPaymentSourceSelector(
                          sourceAccounts: sourceAccounts,
                          selectedSourceAccountId: selectedSourceAccountId,
                          cardName: cardAccount['name'] as String,
                          onChanged: (value) =>
                              setM(() => selectedSourceAccountId = value),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: payoffCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          onChanged: (_) => setM(() {}),
                          decoration: InputDecoration(
                            labelText:
                                'Capital de liquidación ($installmentCurrency)',
                            helperText:
                                'Se estima el capital pendiente, no la suma de cuotas futuras. Usa el monto exacto de “Dirigir pago” si difiere; el ajuste solo cuadra el saldo registrado, no añade intereses futuros.',
                            prefixIcon: const Icon(Icons.payments_outlined),
                          ),
                        ),
                        if (needsExchangeRate) ...[
                          const SizedBox(height: 12),
                          TextField(
                            controller: manualRateCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Tipo de cambio USD/PEN (opcional)',
                              hintText: 'Vacío = usar cambio del día',
                              prefixIcon: Icon(Icons.currency_exchange),
                            ),
                          ),
                        ],
                        const SizedBox(height: 14),
                        Card(
                          color: AppColors.pastelHoney.withValues(alpha: 0.12),
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Column(
                              children: [
                                _paymentSimulationRow(
                                  'Capital pendiente estimado (sin intereses futuros)',
                                  calculation.currentDebt,
                                  currency: installmentCurrency,
                                ),
                                if (calculation.hasAdjustment)
                                  _paymentSimulationRow(
                                    'Ajuste para cuadrar el saldo registrado',
                                    calculation.adjustmentAmount,
                                    currency: installmentCurrency,
                                    showSigned: true,
                                  ),
                                _paymentSimulationRow(
                                  'Pago de liquidación',
                                  calculation.paymentAmount,
                                  currency: installmentCurrency,
                                ),
                                const Divider(),
                                _paymentSimulationRow(
                                  'Deuda restante de este plan',
                                  calculation.debtAfterPayment,
                                  currency: installmentCurrency,
                                  emphasize: true,
                                ),
                                Align(
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    otherCardDebt > 0.005
                                        ? 'El plan "$planTitle" quedará en $total/$total pagadas. Otras deudas de ${cardAccount['name']} (${_format(otherCardDebt, installmentCurrency)}) se mantienen sin cambios.'
                                        : 'El plan "$planTitle" quedará marcado como $total/$total pagadas.',
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: Colors.grey,
                                    ),
                                  ),
                                ),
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
                                    final ok = await _executeCardDebtPayment(
                                      modalContext: ctx,
                                      cardAccount: cardAccount,
                                      sourceAccountId: selectedSourceAccountId,
                                      paymentCurrency: installmentCurrency,
                                      paymentAmount: calculation.paymentAmount,
                                      debtAdjustmentAmount:
                                          calculation.adjustmentAmount,
                                      description:
                                          'Liquidación de cuotas • $planTitle',
                                      adjustmentDescription:
                                          'Ajuste de saldo según pago dirigido • $planTitle',
                                      manualRateText: manualRateCtrl.text,
                                      settledPlanIds: [planId],
                                      settlementInstallmentPlanId: planId,
                                      installmentPrincipalBalanceAfterPayment:
                                          0,
                                    );
                                    if (!ok) return;
                                    if (ctx.mounted) Navigator.pop(ctx);
                                    await loadLocalData();
                                  }
                                : null,
                            icon: const Icon(Icons.done_all_outlined),
                            label: Text(
                              isValid
                                  ? 'Liquidar cuotas por ${_format(calculation.paymentAmount, installmentCurrency)}'
                                  : 'Revisa los montos ingresados',
                            ),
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

  Widget _cardPaymentSection({
    required String title,
    required IconData icon,
    required Widget child,
    String? subtitle,
  }) {
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 19, color: AppColors.pastelLavender),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            if (subtitle != null) ...[
              const SizedBox(height: 4),
              Text(
                subtitle,
                style: const TextStyle(fontSize: 12, color: Colors.grey),
              ),
            ],
            const SizedBox(height: 12),
            child,
          ],
        ),
      ),
    );
  }

  Future<void> _showCardPaymentSimulator({int? initialCardAccountId}) async {
    final creditCards = accounts
        .where(
          (account) => (account['type'] as String? ?? '')
              .toLowerCase()
              .contains('crédito'),
        )
        .cast<Map<String, dynamic>>()
        .toList();
    if (creditCards.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Crea una tarjeta de crédito antes de registrar un abono.',
          ),
        ),
      );
      return;
    }
    final schedulesByAccount = <int, Map<String, dynamic>>{};
    for (final card in creditCards) {
      final accountId = card['id'] as int;
      final rows = await LocalDbService.getCardPaymentSchedules(accountId);
      schedulesByAccount[accountId] = {
        for (final row in rows) row['billingMonth'] as String: row,
      };
    }
    var selectedAccountId =
        creditCards.any((account) => account['id'] == initialCardAccountId)
        ? initialCardAccountId!
        : creditCards.first['id'] as int;
    final initialSelectedCard = creditCards.firstWhere(
      (account) => account['id'] == selectedAccountId,
    );
    var selectedPaymentCurrency =
        initialSelectedCard['currency'] as String? ?? 'PEN';
    var paymentMode = 'MONTHLY';
    var cutoffDate = _defaultStatementDate(initialSelectedCard, DateTime.now());
    final initialDebt =
        _creditCardDebtByCurrency(selectedAccountId)[selectedPaymentCurrency] ??
        0;
    final amountCtrl = TextEditingController();
    final targetDebtCtrl = TextEditingController(
      text: initialDebt.toStringAsFixed(2),
    );
    final manualRateCtrl = TextEditingController();
    var adjustDebtEnabled = false;
    var selectedSourceAccountId = _defaultCardPaymentSourceAccountId(
      _eligibleCardPaymentSourceAccounts(
        cardAccountId: selectedAccountId,
        paymentCurrency: selectedPaymentCurrency,
      ),
      selectedPaymentCurrency,
    );
    var settledPlanIds = _pendingPlansForCard(
      selectedAccountId,
      selectedPaymentCurrency,
    ).map((plan) => plan['installmentPlanId'] as String).toSet();

    void syncForCardOrCurrencyChange() {
      final currentDebt =
          _creditCardDebtByCurrency(
            selectedAccountId,
          )[selectedPaymentCurrency] ??
          0;
      targetDebtCtrl.text = currentDebt.toStringAsFixed(2);
      amountCtrl.clear();
      adjustDebtEnabled = false;
      final sources = _eligibleCardPaymentSourceAccounts(
        cardAccountId: selectedAccountId,
        paymentCurrency: selectedPaymentCurrency,
      );
      selectedSourceAccountId = _defaultCardPaymentSourceAccountId(
        sources,
        selectedPaymentCurrency,
      );
      settledPlanIds = _pendingPlansForCard(
        selectedAccountId,
        selectedPaymentCurrency,
      ).map((plan) => plan['installmentPlanId'] as String).toSet();
    }

    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setM) {
          final selectedAccount = creditCards.firstWhere(
            (account) => account['id'] == selectedAccountId,
          );
          final accountCurrency =
              selectedAccount['currency'] as String? ?? 'PEN';
          final multiCurrency =
              selectedAccount['multiCurrency'] == 1 ||
              selectedAccount['multiCurrency'] == true;
          final debtBalances = _creditCardDebtByCurrency(selectedAccountId);
          final debt = debtBalances[selectedPaymentCurrency] ?? 0;
          cutoffDate = _cardStatementDate(
            selectedAccount,
            cutoffDate,
            schedulesByAccount,
          );
          final paymentDueDate = _cardPaymentDueDate(
            selectedAccount,
            cutoffDate,
            schedulesByAccount,
          );
          final periodStart = CardPaymentSchedule.periodStart(cutoffDate);
          final monthly = _estimatedMonthlyCardPayment(
            selectedAccountId,
            cutoffDate,
            selectedPaymentCurrency,
          );
          final monthlyPaymentDetails = _monthlyCardPaymentDetails(
            selectedAccountId,
            cutoffDate,
            selectedPaymentCurrency,
          );
          final informedMinimum = _cardMinimumPaymentAmount(
            selectedAccount,
            cutoffDate,
            schedulesByAccount,
          );
          final minimumPercentage =
              (selectedAccount['minimumPaymentPercentage'] as num?)
                  ?.toDouble() ??
              0;
          final estimatedMinimum = CardPaymentSchedule.estimateMinimumPayment(
            debt: debt,
            percentage: minimumPercentage,
          );
          final minimumPayment = informedMinimum ?? estimatedMinimum;
          final minimumIsInformed = informedMinimum != null;

          final parsedTargetDebt = (paymentMode == 'TOTAL' || adjustDebtEnabled)
              ? (double.tryParse(targetDebtCtrl.text.replaceAll(',', '.')) ??
                    debt)
              : debt;
          final rawCustomPayment = paymentMode == 'TOTAL'
              ? parsedTargetDebt
              : paymentMode == 'MONTHLY'
              ? monthly
              : paymentMode == 'MINIMUM'
              ? minimumPayment
              : (double.tryParse(amountCtrl.text.replaceAll(',', '.')) ?? 0);
          final simulation = CardDebtSettlementService.computeTotalPayoff(
            currentDebt: debt,
            targetTotalDebt: parsedTargetDebt,
            customPaymentAmount: rawCustomPayment,
          );

          final sourceAccounts = _eligibleCardPaymentSourceAccounts(
            cardAccountId: selectedAccountId,
            paymentCurrency: selectedPaymentCurrency,
          );
          final selectedSource = selectedSourceAccountId == null
              ? null
              : sourceAccounts.cast<Map<String, dynamic>?>().firstWhere(
                  (account) => account?['id'] == selectedSourceAccountId,
                  orElse: () => null,
                );
          final sourceCurrency =
              selectedSource?['currency'] as String? ?? selectedPaymentCurrency;
          final needsExchangeRate =
              accountCurrency.toUpperCase() !=
                  selectedPaymentCurrency.toUpperCase() ||
              (selectedSource != null &&
                  sourceCurrency.toUpperCase() !=
                      selectedPaymentCurrency.toUpperCase());
          final pendingPlans = _pendingPlansForCard(
            selectedAccountId,
            selectedPaymentCurrency,
          );
          final cardTransactionsInCurrency = allTransactions
              .cast<Map<String, dynamic>>()
              .where(
                (tx) =>
                    tx['accountId'] == selectedAccountId &&
                    (tx['currency'] as String? ?? accountCurrency)
                            .toUpperCase() ==
                        selectedPaymentCurrency.toUpperCase(),
              );
          final planBalances = <String, double>{};
          for (final plan in pendingPlans) {
            final id = plan['installmentPlanId'] as String;
            planBalances[id] =
                CardDebtSettlementService.planRemainingLedgerDebt(
                  currentCardDebt: debt,
                  plan: plan,
                  transactions: cardTransactionsInCurrency,
                );
          }
          final planDebtTotal = planBalances.values.fold<double>(
            0,
            (sum, amount) => sum + amount,
          );
          final otherCardDebt = (debt - planDebtTotal)
              .clamp(0, debt)
              .toDouble();
          final exceedsTargetDebt =
              rawCustomPayment > simulation.targetDebt + 0.01;
          final canSettlePlansOnly =
              paymentMode == 'TOTAL' &&
              settledPlanIds.isNotEmpty &&
              simulation.paymentAmount == 0;
          final isValid =
              ((simulation.paymentAmount > 0 && !exceedsTargetDebt) ||
                  (simulation.paymentAmount == 0 && simulation.hasAdjustment) ||
                  canSettlePlansOnly) &&
              parsedTargetDebt >= 0;

          final actionLabel = simulation.paymentAmount > 0
              ? (simulation.hasAdjustment
                    ? 'Ajustar y abonar ${_format(simulation.paymentAmount, selectedPaymentCurrency)}'
                    : 'Registrar abono de ${_format(simulation.paymentAmount, selectedPaymentCurrency)}')
              : simulation.hasAdjustment
              ? 'Guardar ajuste de deuda'
              : 'Indica un monto válido';

          return SafeArea(
            child: Padding(
              padding: EdgeInsets.only(
                left: 12,
                right: 12,
                top: 10,
                bottom: MediaQuery.of(ctx).viewInsets.bottom + 12,
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 620),
                  child: Material(
                    color: Theme.of(ctx).cardColor,
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(24),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: SingleChildScrollView(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Center(
                              child: Container(
                                width: 36,
                                height: 4,
                                decoration: BoxDecoration(
                                  color: Theme.of(ctx)
                                      .colorScheme
                                      .onSurfaceVariant
                                      .withValues(alpha: 0.3),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                              ),
                            ),
                            const SizedBox(height: 14),
                            Row(
                              children: [
                                const Icon(
                                  Icons.credit_card_outlined,
                                  color: AppColors.pastelLavender,
                                ),
                                const SizedBox(width: 10),
                                const Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Pago de tarjeta',
                                        style: TextStyle(
                                          fontSize: 20,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                      SizedBox(height: 2),
                                      Text(
                                        'Revisa el cálculo antes de registrar.',
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: Colors.grey,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Cerrar',
                                  onPressed: () => Navigator.pop(ctx),
                                  icon: const Icon(Icons.close),
                                ),
                              ],
                            ),
                            const SizedBox(height: 16),
                            _cardPaymentSection(
                              title: 'Tarjeta y origen del dinero',
                              icon: Icons.account_balance_wallet_outlined,
                              child: Column(
                                children: [
                                  DropdownButtonFormField<int>(
                                    initialValue: selectedAccountId,
                                    decoration: const InputDecoration(
                                      labelText: 'Tarjeta',
                                      prefixIcon: Icon(
                                        Icons.credit_card_outlined,
                                      ),
                                    ),
                                    items: creditCards
                                        .map(
                                          (account) => DropdownMenuItem<int>(
                                            value: account['id'] as int,
                                            child: Text(
                                              account['name'] as String,
                                            ),
                                          ),
                                        )
                                        .toList(),
                                    onChanged: (value) => setM(() {
                                      selectedAccountId = value!;
                                      final account = creditCards.firstWhere(
                                        (item) => item['id'] == value,
                                      );
                                      selectedPaymentCurrency =
                                          account['currency'] as String? ??
                                          'PEN';
                                      cutoffDate = _defaultStatementDate(
                                        account,
                                        DateTime.now(),
                                      );
                                      syncForCardOrCurrencyChange();
                                    }),
                                  ),
                                  if (multiCurrency) ...[
                                    const SizedBox(height: 8),
                                    DropdownButtonFormField<String>(
                                      initialValue: selectedPaymentCurrency,
                                      decoration: const InputDecoration(
                                        labelText: 'Moneda del abono',
                                        prefixIcon: Icon(
                                          Icons.currency_exchange,
                                        ),
                                      ),
                                      items: [
                                        DropdownMenuItem(
                                          value: accountCurrency,
                                          child: Text(accountCurrency),
                                        ),
                                        if (ExchangeRateService.accountSupportsCurrency(
                                              accountCurrency: accountCurrency,
                                              transactionCurrency: 'USD',
                                              multiCurrency: true,
                                            ) &&
                                            accountCurrency != 'USD')
                                          const DropdownMenuItem(
                                            value: 'USD',
                                            child: Text('USD'),
                                          ),
                                        if (ExchangeRateService.accountSupportsCurrency(
                                              accountCurrency: accountCurrency,
                                              transactionCurrency: 'PEN',
                                              multiCurrency: true,
                                            ) &&
                                            accountCurrency != 'PEN')
                                          const DropdownMenuItem(
                                            value: 'PEN',
                                            child: Text('PEN'),
                                          ),
                                      ],
                                      onChanged: (value) => setM(() {
                                        selectedPaymentCurrency =
                                            value ?? accountCurrency;
                                        syncForCardOrCurrencyChange();
                                      }),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      selectedPaymentCurrency == accountCurrency
                                          ? 'El abono se registrará en la moneda base de la tarjeta.'
                                          : 'El equivalente en $accountCurrency se calculará con el cambio del día o el que indiques.',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: Colors.grey,
                                      ),
                                    ),
                                  ],
                                  const SizedBox(height: 8),
                                  _buildCardPaymentSourceSelector(
                                    sourceAccounts: sourceAccounts,
                                    selectedSourceAccountId:
                                        selectedSourceAccountId,
                                    cardName: selectedAccount['name'] as String,
                                    onChanged: (value) => setM(
                                      () => selectedSourceAccountId = value,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 10),
                            _cardPaymentSection(
                              title: '¿Cuánto quieres pagar?',
                              icon: Icons.payments_outlined,
                              subtitle:
                                  'Elige una opción para calcular el abono.',
                              child: DropdownButtonFormField<String>(
                                initialValue: paymentMode,
                                decoration: const InputDecoration(
                                  labelText: 'Tipo de pago',
                                  prefixIcon: Icon(Icons.tune_outlined),
                                ),
                                items: const [
                                  DropdownMenuItem(
                                    value: 'MONTHLY',
                                    child: Text('Pago del mes'),
                                  ),
                                  DropdownMenuItem(
                                    value: 'TOTAL',
                                    child: Text('Pago total'),
                                  ),
                                  DropdownMenuItem(
                                    value: 'MINIMUM',
                                    child: Text('Pago mínimo'),
                                  ),
                                  DropdownMenuItem(
                                    value: 'ADVANCE',
                                    child: Text('Adelanto'),
                                  ),
                                ],
                                onChanged: (value) {
                                  if (value == null) return;
                                  setM(() {
                                    paymentMode = value;
                                    if (paymentMode == 'TOTAL') {
                                      targetDebtCtrl.text = debt
                                          .toStringAsFixed(2);
                                      amountCtrl.clear();
                                      settledPlanIds = pendingPlans
                                          .map(
                                            (plan) =>
                                                plan['installmentPlanId']
                                                    as String,
                                          )
                                          .toSet();
                                    } else {
                                      if (!adjustDebtEnabled) {
                                        targetDebtCtrl.text = debt
                                            .toStringAsFixed(2);
                                      }
                                      if (paymentMode == 'MONTHLY' ||
                                          paymentMode == 'MINIMUM') {
                                        amountCtrl.clear();
                                      }
                                    }
                                  });
                                },
                              ),
                            ),
                            const SizedBox(height: 10),
                            _cardPaymentSection(
                              title: 'Periodo de facturación',
                              icon: Icons.event_outlined,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Compras: ${DateFormat('dd/MM/yyyy').format(periodStart)} – ${DateFormat('dd/MM/yyyy').format(cutoffDate)}',
                                    style: const TextStyle(fontSize: 13),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    'Corte ${DateFormat('dd/MM/yyyy').format(cutoffDate)}  ·  Vence ${DateFormat('dd/MM/yyyy').format(paymentDueDate)}',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: Colors.grey,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Align(
                                    alignment: Alignment.centerLeft,
                                    child: OutlinedButton.icon(
                                      onPressed: () => _editCardPaymentSchedule(
                                        selectedAccount,
                                        cutoffDate,
                                        paymentDueDate,
                                        schedulesByAccount,
                                        setM,
                                        (statement, payment) {
                                          cutoffDate = statement;
                                        },
                                      ),
                                      icon: const Icon(
                                        Icons.edit_calendar_outlined,
                                        size: 18,
                                      ),
                                      label: const Text('Editar fechas'),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 10),
                            _cardPaymentSection(
                              title: 'Ajustes del pago',
                              icon: Icons.settings_outlined,
                              child: Column(
                                children: [
                                  if (paymentMode != 'TOTAL')
                                    SwitchListTile.adaptive(
                                      contentPadding: EdgeInsets.zero,
                                      dense: true,
                                      title: const Text(
                                        'Modificar deuda total real',
                                        style: TextStyle(fontSize: 14),
                                      ),
                                      subtitle: const Text(
                                        'Úsalo si tu banco muestra otra deuda por intereses o comisiones.',
                                        style: TextStyle(fontSize: 12),
                                      ),
                                      value: adjustDebtEnabled,
                                      onChanged: (value) => setM(() {
                                        adjustDebtEnabled = value;
                                        if (value) {
                                          targetDebtCtrl.text = debt
                                              .toStringAsFixed(2);
                                        }
                                      }),
                                    ),
                                  if (paymentMode == 'TOTAL' ||
                                      adjustDebtEnabled) ...[
                                    TextField(
                                      controller: targetDebtCtrl,
                                      keyboardType:
                                          const TextInputType.numberWithOptions(
                                            decimal: true,
                                          ),
                                      onChanged: (_) => setM(() {}),
                                      decoration: InputDecoration(
                                        labelText:
                                            'Deuda total real ($selectedPaymentCurrency)',
                                        helperText:
                                            'Deuda calculada en la app: ${_format(debt, selectedPaymentCurrency)}. Modifícala si hay intereses o diferencias.',
                                        prefixIcon: const Icon(
                                          Icons.tune_outlined,
                                        ),
                                        prefixText:
                                            selectedPaymentCurrency == 'USD'
                                            ? 'US\$ '
                                            : selectedPaymentCurrency == 'PEN'
                                            ? 'S/ '
                                            : '$selectedPaymentCurrency ',
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                  ],
                                ],
                              ),
                            ),
                            const SizedBox(height: 10),
                            if (paymentMode == 'ADVANCE' ||
                                needsExchangeRate) ...[
                              _cardPaymentSection(
                                title: 'Monto y conversión',
                                icon: Icons.currency_exchange,
                                child: Column(
                                  children: [
                                    if (paymentMode == 'ADVANCE') ...[
                                      TextField(
                                        controller: amountCtrl,
                                        autofocus: true,
                                        keyboardType:
                                            const TextInputType.numberWithOptions(
                                              decimal: true,
                                            ),
                                        onChanged: (_) => setM(() {}),
                                        decoration: InputDecoration(
                                          labelText:
                                              'Monto del adelanto (0 = solo ajustar)',
                                          prefixText:
                                              selectedPaymentCurrency == 'USD'
                                              ? 'US\$ '
                                              : selectedPaymentCurrency == 'PEN'
                                              ? 'S/ '
                                              : '$selectedPaymentCurrency ',
                                        ),
                                      ),
                                      if (needsExchangeRate)
                                        const SizedBox(height: 10),
                                    ],
                                    if (needsExchangeRate)
                                      TextField(
                                        controller: manualRateCtrl,
                                        keyboardType:
                                            const TextInputType.numberWithOptions(
                                              decimal: true,
                                            ),
                                        decoration: const InputDecoration(
                                          labelText:
                                              'Tipo de cambio USD/PEN (opcional)',
                                          helperText:
                                              'Déjalo vacío para usar el cambio del día.',
                                          prefixIcon: Icon(
                                            Icons.currency_exchange,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                            if (paymentMode == 'TOTAL' ||
                                paymentMode == 'MONTHLY') ...[
                              _cardPaymentSection(
                                title: 'Detalle del cálculo',
                                icon: Icons.receipt_long_outlined,
                                subtitle: paymentMode == 'TOTAL'
                                    ? 'Elige qué planes marcar como liquidados.'
                                    : 'Cuotas y consumos considerados para este periodo.',
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    if (paymentMode == 'TOTAL') ...[
                                      if (otherCardDebt > 0.005)
                                        ListTile(
                                          contentPadding: EdgeInsets.zero,
                                          dense: true,
                                          leading: const Icon(
                                            Icons.credit_card_outlined,
                                          ),
                                          title: const Text(
                                            'Otros consumos y cargos',
                                          ),
                                          subtitle: const Text(
                                            'No pertenecen a los planes de cuotas',
                                          ),
                                          trailing: Text(
                                            _format(
                                              otherCardDebt,
                                              selectedPaymentCurrency,
                                            ),
                                          ),
                                        ),
                                      if (pendingPlans.isEmpty)
                                        const Padding(
                                          padding: EdgeInsets.symmetric(
                                            vertical: 8,
                                          ),
                                          child: Text(
                                            'No hay planes de cuotas pendientes en esta moneda.',
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: Colors.grey,
                                            ),
                                          ),
                                        ),
                                      ...pendingPlans.map((plan) {
                                        final planId =
                                            plan['installmentPlanId'] as String;
                                        final total =
                                            (plan['installmentTotal'] as num)
                                                .toInt();
                                        final pending =
                                            CardDebtSettlementService.pendingInstallmentsCount(
                                              plan,
                                              allTransactions
                                                  .cast<Map<String, dynamic>>(),
                                            );
                                        final planTitle =
                                            plan['description']
                                                    ?.toString()
                                                    .isNotEmpty ==
                                                true
                                            ? plan['description'].toString()
                                            : 'Compra en cuotas';
                                        return CheckboxListTile(
                                          contentPadding: EdgeInsets.zero,
                                          dense: true,
                                          value: settledPlanIds.contains(
                                            planId,
                                          ),
                                          title: Text(planTitle),
                                          subtitle: Text(
                                            '${_format(planBalances[planId] ?? 0, selectedPaymentCurrency)} • $pending de $total cuotas pendientes',
                                          ),
                                          onChanged: (checked) => setM(() {
                                            if (checked == true) {
                                              settledPlanIds.add(planId);
                                            } else {
                                              settledPlanIds.remove(planId);
                                            }
                                          }),
                                        );
                                      }),
                                    ],
                                    if (paymentMode == 'MONTHLY') ...[
                                      if (monthlyPaymentDetails.isEmpty)
                                        const Padding(
                                          padding: EdgeInsets.symmetric(
                                            vertical: 8,
                                          ),
                                          child: Text(
                                            'No hay cuotas ni consumos en este periodo.',
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: Colors.grey,
                                            ),
                                          ),
                                        )
                                      else
                                        ...monthlyPaymentDetails.map(
                                          (detail) => ListTile(
                                            contentPadding: EdgeInsets.zero,
                                            dense: true,
                                            title: Text(
                                              detail['title'] as String,
                                            ),
                                            subtitle: Text(
                                              detail['subtitle'] as String,
                                            ),
                                            trailing: Text(
                                              _format(
                                                (detail['amount'] as num)
                                                    .toDouble(),
                                                detail['currency'] as String,
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ],
                                ),
                              ),
                            ],
                            if (exceedsTargetDebt) ...[
                              const SizedBox(height: 6),
                              Text(
                                'El pago supera la deuda total (${_format(simulation.targetDebt, selectedPaymentCurrency)}). Activa o edita "Deuda total real" si incluye intereses.',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: AppColors.pastelCoral,
                                ),
                              ),
                            ],
                            Card(
                              color: AppColors.pastelHoney.withValues(
                                alpha: 0.12,
                              ),
                              child: Padding(
                                padding: const EdgeInsets.all(14),
                                child: Column(
                                  children: [
                                    const Align(
                                      alignment: Alignment.centerLeft,
                                      child: Text(
                                        'Resumen estimado',
                                        style: TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                    if (paymentMode == 'MINIMUM') ...[
                                      Text(
                                        minimumIsInformed
                                            ? 'Pago mínimo informado por el estado de cuenta'
                                            : 'Pago mínimo estimado con $minimumPercentage%',
                                        style: const TextStyle(
                                          fontSize: 12,
                                          color: Colors.grey,
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                    ],
                                    for (final entry in debtBalances.entries)
                                      if (entry.value > 0.005)
                                        _paymentSimulationRow(
                                          'Deuda en ${entry.key}',
                                          entry.value,
                                          currency: entry.key,
                                        ),
                                    if (simulation.hasAdjustment) ...[
                                      _paymentSimulationRow(
                                        simulation.isInterestOrCharge
                                            ? 'Ajuste (+ intereses / cargo)'
                                            : 'Ajuste (- descuento / diferencia)',
                                        simulation.adjustmentAmount,
                                        currency: selectedPaymentCurrency,
                                        showSigned: true,
                                      ),
                                      _paymentSimulationRow(
                                        'Deuda total ajustada ($selectedPaymentCurrency)',
                                        simulation.targetDebt,
                                        currency: selectedPaymentCurrency,
                                      ),
                                    ],
                                    _paymentSimulationRow(
                                      paymentMode == 'MONTHLY'
                                          ? 'Pago del mes estimado ($selectedPaymentCurrency)'
                                          : 'Abono a registrar ($selectedPaymentCurrency)',
                                      simulation.paymentAmount,
                                      currency: selectedPaymentCurrency,
                                    ),
                                    const Divider(),
                                    _paymentSimulationRow(
                                      'Deuda $selectedPaymentCurrency después del pago',
                                      simulation.debtAfterPayment,
                                      currency: selectedPaymentCurrency,
                                      emphasize: true,
                                    ),
                                    if (paymentMode == 'MONTHLY')
                                      const Text(
                                        'Incluye una cuota de cada compra financiada pendiente y gastos no financiados del mes seleccionado.',
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: Colors.grey,
                                        ),
                                      ),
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
                                        final desc =
                                            simulation.paymentAmount == 0
                                            ? 'Ajuste de deuda de tarjeta'
                                            : paymentMode == 'MONTHLY'
                                            ? 'Pago del mes de tarjeta'
                                            : paymentMode == 'TOTAL'
                                            ? 'Pago total de tarjeta'
                                            : paymentMode == 'MINIMUM'
                                            ? 'Pago mínimo de tarjeta'
                                            : 'Adelanto de tarjeta';
                                        final ok =
                                            await _executeCardDebtPayment(
                                              modalContext: ctx,
                                              cardAccount: selectedAccount,
                                              sourceAccountId:
                                                  selectedSourceAccountId,
                                              paymentCurrency:
                                                  selectedPaymentCurrency,
                                              paymentAmount:
                                                  simulation.paymentAmount,
                                              debtAdjustmentAmount:
                                                  simulation.adjustmentAmount,
                                              description: desc,
                                              manualRateText:
                                                  manualRateCtrl.text,
                                              settledPlanIds:
                                                  paymentMode == 'TOTAL'
                                                  ? settledPlanIds.toList()
                                                  : const [],
                                            );
                                        if (!ok) return;
                                        if (ctx.mounted) Navigator.pop(ctx);
                                        await loadLocalData();
                                      }
                                    : null,
                                icon: const Icon(Icons.payments_outlined),
                                label: Text(
                                  actionLabel,
                                  maxLines: 2,
                                  textAlign: TextAlign.center,
                                  overflow: TextOverflow.ellipsis,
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
        },
      ),
    );
  }

  Widget _paymentSimulationRow(
    String label,
    double amount, {
    String currency = 'PEN',
    bool emphasize = false,
    bool showSigned = false,
  }) {
    final prefix = showSigned && amount > 0 ? '+' : '';
    final formatted = showSigned && amount < 0
        ? '-${_format(amount.abs(), currency)}'
        : '$prefix${_format(amount, currency)}';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text(
              label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontWeight: emphasize ? FontWeight.bold : FontWeight.normal,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              formatted,
              maxLines: 1,
              textAlign: TextAlign.end,
              overflow: TextOverflow.fade,
              softWrap: false,
              style: TextStyle(
                fontSize: emphasize ? 14 : 13,
                fontWeight: FontWeight.bold,
                color: emphasize
                    ? AppColors.pastelMint
                    : showSigned
                    ? (amount > 0
                          ? AppColors.pastelCoral
                          : AppColors.pastelMint)
                    : null,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBillsAndGoalsTab(bool isWide) {
    final installmentTransactions = allTransactions
        .cast<Map<String, dynamic>>();
    final activeInstallmentPlans = <Map<String, dynamic>>[];
    final archivedInstallmentPlans = <Map<String, dynamic>>[];
    for (final plan in _creditInstallmentPlans()) {
      final shouldArchive =
          CardDebtSettlementService.shouldArchiveSettledInstallmentPlan(
            plan: plan,
            transactions: installmentTransactions,
            now: DateTime.now(),
          );
      (shouldArchive ? archivedInstallmentPlans : activeInstallmentPlans).add(
        plan,
      );
    }
    final showingArchivedPlans =
        _showSettledInstallmentPlans && archivedInstallmentPlans.isNotEmpty;
    final installmentPlans = showingArchivedPlans
        ? archivedInstallmentPlans
        : activeInstallmentPlans;
    return ListView(
      padding: EdgeInsets.symmetric(horizontal: isWide ? 28 : 16, vertical: 16),
      children: [
        _planningHeader(
          title: 'Pagos y cuotas',
          description: 'Ten a la vista tus próximos compromisos.',
          icon: Icons.event_note_outlined,
          accent: AppColors.pastelHoney,
        ),
        const SizedBox(height: 22),
        _planningSectionTitle(
          title: showingArchivedPlans ? 'Cuotas pagadas' : 'Cuotas de tarjeta',
          icon: Icons.credit_card_outlined,
          count: installmentPlans.length,
        ),
        if (!showingArchivedPlans)
          Card(
            margin: const EdgeInsets.only(bottom: 12),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'El gasto se registra una sola vez por el total; los abonos reducen la deuda y quedan como pagos.',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.tonalIcon(
                    onPressed: _showCardPaymentSimulator,
                    icon: const Icon(Icons.calculate_outlined, size: 18),
                    label: const Text('Simular'),
                  ),
                ],
              ),
            ),
          ),
        if (showingArchivedPlans)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: OutlinedButton.icon(
              onPressed: () =>
                  setState(() => _showSettledInstallmentPlans = false),
              icon: const Icon(Icons.arrow_back),
              label: const Text('Volver a cuotas activas'),
            ),
          ),
        if (installmentPlans.isEmpty)
          _planningEmptyState(
            icon: Icons.credit_card_outlined,
            title: showingArchivedPlans
                ? 'Aún no hay cuotas archivadas'
                : 'No hay cuotas activas',
            description: showingArchivedPlans
                ? 'Las cuotas completamente pagadas aparecerán aquí después de siete días.'
                : 'Las compras registradas aparecerán en esta sección.',
          )
        else
          ...installmentPlans.map((plan) {
            final total = (plan['installmentTotal'] as num).toInt();
            final paid = CardDebtSettlementService.paidInstallmentsCount(
              plan,
              installmentTransactions,
            );
            final completedDate =
                CardDebtSettlementService.installmentCompletionDate(
                  plan,
                  installmentTransactions,
                );
            final planAccount = accounts
                .cast<Map<String, dynamic>?>()
                .firstWhere(
                  (account) => account?['id'] == plan['accountId'],
                  orElse: () => null,
                );
            final accountCurrency =
                planAccount?['currency'] as String? ?? 'PEN';
            final installmentCurrency =
                CardDebtSettlementService.installmentCurrency(
                  plan,
                  accountCurrency,
                );
            final amount = CardDebtSettlementService.unitInstallmentAmount(
              plan,
            );
            final purchaseEquivalent = (plan['installmentAmount'] as num)
                .toDouble();
            final convertedAmountLabel = installmentCurrency == accountCurrency
                ? ''
                : ' (≈ ${_format(purchaseEquivalent, accountCurrency)} al cambio de compra)';
            final pending = (total - paid).clamp(0, total).toInt();
            return Card(
              margin: const EdgeInsets.only(bottom: 10),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => _showTransactionDetail(plan),
                child: Padding(
                  padding: const EdgeInsets.all(15),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: AppColors.pastelHoney.withValues(
                                alpha: 0.18,
                              ),
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: const Icon(
                              Icons.credit_card_outlined,
                              color: AppColors.pastelHoney,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              plan['description']?.toString().isNotEmpty == true
                                  ? plan['description'].toString()
                                  : 'Compra en cuotas',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          if (!showingArchivedPlans)
                            IconButton(
                              tooltip: 'Editar cuota',
                              icon: const Icon(Icons.edit_outlined, size: 20),
                              onPressed: () => _editInstallmentPlan(plan),
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          _planningInfoChip(
                            icon: Icons.account_balance_outlined,
                            label: plan['account'].toString(),
                          ),
                          _planningInfoChip(
                            icon: Icons.check_circle_outline,
                            label: '$paid de $total pagadas',
                          ),
                          if (paid >= total)
                            _planningInfoChip(
                              icon: Icons.check_circle_outline,
                              label: completedDate == null
                                  ? 'Pagada'
                                  : 'Pagada ${DateFormat('dd/MM/yyyy').format(completedDate)}',
                              accent: AppColors.pastelMint,
                            )
                          else
                            _planningInfoChip(
                              icon: Icons.hourglass_bottom,
                              label: '$pending pendientes',
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            _format(amount, installmentCurrency),
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w800),
                          ),
                          const SizedBox(width: 6),
                          Padding(
                            padding: const EdgeInsets.only(bottom: 2),
                            child: Text(
                              'por cuota$convertedAmountLabel',
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.onSurfaceVariant,
                                  ),
                            ),
                          ),
                        ],
                      ),
                      if (pending > 0) ...[
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: () =>
                                    _registerInstallmentPayment(plan),
                                icon: const Icon(
                                  Icons.payments_outlined,
                                  size: 18,
                                ),
                                label: const Text('Abonar cuota'),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: FilledButton.tonalIcon(
                                onPressed: () =>
                                    _liquidateInstallmentPlan(plan),
                                icon: const Icon(
                                  Icons.done_all_outlined,
                                  size: 18,
                                ),
                                label: const Text('Liquidar'),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            );
          }),
        if (!showingArchivedPlans && archivedInstallmentPlans.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: OutlinedButton.icon(
              onPressed: () =>
                  setState(() => _showSettledInstallmentPlans = true),
              icon: const Icon(Icons.history),
              label: Text(
                'Ver cuotas pagadas (${archivedInstallmentPlans.length})',
              ),
            ),
          ),
        const SizedBox(height: 18),
        _planningSectionTitle(
          title: 'Pagos fijos y suscripciones',
          icon: Icons.calendar_month_outlined,
          count: subscriptions.length,
        ),
        Card(
          margin: const EdgeInsets.only(bottom: 12),
          child: Padding(
            padding: const EdgeInsets.all(13),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.info_outline,
                  size: 19,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    'El registro automático crea el gasto al vencer; no realiza cargos bancarios.',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (subscriptions.isEmpty)
          _planningEmptyState(
            icon: Icons.calendar_month_outlined,
            title: 'No hay pagos fijos registrados',
            description: 'Usa + para agregar una suscripción o un pago fijo.',
          )
        else
          ...subscriptions.map((s) {
            final item = Map<String, dynamic>.from(s as Map);
            final subscriptionId = item['id'] as int;
            final dueDate = _nextSubscriptionDueDate(item);
            final dueDateString = AutomaticPaymentSchedule.formatDate(dueDate);
            final paidPayment = _subscriptionPaymentForDueDate(
              subscriptionId,
              dueDate,
            );
            final paymentHistory = _subscriptionPaymentHistory(subscriptionId);
            final lastPayment = paymentHistory.isEmpty
                ? null
                : paymentHistory.first;
            final curr = s['currency'] as String? ?? 'PEN';
            final autoPayment = (s['autoPayment'] as int? ?? 0) == 1;
            final variableAmount =
                (s['amountType'] as String? ?? 'FIXED') == 'VARIABLE';
            final estimatedAmount = (s['amount'] as num?)?.toDouble() ?? 0;
            final paidDate = paidPayment == null
                ? null
                : DateTime.tryParse(paidPayment['date'] as String? ?? '');
            final lastDueDate = lastPayment == null
                ? null
                : DateTime.tryParse(
                    lastPayment['subscriptionDueDate'] as String? ?? '',
                  );
            final lastPaidDate = lastPayment == null
                ? null
                : DateTime.tryParse(lastPayment['date'] as String? ?? '');
            return Card(
              margin: const EdgeInsets.only(bottom: 10),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => _showSubDialog(subscriptionToEdit: item),
                child: Padding(
                  padding: const EdgeInsets.all(15),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: AppColors.pastelHoney.withValues(
                                alpha: 0.18,
                              ),
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: const Icon(
                              Icons.calendar_month_outlined,
                              color: AppColors.pastelHoney,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  s['name'],
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  'Día ${s['dueDay']} · ${s['accountName']}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(
                                        color: Theme.of(
                                          context,
                                        ).colorScheme.onSurfaceVariant,
                                      ),
                                ),
                              ],
                            ),
                          ),
                          PopupMenuButton<String>(
                            tooltip: 'Opciones',
                            onSelected: (value) {
                              if (value == 'edit') {
                                _showSubDialog(subscriptionToEdit: item);
                              } else if (value == 'link-existing') {
                                _linkExistingSubscriptionPayment(item);
                              } else {
                                _showSubscriptionAutomationDialog(item);
                              }
                            },
                            itemBuilder: (context) => const [
                              PopupMenuItem(
                                value: 'edit',
                                child: Text('Editar pago'),
                              ),
                              PopupMenuItem(
                                value: 'automation',
                                child: Text('Recordatorios y automatización'),
                              ),
                              PopupMenuItem(
                                value: 'link-existing',
                                child: Text('Vincular gasto existente'),
                              ),
                            ],
                          ),
                        ],
                      ),
                      if (variableAmount || autoPayment) ...[
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            if (variableAmount)
                              _planningInfoChip(
                                icon: Icons.tune,
                                label: 'Monto variable',
                              ),
                            if (autoPayment)
                              _planningInfoChip(
                                icon: Icons.autorenew,
                                label: 'Registro automático',
                              ),
                          ],
                        ),
                      ],
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Theme.of(context)
                              .colorScheme
                              .surfaceContainerHighest
                              .withValues(alpha: 0.55),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'PRÓXIMO VENCIMIENTO',
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelSmall
                                        ?.copyWith(
                                          letterSpacing: 0.6,
                                          color: Theme.of(
                                            context,
                                          ).colorScheme.onSurfaceVariant,
                                        ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    DateFormat('dd/MM/yyyy').format(dueDate),
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleSmall
                                        ?.copyWith(fontWeight: FontWeight.w800),
                                  ),
                                ],
                              ),
                            ),
                            _planningInfoChip(
                              icon: paidPayment == null
                                  ? Icons.schedule
                                  : Icons.check_circle_outline,
                              label: paidPayment == null
                                  ? 'Por pagar'
                                  : paidDate == null
                                  ? 'Pagado'
                                  : 'Pagado ${DateFormat('dd/MM').format(paidDate)}',
                              accent: paidPayment == null
                                  ? AppColors.pastelCoral
                                  : AppColors.pastelMint,
                            ),
                          ],
                        ),
                      ),
                      if (lastPayment != null &&
                          lastPayment['subscriptionDueDate'] !=
                              dueDateString) ...[
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: AppColors.pastelMint.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Icon(
                                Icons.receipt_long_outlined,
                                size: 19,
                                color: AppColors.pastelSage,
                              ),
                              const SizedBox(width: 9),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'ÚLTIMO PAGO REGISTRADO',
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelSmall
                                          ?.copyWith(
                                            letterSpacing: 0.5,
                                            color: AppColors.pastelSage,
                                            fontWeight: FontWeight.w700,
                                          ),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      lastPaidDate == null
                                          ? 'Fecha de pago no disponible'
                                          : 'Pagado el ${DateFormat('dd/MM/yyyy').format(lastPaidDate)}',
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(
                                            fontWeight: FontWeight.w700,
                                          ),
                                    ),
                                    if (lastDueDate != null) ...[
                                      const SizedBox(height: 2),
                                      Text(
                                        'Correspondía al vencimiento ${DateFormat('dd/MM/yyyy').format(lastDueDate)}',
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall
                                            ?.copyWith(
                                              color: Theme.of(
                                                context,
                                              ).colorScheme.onSurfaceVariant,
                                            ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  variableAmount ? 'MONTO ESTIMADO' : 'IMPORTE',
                                  style: Theme.of(context).textTheme.labelSmall
                                      ?.copyWith(
                                        letterSpacing: 0.6,
                                        color: Theme.of(
                                          context,
                                        ).colorScheme.onSurfaceVariant,
                                      ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  variableAmount
                                      ? (estimatedAmount > 0
                                            ? _format(estimatedAmount, curr)
                                            : 'Por definir')
                                      : _format(s['amount'], curr),
                                  style: Theme.of(context).textTheme.titleMedium
                                      ?.copyWith(
                                        fontWeight: FontWeight.w800,
                                        color: AppColors.pastelCoral,
                                      ),
                                ),
                              ],
                            ),
                          ),
                          OutlinedButton.icon(
                            onPressed: paidPayment == null
                                ? () => _registerSubscriptionPayment(item)
                                : () => _showTransactionDetail(paidPayment),
                            icon: Icon(
                              paidPayment == null
                                  ? Icons.payments_outlined
                                  : Icons.receipt_long_outlined,
                              size: 18,
                            ),
                            label: Text(
                              paidPayment == null ? 'Registrar' : 'Ver pago',
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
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
    final groupedDebts = PersonalDebtService.groupPersonalDebts(personalDebts);
    final debtsByPerson = PersonalDebtService.groupPersonalDebtsByPerson(
      personalDebts,
    );
    final selfDebts = groupedDebts
        .where((debt) => debt['direction'] == 'TO_SELF')
        .toList();
    return ListView(
      padding: EdgeInsets.fromLTRB(isWide ? 28 : 16, 16, isWide ? 28 : 16, 100),
      children: [
        _planningHeader(
          title: 'Deudas',
          description: 'Organiza lo que debes y lo que te deben.',
          icon: Icons.handshake_outlined,
          accent: AppColors.pastelLavender,
        ),
        const SizedBox(height: 22),
        if (localHouseholdProfile != null) ...[
          _planningSectionTitle(
            title: 'Deudas del hogar',
            icon: Icons.people_outline,
            count: householdDebts.length,
          ),
          if (householdDebts.isEmpty)
            _planningEmptyState(
              icon: Icons.check_circle_outline,
              title: 'Todo está al día',
              description: 'No hay deudas pendientes entre integrantes.',
            )
          else
            ...householdDebts.map(
              (debt) => Card(
                margin: const EdgeInsets.only(bottom: 10),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 42,
                            height: 42,
                            decoration: BoxDecoration(
                              color: AppColors.pastelLavender.withValues(
                                alpha: 0.16,
                              ),
                              borderRadius: BorderRadius.circular(13),
                            ),
                            child: const Icon(
                              Icons.people_outline,
                              color: AppColors.pastelLavender,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              '${debt['fromName']} → ${debt['toName']}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          Text(
                            _format(debt['amount'] as num),
                            style: Theme.of(context).textTheme.titleSmall
                                ?.copyWith(
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.pastelCoral,
                                ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton.icon(
                          onPressed: () => _showSettleDebtDialog(debt),
                          icon: const Icon(Icons.payments_outlined, size: 18),
                          label: const Text('Registrar pago'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          const SizedBox(height: 18),
        ],
        _planningSectionTitle(
          title: 'Entre personas',
          icon: Icons.person_outline,
          count: debtsByPerson.length,
        ),
        if (debtsByPerson.isEmpty)
          _planningEmptyState(
            icon: Icons.handshake_outlined,
            title: 'Sin saldos entre personas',
            description: 'Los préstamos y cobros pendientes aparecerán aquí.',
          )
        else
          ...debtsByPerson.map((personGroup) {
            final balances =
                personGroup['balances'] as List<Map<String, dynamic>>;
            final hasReceivables = balances.any(
              (balance) => balance['direction'] == 'FROM_THIRD_PARTY',
            );
            final hasPayables = balances.any(
              (balance) => balance['direction'] == 'TO_THIRD_PARTY',
            );
            final entryCount = balances.fold<int>(
              0,
              (count, balance) =>
                  count +
                  (balance['entries'] as List<Map<String, dynamic>>).length,
            );
            return Card(
              margin: const EdgeInsets.only(bottom: 10),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(15, 15, 15, 12),
                    child: Row(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: AppColors.pastelLavender.withValues(
                              alpha: 0.16,
                            ),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: const Icon(
                            Icons.person_outline,
                            color: AppColors.pastelLavender,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                personGroup['name'] as String,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                '$entryCount ${entryCount == 1 ? 'obligación' : 'obligaciones'}'
                                '${hasReceivables && hasPayables ? ' · saldos en ambos sentidos' : ''}',
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(
                                      color: Theme.of(
                                        context,
                                      ).colorScheme.onSurfaceVariant,
                                    ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  for (var index = 0; index < balances.length; index++) ...[
                    if (index > 0) const Divider(height: 1, indent: 15),
                    Builder(
                      builder: (context) {
                        final balance = balances[index];
                        final receivable =
                            balance['direction'] == 'FROM_THIRD_PARTY';
                        final remaining = balance['remaining'] as double;
                        final currency =
                            balance['currency'] as String? ?? 'PEN';
                        final isPaid = balance['status'] == 'PAID';
                        final entries =
                            (balance['entries'] as List<Map<String, dynamic>>)
                                .length;
                        final accent = receivable
                            ? AppColors.pastelMint
                            : AppColors.pastelCoral;
                        return InkWell(
                          onTap: () => _showPersonalDebtDetails(balance),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(16, 12, 14, 12),
                            child: Row(
                              children: [
                                Icon(
                                  receivable
                                      ? Icons.call_received_outlined
                                      : Icons.call_made_outlined,
                                  color: accent,
                                  size: 20,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        receivable ? 'Te debe' : 'Tú debes',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        '$entries ${entries == 1 ? 'concepto' : 'conceptos'} · $currency · ${isPaid ? (receivable ? 'Cobrado' : 'Pagado') : 'Pendiente'}',
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall
                                            ?.copyWith(
                                              color: Theme.of(
                                                context,
                                              ).colorScheme.onSurfaceVariant,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  isPaid
                                      ? 'Al día'
                                      : _format(remaining, currency),
                                  style: Theme.of(context).textTheme.titleSmall
                                      ?.copyWith(
                                        fontWeight: FontWeight.w800,
                                        color: isPaid
                                            ? AppColors.pastelMint
                                            : accent,
                                      ),
                                ),
                                const SizedBox(width: 4),
                                Icon(
                                  Icons.chevron_right,
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onSurfaceVariant,
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ],
              ),
            );
          }),
        if (selfDebts.isNotEmpty) ...[
          const SizedBox(height: 18),
          _planningSectionTitle(
            title: 'Deudas contigo mismo',
            icon: Icons.account_balance_wallet_outlined,
            count: selfDebts.length,
          ),
          ...selfDebts.map((debt) {
            final remaining = debt['remaining'] as double;
            final currency = debt['currency'] as String? ?? 'PEN';
            final entries =
                (debt['entries'] as List<Map<String, dynamic>>).length;
            final account = accounts.cast<Map<String, dynamic>?>().firstWhere(
              (item) => item?['id'] == debt['accountId'],
              orElse: () => null,
            );
            final accountName =
                account?['name'] as String? ?? 'Cuenta personal';
            final isPaid = debt['status'] == 'PAID';
            return Card(
              margin: const EdgeInsets.only(bottom: 10),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => _showPersonalDebtDetails(debt),
                child: Padding(
                  padding: const EdgeInsets.all(15),
                  child: Row(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: AppColors.pastelSky.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: const Icon(
                          Icons.account_balance_wallet_outlined,
                          color: AppColors.pastelSky,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              accountName,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '$entries ${entries == 1 ? 'concepto' : 'conceptos'} · Reponer a mi cuenta',
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.onSurfaceVariant,
                                  ),
                            ),
                            const SizedBox(height: 7),
                            Text(
                              isPaid
                                  ? 'Repuesto'
                                  : 'Pendiente ${_format(remaining, currency)}',
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                color: isPaid
                                    ? AppColors.pastelMint
                                    : AppColors.pastelCoral,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Icon(Icons.chevron_right),
                    ],
                  ),
                ),
              ),
            );
          }),
        ],
      ],
    );
  }

  Future<void> _showPersonalDebtDetails(
    Map<String, dynamic> groupedDebt,
  ) async {
    final entries = (groupedDebt['entries'] as List<Map<String, dynamic>>)
        .cast<Map<String, dynamic>>();
    final currency = groupedDebt['currency'] as String? ?? 'PEN';
    final amount = groupedDebt['amount'] as double;
    final remaining = groupedDebt['remaining'] as double;
    final self = groupedDebt['direction'] == 'TO_SELF';
    final receivable = groupedDebt['direction'] == 'FROM_THIRD_PARTY';
    final account = self
        ? accounts.cast<Map<String, dynamic>?>().firstWhere(
            (item) => item?['id'] == groupedDebt['accountId'],
            orElse: () => null,
          )
        : null;
    final title = self
        ? (account?['name'] as String? ?? 'Mi cuenta')
        : (groupedDebt['title'] as String);
    final paid = (amount - remaining).clamp(0, amount).toDouble();
    final accent = receivable
        ? AppColors.pastelMint
        : self
        ? AppColors.pastelSky
        : AppColors.pastelCoral;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(ctx).size.height * 0.78,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Icon(
                        self
                            ? Icons.account_balance_wallet_outlined
                            : Icons.person_outline,
                        color: accent,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(ctx).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w800),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            receivable
                                ? 'Te deben'
                                : self
                                ? 'Reponer a mi cuenta'
                                : 'Tú debes',
                            style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                              color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Card(
                  color: accent.withValues(alpha: 0.1),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          remaining <= 0.005
                              ? (receivable ? 'SALDO COBRADO' : 'DEUDA SALDADA')
                              : (receivable
                                    ? 'SALDO POR COBRAR'
                                    : 'SALDO PENDIENTE'),
                          style: Theme.of(ctx).textTheme.labelSmall?.copyWith(
                            letterSpacing: 0.7,
                            color: accent,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _format(remaining, currency),
                          style: Theme.of(ctx).textTheme.headlineSmall
                              ?.copyWith(
                                color: accent,
                                fontWeight: FontWeight.w800,
                              ),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Total ${_format(amount, currency)}',
                                style: Theme.of(ctx).textTheme.bodySmall,
                              ),
                            ),
                            Text(
                              'Abonado ${_format(paid, currency)}',
                              style: Theme.of(ctx).textTheme.bodySmall
                                  ?.copyWith(fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Conceptos',
                        style: Theme.of(ctx).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    _planningInfoChip(
                      icon: Icons.receipt_long_outlined,
                      label: '${entries.length}',
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: ListView.separated(
                    padding: const EdgeInsets.only(bottom: 8),
                    itemCount: entries.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (_, index) {
                      final debt = entries[index];
                      final entryTotal = (debt['amount'] as num).toDouble();
                      final entryPaid = (debt['paidAmount'] as num? ?? 0)
                          .toDouble();
                      final entryRemaining = (entryTotal - entryPaid)
                          .clamp(0, entryTotal)
                          .toDouble();
                      final paidInFull = entryRemaining <= 0.005;
                      final entryTitle =
                          (debt['title'] as String?)?.trim().isNotEmpty == true
                          ? debt['title'] as String
                          : 'Deuda';
                      final progress = entryTotal > 0
                          ? (entryPaid / entryTotal).clamp(0.0, 1.0).toDouble()
                          : 0.0;

                      return Card(
                        margin: EdgeInsets.zero,
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () async {
                            Navigator.pop(ctx);
                            await _showPersonalDebtDetail(debt);
                          },
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        entryTitle,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Icon(
                                      paidInFull
                                          ? Icons.check_circle_outline
                                          : Icons.chevron_right,
                                      color: paidInFull
                                          ? AppColors.pastelMint
                                          : Theme.of(
                                              ctx,
                                            ).colorScheme.onSurfaceVariant,
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                LinearProgressIndicator(
                                  value: progress,
                                  minHeight: 6,
                                  borderRadius: BorderRadius.circular(6),
                                  color: paidInFull
                                      ? AppColors.pastelMint
                                      : accent,
                                  backgroundColor: accent.withValues(
                                    alpha: 0.14,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        'Abonado ${_format(entryPaid, currency)} de ${_format(entryTotal, currency)}',
                                        style: Theme.of(ctx).textTheme.bodySmall
                                            ?.copyWith(
                                              color: Theme.of(
                                                ctx,
                                              ).colorScheme.onSurfaceVariant,
                                            ),
                                      ),
                                    ),
                                    Text(
                                      paidInFull
                                          ? (receivable
                                                ? 'Cobrado'
                                                : self
                                                ? 'Repuesto'
                                                : 'Saldada')
                                          : _format(entryRemaining, currency),
                                      style: Theme.of(ctx).textTheme.labelLarge
                                          ?.copyWith(
                                            color: paidInFull
                                                ? AppColors.pastelMint
                                                : accent,
                                            fontWeight: FontWeight.w800,
                                          ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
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
    );
  }

  Future<void> _showPersonalDebtDetail(Map<String, dynamic> debt) async {
    final currency = debt['currency'] as String? ?? 'PEN';
    final total = (debt['amount'] as num).toDouble();
    final paid = (debt['paidAmount'] as num? ?? 0).toDouble();
    final remaining = (total - paid).clamp(0, total).toDouble();
    final direction = debt['direction'] as String?;
    final receivable = direction == 'FROM_THIRD_PARTY';
    final self = direction == 'TO_SELF';
    final title = (debt['title'] as String?)?.trim().isNotEmpty == true
        ? debt['title'] as String
        : 'Deuda';
    final account = self
        ? accounts.cast<Map<String, dynamic>?>().firstWhere(
            (item) => item?['id'] == debt['accountId'],
            orElse: () => null,
          )
        : null;
    final person = self
        ? (account?['name'] as String? ?? 'Mi cuenta')
        : ((debt['creditorName'] as String?)?.trim().isNotEmpty == true
              ? debt['creditorName'] as String
              : 'Tercero');
    final note = (debt['note'] as String?)?.trim();
    final dueDateValue = debt['dueDate'] as String?;
    String? dueDateLabel;
    if (dueDateValue != null && dueDateValue.isNotEmpty) {
      final parsed = DateTime.tryParse(dueDateValue);
      if (parsed != null) {
        dueDateLabel = DateFormat('dd/MM/yyyy').format(parsed);
      }
    }

    final paidProgress = total > 0
        ? (paid / total).clamp(0.0, 1.0).toDouble()
        : 0.0;
    final accent = receivable
        ? AppColors.pastelMint
        : self
        ? AppColors.pastelSky
        : AppColors.pastelCoral;
    final paymentLabel = receivable
        ? 'Registrar cobro'
        : self
        ? 'Registrar reposición'
        : 'Registrar abono';

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(ctx).size.height * 0.78,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Icon(
                        self
                            ? Icons.account_balance_wallet_outlined
                            : Icons.person_outline,
                        color: accent,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(ctx).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w800),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '$person · ${receivable
                                ? 'Te debe'
                                : self
                                ? 'Reponer a mi cuenta'
                                : 'Tú debes'}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                              color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Card(
                  color: accent.withValues(alpha: 0.1),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          remaining <= 0.005
                              ? 'DEUDA SALDADA'
                              : (receivable
                                    ? 'SALDO POR COBRAR'
                                    : self
                                    ? 'SALDO POR REPONER'
                                    : 'SALDO POR PAGAR'),
                          style: Theme.of(ctx).textTheme.labelSmall?.copyWith(
                            letterSpacing: 0.7,
                            color: accent,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _format(remaining, currency),
                          style: Theme.of(ctx).textTheme.headlineSmall
                              ?.copyWith(
                                color: accent,
                                fontWeight: FontWeight.w800,
                              ),
                        ),
                        const SizedBox(height: 12),
                        LinearProgressIndicator(
                          value: paidProgress,
                          minHeight: 7,
                          borderRadius: BorderRadius.circular(7),
                          color: accent,
                          backgroundColor: accent.withValues(alpha: 0.16),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          '${_format(paid, currency)} abonado de ${_format(total, currency)}',
                          style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                            color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.only(top: 4),
                    children: [
                      _buildDebtDetailRow(
                        'Persona',
                        person,
                        icon: self
                            ? Icons.account_balance_wallet_outlined
                            : Icons.person_outline,
                      ),
                      _buildDebtDetailRow(
                        'Tipo',
                        receivable
                            ? 'Te deben'
                            : self
                            ? 'Reponer a mi cuenta'
                            : 'Tú debes',
                        icon: Icons.swap_horiz,
                      ),
                      _buildDebtDetailRow(
                        'Monto original',
                        _format(total, currency),
                        icon: Icons.attach_money,
                      ),
                      if (dueDateLabel != null)
                        _buildDebtDetailRow(
                          'Vencimiento',
                          dueDateLabel,
                          icon: Icons.calendar_today_outlined,
                        ),
                      if (note != null && note.isNotEmpty)
                        _buildDebtDetailRow(
                          'Nota',
                          note,
                          icon: Icons.notes_outlined,
                        ),
                    ],
                  ),
                ),
                if (remaining > 0.005)
                  FilledButton.icon(
                    onPressed: () async {
                      Navigator.pop(ctx);
                      await _showDebtPaymentDialog(debt);
                    },
                    icon: const Icon(Icons.payments_outlined),
                    label: Text(paymentLabel),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDebtDetailRow(
    String label,
    String value, {
    required IconData icon,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(11),
            ),
            child: Icon(
              icon,
              size: 18,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  style: Theme.of(
                    context,
                  ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ),
        ],
      ),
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
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setM) => Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            20,
            20,
            MediaQuery.of(ctx).viewInsets.bottom + 20,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Nueva deuda',
                  style: Theme.of(
                    ctx,
                  ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 12),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(
                      value: 'TO_THIRD_PARTY',
                      label: Text('Yo debo'),
                      icon: Icon(Icons.person_outline),
                    ),
                    ButtonSegment(
                      value: 'FROM_THIRD_PARTY',
                      label: Text('Me deben'),
                      icon: Icon(Icons.call_received_outlined),
                    ),
                    ButtonSegment(
                      value: 'TO_SELF',
                      label: Text('Mi cuenta'),
                      icon: Icon(Icons.account_balance_wallet_outlined),
                    ),
                  ],
                  selected: {direction},
                  onSelectionChanged: (v) => setM(() => direction = v.first),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: titleCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Concepto',
                    hintText: 'Ej. Reponer retiro de ahorro',
                  ),
                ),
                if (direction == 'TO_THIRD_PARTY')
                  TextField(
                    controller: personCtrl,
                    decoration: const InputDecoration(labelText: 'Acreedor'),
                  ),
                if (direction == 'FROM_THIRD_PARTY')
                  TextField(
                    controller: personCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Persona que te debe',
                    ),
                  ),
                if (direction == 'TO_SELF')
                  DropdownButtonFormField<int>(
                    value: accountId,
                    decoration: const InputDecoration(
                      labelText: 'Cuenta a la que debo reponer',
                    ),
                    items: accounts
                        .map(
                          (a) => DropdownMenuItem(
                            value: a['id'] as int,
                            child: Text(a['name'] as String),
                          ),
                        )
                        .toList(),
                    onChanged: (v) => setM(() => accountId = v),
                  ),
                TextField(
                  controller: amountCtrl,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(labelText: 'Monto'),
                ),
                TextField(
                  controller: noteCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Nota (opcional)',
                  ),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: () async {
                      final amount = double.tryParse(amountCtrl.text);
                      if (titleCtrl.text.trim().isEmpty ||
                          amount == null ||
                          amount <= 0 ||
                          (direction != 'TO_SELF' &&
                              personCtrl.text.trim().isEmpty) ||
                          (direction == 'TO_SELF' && accountId == null))
                        return;
                      await LocalDbService.insertLocalPersonalDebt(
                        title: titleCtrl.text,
                        direction: direction,
                        creditorName: direction != 'TO_SELF'
                            ? personCtrl.text
                            : null,
                        accountId: accountId,
                        amount: amount,
                        currency: 'PEN',
                        note: noteCtrl.text,
                      );
                      if (ctx.mounted) Navigator.pop(ctx);
                      await loadLocalData();
                    },
                    child: const Text('Guardar deuda'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _debtPaymentDialogHeading({
    required String title,
    required String subtitle,
    required IconData icon,
    required Color accent,
  }) {
    return Row(
      children: [
        Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: accent.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(13),
          ),
          child: Icon(icon, color: accent),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
              const SizedBox(height: 2),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _debtPaymentBalanceCard({
    required TextEditingController controller,
    required String label,
    required String currency,
    required double remaining,
    required Color accent,
    required String hint,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label.toUpperCase(),
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: accent,
              letterSpacing: 0.6,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 3),
          Row(
            children: [
              Expanded(
                child: Text(
                  _format(remaining, currency),
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    color: accent,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: () {
                  controller.text = remaining.toStringAsFixed(2);
                },
                icon: const Icon(Icons.done_all, size: 17),
                label: const Text('Usar saldo'),
              ),
            ],
          ),
          Text(
            hint,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  String? _validateDebtPaymentAmount(String? value, double remaining) {
    final amount = double.tryParse(value?.trim().replaceAll(',', '.') ?? '');
    if (amount == null || !amount.isFinite || amount <= 0) {
      return 'Ingresa un monto mayor que cero.';
    }
    if (amount > remaining + 0.005) {
      return 'El monto supera el saldo pendiente.';
    }
    return null;
  }

  Future<void> _showDebtPaymentDialog(Map<String, dynamic> debt) async {
    final total = (debt['amount'] as num).toDouble();
    final paid = (debt['paidAmount'] as num? ?? 0).toDouble();
    final remaining = (total - paid).clamp(0, total).toDouble();
    if (remaining <= 0.005) return;

    if (debt['direction'] == 'FROM_THIRD_PARTY') {
      final currency = debt['currency'] as String? ?? 'PEN';
      final eligibleAccounts = accounts
          .cast<Map<String, dynamic>>()
          .where(
            (account) => (account['currency'] as String? ?? 'PEN') == currency,
          )
          .toList();
      if (eligibleAccounts.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'No tienes una cuenta disponible en $currency para registrar el cobro.',
            ),
          ),
        );
        return;
      }
      final nonCreditAccounts = eligibleAccounts.where((account) {
        return !(account['type'] as String? ?? '').toLowerCase().contains(
          'crédito',
        );
      }).toList();
      var selectedAccountId = eligibleAccounts.first['id'] as int;
      if (nonCreditAccounts.isNotEmpty) {
        selectedAccountId =
            nonCreditAccounts.any(
              (account) => account['id'] == debt['accountId'],
            )
            ? debt['accountId'] as int
            : nonCreditAccounts.first['id'] as int;
      } else if (eligibleAccounts.any(
        (account) => account['id'] == debt['accountId'],
      )) {
        selectedAccountId = debt['accountId'] as int;
      }
      final controller = TextEditingController(
        text: remaining.toStringAsFixed(2),
      );
      final formKey = GlobalKey<FormState>();
      final saved = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setM) {
            final creditorName =
                (debt['creditorName'] as String?)?.trim().isNotEmpty == true
                ? debt['creditorName'] as String
                : 'esta persona';
            return AlertDialog(
              scrollable: true,
              title: _debtPaymentDialogHeading(
                title: 'Registrar cobro',
                subtitle: '$creditorName · ${debt['title']}',
                icon: Icons.call_received_outlined,
                accent: AppColors.pastelMint,
              ),
              content: Form(
                key: formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _debtPaymentBalanceCard(
                      controller: controller,
                      label: 'Saldo por cobrar',
                      currency: currency,
                      remaining: remaining,
                      accent: AppColors.pastelMint,
                      hint:
                          'Puedes cobrar el total o registrar un cobro parcial.',
                    ),
                    const SizedBox(height: 14),
                    DropdownButtonFormField<int>(
                      initialValue: selectedAccountId,
                      decoration: const InputDecoration(
                        labelText: 'Recibir el dinero en',
                        prefixIcon: Icon(Icons.account_balance_wallet_outlined),
                      ),
                      items: eligibleAccounts
                          .map(
                            (account) => DropdownMenuItem<int>(
                              value: account['id'] as int,
                              child: Text(account['name'] as String),
                            ),
                          )
                          .toList(),
                      onChanged: (value) {
                        if (value != null) {
                          setM(() => selectedAccountId = value);
                        }
                      },
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: controller,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: InputDecoration(
                        labelText: 'Monto a cobrar ($currency)',
                        prefixIcon: const Icon(Icons.payments_outlined),
                      ),
                      validator: (value) =>
                          _validateDebtPaymentAmount(value, remaining),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Selecciona la cuenta donde recibiste el dinero. Usa una tarjeta solo si el cobro se abonó directamente a ella.',
                      style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                        color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Cancelar'),
                ),
                FilledButton.icon(
                  onPressed: () {
                    if (formKey.currentState?.validate() == true) {
                      Navigator.pop(ctx, true);
                    }
                  },
                  icon: const Icon(Icons.check),
                  label: const Text('Registrar cobro'),
                ),
              ],
            );
          },
        ),
      );
      if (!mounted || saved != true) {
        controller.dispose();
        return;
      }
      final payment =
          double.tryParse(controller.text.trim().replaceAll(',', '.')) ?? 0;
      if (!payment.isFinite || payment <= 0 || payment > remaining + 0.005) {
        controller.dispose();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('El monto debe estar dentro del saldo por cobrar.'),
          ),
        );
        return;
      }
      final profile = localHouseholdProfile;
      if (profile == null) {
        controller.dispose();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Configura el perfil del hogar para registrar cobros.',
            ),
          ),
        );
        return;
      }
      final activeMemberId =
          profile['activeMemberId'] as String? ?? profile['ownerId'] as String;
      final members = (profile['members'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      final member = members.firstWhere(
        (item) => item['id'] == activeMemberId,
        orElse: () => {
          'id': activeMemberId,
          'name': profile['ownerName'] as String? ?? 'Usuario',
        },
      );
      final account = eligibleAccounts.firstWhere(
        (item) => item['id'] == selectedAccountId,
      );
      await LocalDbService.recordPersonalDebtPayment(
        debtId: debt['id'] as int,
        accountId: selectedAccountId,
        accountName: account['name'] as String,
        amount: payment,
        date: DateFormat('yyyy-MM-dd').format(DateTime.now()),
        memberId: activeMemberId,
        paidBy: member['name'] as String,
      );
      controller.dispose();
      await loadLocalData();
      return;
    }

    if (debt['direction'] == 'TO_SELF') {
      final currency = debt['currency'] as String? ?? 'PEN';
      final destinationAccountId = debt['accountId'] as int?;
      if (destinationAccountId == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Esta deuda no tiene una cuenta destino configurada.',
            ),
          ),
        );
        return;
      }
      final profile = localHouseholdProfile;
      if (profile == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Configura el perfil del hogar para registrar reposiciones.',
            ),
          ),
        );
        return;
      }
      final eligibleAccounts = accounts
          .cast<Map<String, dynamic>>()
          .where(
            (account) =>
                (account['currency'] as String? ?? 'PEN') == currency &&
                account['id'] != destinationAccountId,
          )
          .toList();
      String selectedSource = 'DEPOSIT';
      int? selectedSourceAccountId;
      if (eligibleAccounts.isNotEmpty) {
        selectedSourceAccountId = eligibleAccounts.first['id'] as int;
        selectedSource = 'ACCOUNT:$selectedSourceAccountId';
      }
      final controller = TextEditingController(
        text: remaining.toStringAsFixed(2),
      );
      final formKey = GlobalKey<FormState>();
      final saved = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setM) {
            final account = accounts.cast<Map<String, dynamic>?>().firstWhere(
              (item) => item?['id'] == destinationAccountId,
              orElse: () => null,
            );
            final accountName = account?['name'] as String? ?? 'mi cuenta';
            return AlertDialog(
              scrollable: true,
              title: _debtPaymentDialogHeading(
                title: 'Registrar reposición',
                subtitle: 'A $accountName',
                icon: Icons.account_balance_wallet_outlined,
                accent: AppColors.pastelSky,
              ),
              content: Form(
                key: formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _debtPaymentBalanceCard(
                      controller: controller,
                      label: 'Saldo por reponer',
                      currency: currency,
                      remaining: remaining,
                      accent: AppColors.pastelSky,
                      hint:
                          'Completa el saldo para cerrar la reposición o ingresa menos para abonar parcialmente.',
                    ),
                    const SizedBox(height: 14),
                    DropdownButtonFormField<String>(
                      initialValue: selectedSource,
                      decoration: const InputDecoration(
                        labelText: 'Origen del dinero',
                        prefixIcon: Icon(Icons.account_balance_outlined),
                      ),
                      items: [
                        const DropdownMenuItem(
                          value: 'DEPOSIT',
                          child: Text('Depósito'),
                        ),
                        ...eligibleAccounts.map(
                          (account) => DropdownMenuItem(
                            value: 'ACCOUNT:${account['id']}',
                            child: Text(account['name'] as String),
                          ),
                        ),
                      ],
                      onChanged: (value) {
                        if (value == null) return;
                        setM(() {
                          selectedSource = value;
                          selectedSourceAccountId = value.startsWith('ACCOUNT:')
                              ? int.tryParse(value.substring(8))
                              : null;
                        });
                      },
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: controller,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: InputDecoration(
                        labelText: 'Monto a reponer ($currency)',
                        prefixIcon: const Icon(Icons.payments_outlined),
                      ),
                      validator: (value) =>
                          _validateDebtPaymentAmount(value, remaining),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Cancelar'),
                ),
                FilledButton.icon(
                  onPressed: () {
                    if (formKey.currentState?.validate() == true) {
                      Navigator.pop(ctx, true);
                    }
                  },
                  icon: const Icon(Icons.check),
                  label: const Text('Registrar reposición'),
                ),
              ],
            );
          },
        ),
      );
      if (!mounted || saved != true) {
        controller.dispose();
        return;
      }
      final payment =
          double.tryParse(controller.text.trim().replaceAll(',', '.')) ?? 0;
      if (!payment.isFinite || payment <= 0 || payment > remaining + 0.005) {
        controller.dispose();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('El monto debe estar dentro del saldo por reponer.'),
          ),
        );
        return;
      }
      final activeMemberId =
          profile['activeMemberId'] as String? ?? profile['ownerId'] as String;
      final members = (profile['members'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      final member = members.firstWhere(
        (item) => item['id'] == activeMemberId,
        orElse: () => {
          'id': activeMemberId,
          'name': profile['ownerName'] as String? ?? 'Usuario',
        },
      );
      try {
        await LocalDbService.recordSelfDebtPayment(
          debtId: debt['id'] as int,
          destinationAccountId: destinationAccountId,
          sourceAccountId: selectedSource == 'DEPOSIT'
              ? null
              : selectedSourceAccountId,
          amount: payment,
          date: DateFormat('yyyy-MM-dd').format(DateTime.now()),
          memberId: activeMemberId,
          paidBy: member['name'] as String,
        );
      } on ArgumentError catch (error) {
        if (!mounted) return;
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.message.toString())));
        return;
      } on StateError catch (error) {
        if (!mounted) return;
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.message)));
        return;
      } finally {
        controller.dispose();
      }
      await loadLocalData();
      return;
    }

    final currency = debt['currency'] as String? ?? 'PEN';
    final eligibleAccounts = accounts
        .cast<Map<String, dynamic>>()
        .where(
          (account) => (account['currency'] as String? ?? 'PEN') == currency,
        )
        .toList();
    if (eligibleAccounts.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'No tienes una cuenta o tarjeta disponible en $currency para registrar el abono.',
          ),
        ),
      );
      return;
    }
    final debtAccountId = debt['accountId'] as int?;
    var selectedAccountId =
        eligibleAccounts.any((account) => account['id'] == debtAccountId)
        ? debtAccountId!
        : eligibleAccounts.first['id'] as int;
    final creditorName =
        (debt['creditorName'] as String?)?.trim().isNotEmpty == true
        ? debt['creditorName'] as String
        : 'tu acreedor';
    final controller = TextEditingController(
      text: remaining.toStringAsFixed(2),
    );
    final formKey = GlobalKey<FormState>();
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setM) => AlertDialog(
          scrollable: true,
          title: _debtPaymentDialogHeading(
            title: 'Registrar abono',
            subtitle: 'A $creditorName · ${debt['title']}',
            icon: Icons.call_made_outlined,
            accent: AppColors.pastelCoral,
          ),
          content: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _debtPaymentBalanceCard(
                  controller: controller,
                  label: 'Saldo por pagar',
                  currency: currency,
                  remaining: remaining,
                  accent: AppColors.pastelCoral,
                  hint:
                      'El abono se registrará como gasto y se descontará de la cuenta seleccionada.',
                ),
                const SizedBox(height: 14),
                DropdownButtonFormField<int>(
                  initialValue: selectedAccountId,
                  decoration: const InputDecoration(
                    labelText: 'Pagar desde cuenta o tarjeta',
                    prefixIcon: Icon(Icons.account_balance_wallet_outlined),
                  ),
                  items: eligibleAccounts
                      .map(
                        (account) => DropdownMenuItem<int>(
                          value: account['id'] as int,
                          child: Text(account['name'] as String),
                        ),
                      )
                      .toList(),
                  onChanged: (value) {
                    if (value != null) {
                      setM(() => selectedAccountId = value);
                    }
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: controller,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: 'Monto del abono ($currency)',
                    prefixIcon: const Icon(Icons.payments_outlined),
                  ),
                  validator: (value) =>
                      _validateDebtPaymentAmount(value, remaining),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton.icon(
              onPressed: () {
                if (formKey.currentState?.validate() == true) {
                  Navigator.pop(ctx, true);
                }
              },
              icon: const Icon(Icons.check),
              label: const Text('Registrar abono'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || saved != true) {
      controller.dispose();
      return;
    }
    final payment =
        double.tryParse(controller.text.trim().replaceAll(',', '.')) ?? 0;
    if (!payment.isFinite || payment <= 0 || payment > remaining + 0.005) {
      controller.dispose();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('El monto debe estar dentro del saldo por pagar.'),
        ),
      );
      return;
    }
    final profile = localHouseholdProfile;
    final activeMemberId =
        profile?['activeMemberId'] as String? ?? profile?['ownerId'] as String?;
    final members = (profile?['members'] as List<dynamic>? ?? const [])
        .cast<Map<String, dynamic>>();
    final member = members.firstWhere(
      (item) => item['id'] == activeMemberId,
      orElse: () => {'name': profile?['ownerName'] as String? ?? 'Usuario'},
    );
    try {
      await LocalDbService.recordPersonalDebtRepayment(
        debtId: debt['id'] as int,
        accountId: selectedAccountId,
        amount: payment,
        date: DateFormat('yyyy-MM-dd').format(DateTime.now()),
        memberId: activeMemberId,
        paidBy: member['name'] as String? ?? 'Usuario',
      );
    } on ArgumentError catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.message.toString())));
      return;
    } on StateError catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.message)));
      return;
    } finally {
      controller.dispose();
    }
    await loadLocalData();
  }

  Widget _planningHeader({
    required String title,
    required String description,
    required IconData icon,
    required Color accent,
  }) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: theme.colorScheme.surface,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: theme.dividerColor.withValues(alpha: 0.3),
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(15),
                ),
                child: Icon(icon, color: accent),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      description,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _planningSwitcher(),
      ],
    );
  }

  Widget _planningSectionTitle({
    required String title,
    required IconData icon,
    int? count,
  }) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          Icon(icon, size: 20, color: theme.colorScheme.primary),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              title,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          if (count != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                '$count',
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _planningInfoChip({
    required IconData icon,
    required String label,
    Color? accent,
  }) {
    final theme = Theme.of(context);
    final color = accent ?? theme.colorScheme.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 5),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall?.copyWith(
              color: color,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _planningEmptyState({
    required IconData icon,
    required String title,
    required String description,
  }) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(22),
        child: Column(
          children: [
            Icon(icon, size: 38, color: theme.colorScheme.primary),
            const SizedBox(height: 10),
            Text(
              title,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              description,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _planningSwitcher() {
    return SegmentedButton<int>(
      segments: const [
        ButtonSegment(
          value: 0,
          label: Text('Pagos'),
          icon: Icon(Icons.event_note_outlined),
        ),
        ButtonSegment(
          value: 1,
          label: Text('Metas'),
          icon: Icon(Icons.savings_outlined),
        ),
        ButtonSegment(
          value: 2,
          label: Text('Deudas'),
          icon: Icon(Icons.handshake_outlined),
        ),
      ],
      selected: {planningSection},
      showSelectedIcon: false,
      expandedInsets: EdgeInsets.zero,
      onSelectionChanged: (value) =>
          setState(() => planningSection = value.first),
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
        _planningHeader(
          title: 'Metas de ahorro',
          description: 'Sigue tu avance y cuánto falta para cada objetivo.',
          icon: Icons.savings_outlined,
          accent: AppColors.pastelMint,
        ),
        const SizedBox(height: 22),
        _planningSectionTitle(
          title: 'Tus objetivos',
          icon: Icons.flag_outlined,
          count: savingsGoals.length,
        ),
        if (savingsGoals.isEmpty)
          _planningEmptyState(
            icon: Icons.savings_outlined,
            title: 'Aún no tienes metas activas',
            description: 'Usa + para crear un objetivo de ahorro.',
          )
        else
          ...savingsGoals.map((g) {
            final target = (g['targetAmount'] as num).toDouble();
            final saved = _goalSavedAmount(Map<String, dynamic>.from(g as Map));
            final curr = g['currency'] as String? ?? 'PEN';
            final progress = (saved / (target > 0 ? target : 1)).clamp(
              0.0,
              1.0,
            );
            final remaining = target > 0
                ? (target - saved).clamp(0.0, target).toDouble()
                : 0.0;
            return Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(
                            color: AppColors.pastelMint.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(13),
                          ),
                          child: const Icon(
                            Icons.savings_outlined,
                            color: AppColors.pastelMint,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            g['name'],
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 15,
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.pastelMint.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            '${(progress * 100).toInt()}%',
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              color: AppColors.pastelSage,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'AHORRADO',
                                style: Theme.of(context).textTheme.labelSmall
                                    ?.copyWith(
                                      letterSpacing: 0.7,
                                      color: Theme.of(
                                        context,
                                      ).colorScheme.onSurfaceVariant,
                                    ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                _format(saved, curr),
                                style: Theme.of(context).textTheme.titleMedium
                                    ?.copyWith(fontWeight: FontWeight.w800),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              'OBJETIVO',
                              style: Theme.of(context).textTheme.labelSmall
                                  ?.copyWith(
                                    letterSpacing: 0.7,
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.onSurfaceVariant,
                                  ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              _format(target, curr),
                              style: Theme.of(context).textTheme.titleSmall
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    LinearProgressIndicator(
                      value: progress,
                      minHeight: 8,
                      borderRadius: BorderRadius.circular(8),
                      backgroundColor: AppColors.pastelMint.withValues(
                        alpha: 0.16,
                      ),
                      color: AppColors.pastelMint,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      remaining == 0
                          ? '¡Meta alcanzada!'
                          : 'Te faltan ${_format(remaining, curr)}',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: remaining == 0
                            ? AppColors.pastelSage
                            : Theme.of(context).colorScheme.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            );
          }),
      ],
    );
  }

  double _goalSavedAmount(Map<String, dynamic> goal) {
    final rawIds = goal['accountIds'] as String?;
    if (rawIds == null || rawIds.isEmpty) {
      return (goal['currentSavedAmount'] as num? ?? 0).toDouble();
    }
    final decoded = jsonDecode(rawIds);
    if (decoded is! List) {
      throw const FormatException(
        'Las cuentas asociadas a la meta no son válidas.',
      );
    }
    if (decoded.isEmpty) {
      return (goal['currentSavedAmount'] as num? ?? 0).toDouble();
    }
    final accountIds = decoded.map((value) => value as int).toSet();
    final goalCurrency = goal['currency'] as String? ?? 'PEN';
    return accounts
        .where(
          (account) =>
              accountIds.contains(account['id']) &&
              (account['currency'] as String? ?? 'PEN') == goalCurrency,
        )
        .fold<double>(
          0,
          (total, account) =>
              total + ((account['balance'] as num?)?.toDouble() ?? 0),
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
        Row(
          children: [
            const Expanded(
              child: Text(
                'Mis categorías y tipos',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
              ),
            ),
            TextButton.icon(
              onPressed: _showCatDialog,
              icon: const Icon(Icons.add),
              label: const Text('Categoría'),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Text(
          'Toca una categoría para cambiar su emoji.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 12),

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
                (c) => InputChip(
                  avatar: _categoryIconWidget(
                    Map<String, dynamic>.from(c as Map),
                    color: AppColors.pastelMint,
                    size: 18,
                  ),
                  backgroundColor: AppColors.pastelMint.withOpacity(0.15),
                  onPressed: () => _showCategoryIconDialog(
                    Map<String, dynamic>.from(c as Map),
                  ),
                  onDeleted: () => _confirmDeleteCategory(
                    Map<String, dynamic>.from(c as Map),
                  ),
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
                (c) => InputChip(
                  avatar: _categoryIconWidget(
                    Map<String, dynamic>.from(c as Map),
                    color: AppColors.pastelCoral,
                    size: 18,
                  ),
                  backgroundColor: AppColors.pastelCoral.withOpacity(0.15),
                  onPressed: () => _showCategoryIconDialog(
                    Map<String, dynamic>.from(c as Map),
                  ),
                  onDeleted: () => _confirmDeleteCategory(
                    Map<String, dynamic>.from(c as Map),
                  ),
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

        const Row(
          children: [
            Icon(
              Icons.swap_horiz_rounded,
              color: AppColors.pastelLavender,
              size: 18,
            ),
            SizedBox(width: 6),
            Text(
              'Movimientos entre cuentas',
              style: TextStyle(
                color: AppColors.pastelLavender,
                fontWeight: FontWeight.bold,
                fontSize: 15,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          'Tipos del sistema; no son categorías de ingreso ni de gasto.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            Chip(
              avatar: Icon(
                Icons.swap_horiz_rounded,
                size: 18,
                color: AppColors.pastelLavender,
              ),
              label: const Text('Transferencia entre cuentas'),
              side: BorderSide(
                color: AppColors.pastelLavender.withValues(alpha: 0.35),
              ),
              backgroundColor: AppColors.pastelLavender.withValues(alpha: 0.12),
            ),
            Chip(
              avatar: Icon(
                Icons.credit_card_outlined,
                size: 18,
                color: AppColors.pastelHoney,
              ),
              label: const Text('Pago de tarjeta'),
              side: BorderSide(
                color: AppColors.pastelHoney.withValues(alpha: 0.35),
              ),
              backgroundColor: AppColors.pastelHoney.withValues(alpha: 0.12),
            ),
          ],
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
                (c) => InputChip(
                  avatar: _categoryIconWidget(
                    Map<String, dynamic>.from(c as Map),
                    color: AppColors.pastelSky,
                    size: 18,
                  ),
                  backgroundColor: AppColors.pastelSky.withOpacity(0.15),
                  onPressed: () => _showCategoryIconDialog(
                    Map<String, dynamic>.from(c as Map),
                  ),
                  onDeleted: () => _confirmDeleteCategory(
                    Map<String, dynamic>.from(c as Map),
                  ),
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
        const SizedBox(height: 24),
        Row(
          children: [
            const Expanded(
              child: Text(
                'Medios y tipos de transacción',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
              ),
            ),
            TextButton.icon(
              onPressed: _showTransactionMethodDialog,
              icon: const Icon(Icons.add),
              label: const Text('Agregar tipo'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          'Toca un medio para establecerlo como preferido.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        FutureBuilder<List<Map<String, dynamic>>>(
          future: LocalDbService.getLocalTransactionMethods(),
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return Text('No se pudieron cargar los tipos: ${snapshot.error}');
            }
            if (!snapshot.hasData) {
              return const LinearProgressIndicator();
            }
            return Wrap(
              spacing: 8,
              runSpacing: 8,
              children: snapshot.data!.map((method) {
                final isDefault = method['isDefault'] == 1;
                final isPreferred = method['isPreferred'] == 1;
                final methodName = (method['name'] as String).toLowerCase();
                final specialIcon = methodName.contains('transferencia')
                    ? Icons.swap_horiz_rounded
                    : methodName.contains('pago de tarjeta') ||
                          methodName.contains('abono de tarjeta')
                    ? Icons.credit_card_outlined
                    : null;
                return InputChip(
                  label: Text(method['name'] as String),
                  selected: isPreferred,
                  selectedColor: AppColors.pastelSage.withOpacity(0.18),
                  onSelected: (_) => _setPreferredTransactionMethod(method),
                  onDeleted: isDefault
                      ? null
                      : () => _confirmDeleteTransactionMethod(method),
                  deleteIcon: isDefault ? null : const Icon(Icons.close),
                  avatar: Icon(
                    specialIcon ??
                        (isPreferred
                            ? Icons.star
                            : method['appliesTo'] == 'INCOME'
                            ? Icons.south_west
                            : method['appliesTo'] == 'EXPENSE'
                            ? Icons.north_east
                            : Icons.swap_horiz),
                    size: 16,
                  ),
                );
              }).toList(),
            );
          },
        ),
      ],
    );
  }

  Future<void> _setPreferredTransactionMethod(
    Map<String, dynamic> method,
  ) async {
    try {
      await LocalDbService.setLocalTransactionMethodPreferred(
        method['id'] as int,
      );
      if (mounted) setState(() {});
    } on StateError catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.message.toString())));
    }
  }

  void _showTransactionMethodDialog() {
    final nameController = TextEditingController();
    var appliesTo = 'BOTH';
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Align(
        alignment: Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 500),
          child: Material(
            color: Theme.of(ctx).cardColor,
            clipBehavior: Clip.antiAlias,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                20,
                20,
                20,
                MediaQuery.of(ctx).viewInsets.bottom + 20,
              ),
              child: StatefulBuilder(
                builder: (ctx, setDialogState) => Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Nuevo medio o tipo',
                      style: Theme.of(ctx).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: nameController,
                      autofocus: true,
                      decoration: const InputDecoration(labelText: 'Nombre'),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      value: appliesTo,
                      decoration: const InputDecoration(labelText: 'Se usa en'),
                      items: const [
                        DropdownMenuItem(
                          value: 'BOTH',
                          child: Text('Ingresos y gastos'),
                        ),
                        DropdownMenuItem(
                          value: 'EXPENSE',
                          child: Text('Solo gastos'),
                        ),
                        DropdownMenuItem(
                          value: 'INCOME',
                          child: Text('Solo ingresos'),
                        ),
                      ],
                      onChanged: (value) {
                        if (value != null) {
                          setDialogState(() => appliesTo = value);
                        }
                      },
                    ),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: () => Navigator.pop(ctx),
                          child: const Text('Cancelar'),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: () async {
                            if (nameController.text.trim().isEmpty) return;
                            try {
                              await LocalDbService.insertLocalTransactionMethod(
                                name: nameController.text,
                                appliesTo: appliesTo,
                              );
                              if (!ctx.mounted) return;
                              Navigator.pop(ctx);
                              if (mounted) setState(() {});
                            } on StateError catch (error) {
                              if (!ctx.mounted) return;
                              ScaffoldMessenger.of(ctx).showSnackBar(
                                SnackBar(
                                  content: Text(error.message.toString()),
                                ),
                              );
                            }
                          },
                          child: const Text('Agregar'),
                        ),
                      ],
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

  void _confirmDeleteTransactionMethod(Map<String, dynamic> method) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('¿Quitar este tipo?'),
        content: Text(
          'Se quitará "${method['name']}" de las opciones nuevas. Los movimientos guardados no cambiarán.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () async {
              await LocalDbService.deleteLocalTransactionMethod(
                method['id'] as int,
              );
              if (!dialogContext.mounted) return;
              Navigator.pop(dialogContext);
              if (mounted) setState(() {});
            },
            child: const Text('Quitar'),
          ),
        ],
      ),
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
                subtitle: Text(
                  localHouseholdProfile?['name'] as String? ??
                      'Configura tu hogar',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: _showLocalHouseholdProfile,
              ),
              ListTile(
                leading: const Icon(
                  Icons.description_outlined,
                  color: AppColors.pastelSky,
                ),
                title: const Text('Exportar logs'),
                subtitle: const Text(
                  'Consulta y exporta los registros técnicos de la app',
                ),
                onTap: _showExportLogModal,
              ),
              ListTile(
                leading: const Icon(
                  Icons.backup_outlined,
                  color: AppColors.pastelMint,
                ),
                title: const Text('Exportar base de datos'),
                subtitle: const Text(
                  'Guarda una copia de tus cuentas y movimientos',
                ),
                onTap: () => _exportDatabase(settingsContext),
              ),
              ListTile(
                leading: const Icon(
                  Icons.restore_outlined,
                  color: AppColors.pastelHoney,
                ),
                title: const Text('Cargar base de datos'),
                subtitle: const Text(
                  'Reemplaza los datos locales con una copia exportada',
                ),
                onTap: () => _importDatabase(settingsContext),
              ),
              ListTile(
                leading: Icon(
                  widget.isDarkMode
                      ? Icons.light_mode_outlined
                      : Icons.dark_mode_outlined,
                ),
                title: const Text('Tema de la aplicación'),
                subtitle: Text(
                  widget.isDarkMode ? 'Modo oscuro' : 'Modo claro',
                ),
                onTap: widget.onToggleTheme,
              ),
              ListTile(
                leading: const Icon(Icons.category_outlined),
                title: const Text('Categorías y tipos'),
                subtitle: const Text('Ingresos, gastos, patrimonio y cuentas'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(settingsContext).push(
                  MaterialPageRoute(
                    builder: (_) => Scaffold(
                      appBar: AppBar(
                        title: const Text('Categorías y tipos'),
                        actions: [
                          IconButton(
                            tooltip: 'Agregar categoría',
                            onPressed: _showCatDialog,
                            icon: const Icon(Icons.add),
                          ),
                        ],
                      ),
                      body: _buildCategoriesTab(false),
                    ),
                  ),
                ),
              ),
              const Divider(height: 8),
              ListTile(
                leading: const Icon(
                  Icons.logout_outlined,
                  color: AppColors.pastelCoral,
                ),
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
        fileName:
            'finanzas_hogar_${DateFormat('yyyyMMdd_HHmm').format(DateTime.now())}.db',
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
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Cargar copia'),
          ),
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
      builder: (ctx) => Align(
        alignment: Alignment.bottomCenter,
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
  Future<void> _showTxCreationOptionsSelector() async {
    final selectedOption = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Align(
        alignment: Alignment.bottomCenter,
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

                  // Opción 1: Registro por voz
                  ListTile(
                    leading: CircleAvatar(
                      backgroundColor: AppColors.pastelHoney.withOpacity(0.2),
                      child: const Icon(
                        Icons.mic_rounded,
                        color: AppColors.pastelHoney,
                      ),
                    ),
                    title: const Text(
                      'Agregar por voz',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    subtitle: const Text(
                      'Dicta el movimiento y revisa el posible registro',
                      style: TextStyle(fontSize: 12),
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    onTap: () => Navigator.pop(ctx, 'voice'),
                  ),
                  const SizedBox(height: 8),

                  // Opción 2: Escáner con IA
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
                    onTap: () => Navigator.pop(ctx, 'scan'),
                  ),
                  const SizedBox(height: 8),

                  // Opción 3: Registro Manual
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
                    onTap: () => Navigator.pop(ctx, 'manual'),
                  ),
                  const SizedBox(height: 8),
                  ListTile(
                    leading: CircleAvatar(
                      backgroundColor: AppColors.pastelLavender.withOpacity(
                        0.2,
                      ),
                      child: const Icon(
                        Icons.swap_horiz_rounded,
                        color: AppColors.pastelLavender,
                      ),
                    ),
                    title: const Text(
                      'Transferencia entre cuentas',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    subtitle: const Text(
                      'Mueve dinero entre tus cuentas sin registrarlo como gasto o ingreso',
                      style: TextStyle(fontSize: 12),
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    onTap: () {
                      if (accounts.length < 2) {
                        Navigator.pop(ctx);
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Crea al menos dos cuentas para registrar una transferencia.',
                            ),
                          ),
                        );
                        return;
                      }
                      Navigator.pop(ctx, 'transfer');
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (!mounted) return;
    if (selectedOption == 'voice') {
      await _startVoiceTransaction();
    } else if (selectedOption == 'scan') {
      _showScanSourceSelector();
    } else if (selectedOption == 'manual') {
      await _showTxDialog();
    } else if (selectedOption == 'transfer') {
      await _showTxDialog(transferMode: true);
    }
  }

  Future<void> _startVoiceTransaction() async {
    if (!await AiFinancialAssistantService.hasConsent()) {
      if (!mounted) return;
      final accepted = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Interpretación por IA'),
          content: const SingleChildScrollView(
            child: Text(
              'Para interpretar tu dictado, la app enviará únicamente el texto '
              'reconocido y los nombres disponibles de cuentas, categorías y '
              'medios de pago a Groq a través de la API autenticada. No se '
              'envía el audio ni el historial financiero. Podrás revisar y '
              'modificar el posible registro antes de guardarlo.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Ahora no'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Acepto y continuar'),
            ),
          ],
        ),
      );
      if (accepted != true) return;
      await AiFinancialAssistantService.setConsent(true);
    }

    if (!mounted) return;
    final speech = SpeechToText();
    var recognizedText = '';
    var isListening = false;
    var isInitializing = true;
    var errorText = '';
    var isProcessing = false;
    var stopRequested = false;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => StatefulBuilder(
        builder: (dialogContext, setSheetState) {
          Future<void> stopAndInterpret() async {
            if (isProcessing) return;
            isProcessing = true;
            setSheetState(() => isListening = false);
            await speech.stop();
            if (!mounted) return;
            final text = recognizedText.trim();
            if (text.isEmpty) {
              isProcessing = false;
              setSheetState(() {
                errorText =
                    'No se reconoció ningún movimiento. Intenta hablar de nuevo.';
              });
              return;
            }
            if (!sheetContext.mounted) return;
            Navigator.pop(sheetContext);
            await _interpretVoiceText(text);
          }

          Future<void> beginListening() async {
            setSheetState(() {
              isInitializing = true;
              errorText = '';
              isProcessing = false;
              stopRequested = false;
            });
            try {
              final initialized = await speech.initialize(
                onStatus: (status) {
                  if (status == 'done' || status == 'notListening') {
                    setSheetState(() => isListening = false);
                    if (stopRequested) return;
                    stopRequested = true;
                    if (recognizedText.trim().isNotEmpty) {
                      Future<void>.delayed(
                        const Duration(milliseconds: 250),
                        stopAndInterpret,
                      );
                    }
                  }
                },
                onError: (error) {
                  setSheetState(() {
                    isListening = false;
                    errorText = error.errorMsg.isNotEmpty
                        ? error.errorMsg
                        : 'No se pudo iniciar el reconocimiento de voz.';
                  });
                },
              );
              if (!initialized) {
                setSheetState(() {
                  isListening = false;
                  isInitializing = false;
                  errorText =
                      'El reconocimiento de voz no está disponible en este dispositivo.';
                });
                return;
              }
              setSheetState(() => isInitializing = false);
              await speech.listen(
                listenOptions: SpeechListenOptions(
                  localeId: 'es-ES',
                  listenFor: const Duration(seconds: 30),
                  pauseFor: const Duration(seconds: 5),
                ),
                onResult: (result) {
                  setSheetState(() {
                    recognizedText = result.recognizedWords.trim();
                  });
                  if (result.finalResult &&
                      result.recognizedWords.trim().isNotEmpty &&
                      !isProcessing &&
                      !stopRequested) {
                    stopRequested = true;
                    Future<void>.delayed(
                      const Duration(milliseconds: 250),
                      stopAndInterpret,
                    );
                  }
                },
              );
              setSheetState(() => isListening = true);
            } on MissingPluginException {
              setSheetState(() {
                isInitializing = false;
                isListening = false;
                errorText =
                    'La función de voz no está registrada en esta ejecución. '
                    'Cierra completamente la app y reinstala el APK actualizado.';
              });
            } catch (error) {
              setSheetState(() {
                isInitializing = false;
                isListening = false;
                errorText =
                    'No se pudo iniciar el microfono: ${error.toString()}';
              });
            }
          }

          if (isInitializing &&
              !isListening &&
              recognizedText.isEmpty &&
              errorText.isEmpty) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (isInitializing) beginListening();
            });
          }

          return Align(
            alignment: Alignment.bottomCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Material(
                color: Theme.of(dialogContext).cardColor,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(24),
                ),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    24,
                    20,
                    24,
                    24 + MediaQuery.viewInsetsOf(dialogContext).bottom,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Agregar movimiento por voz',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Cerrar',
                            onPressed: () {
                              speech.stop();
                              Navigator.pop(sheetContext);
                            },
                            icon: const Icon(Icons.close),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Container(
                        width: double.infinity,
                        constraints: const BoxConstraints(minHeight: 100),
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: Theme.of(
                            dialogContext,
                          ).colorScheme.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (isInitializing)
                              const Row(
                                children: [
                                  SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  ),
                                  SizedBox(width: 10),
                                  Text('Preparando el microfono…'),
                                ],
                              )
                            else if (isProcessing)
                              const Row(
                                children: [
                                  SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  ),
                                  SizedBox(width: 10),
                                  Text('Analizando el movimiento…'),
                                ],
                              )
                            else if (isListening)
                              const Row(
                                children: [
                                  Icon(Icons.graphic_eq),
                                  SizedBox(width: 8),
                                  Text('Escuchando…'),
                                ],
                              )
                            else
                              Text(
                                recognizedText.isEmpty
                                    ? 'Pulsa el microfono para dictar.'
                                    : recognizedText,
                              ),
                          ],
                        ),
                      ),
                      if (errorText.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        Text(
                          errorText,
                          style: TextStyle(
                            color: Theme.of(dialogContext).colorScheme.error,
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),
                      if (errorText.isNotEmpty)
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            onPressed: isProcessing
                                ? null
                                : () {
                                    recognizedText = '';
                                    setSheetState(() => errorText = '');
                                    beginListening();
                                  },
                            icon: const Icon(Icons.mic_rounded),
                            label: const Text('Hablar de nuevo'),
                          ),
                        )
                      else if (!isListening && !isInitializing && !isProcessing)
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            onPressed: beginListening,
                            icon: const Icon(Icons.mic_rounded),
                            label: const Text('Hablar'),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _showVoiceDebtConfirmation(VoiceTransactionResult result) async {
    final titleCtrl = TextEditingController(
      text:
          result.debtTitle ??
          (result.debtDirection == 'FROM_THIRD_PARTY'
              ? 'Deuda pendiente'
              : 'Deuda por pagar'),
    );
    final personCtrl = TextEditingController(text: result.debtPerson ?? '');
    final amountCtrl = TextEditingController(
      text: result.debtAmount?.toStringAsFixed(2) ?? '',
    );
    final noteCtrl = TextEditingController(text: result.debtNote ?? '');
    var direction = result.debtDirection ?? 'FROM_THIRD_PARTY';
    int? accountId;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            20,
            20,
            MediaQuery.viewInsetsOf(ctx).bottom + 20,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Confirmar deuda',
                  style: Theme.of(
                    ctx,
                  ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 12),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(
                      value: 'TO_THIRD_PARTY',
                      label: Text('Yo debo'),
                      icon: Icon(Icons.person_outline),
                    ),
                    ButtonSegment(
                      value: 'FROM_THIRD_PARTY',
                      label: Text('Me deben'),
                      icon: Icon(Icons.call_received_outlined),
                    ),
                  ],
                  selected: {
                    direction == 'TO_THIRD_PARTY'
                        ? 'TO_THIRD_PARTY'
                        : 'FROM_THIRD_PARTY',
                  },
                  onSelectionChanged: (values) =>
                      setDialogState(() => direction = values.first),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: titleCtrl,
                  decoration: const InputDecoration(labelText: 'Concepto'),
                ),
                TextField(
                  controller: personCtrl,
                  decoration: InputDecoration(
                    labelText: direction == 'FROM_THIRD_PARTY'
                        ? 'Persona que te debe'
                        : 'Acreedor',
                  ),
                ),
                TextField(
                  controller: amountCtrl,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(labelText: 'Monto'),
                ),
                TextField(
                  controller: noteCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Nota (opcional)',
                  ),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: () async {
                      final amount =
                          double.tryParse(
                            amountCtrl.text.replaceAll(',', '.'),
                          ) ??
                          0;
                      if (titleCtrl.text.trim().isEmpty ||
                          personCtrl.text.trim().isEmpty ||
                          amount <= 0) {
                        return;
                      }
                      await LocalDbService.insertLocalPersonalDebt(
                        title: titleCtrl.text,
                        direction: direction,
                        creditorName: personCtrl.text,
                        accountId: accountId,
                        amount: amount,
                        currency: result.currency ?? 'PEN',
                        dueDate: result.date,
                        note: noteCtrl.text,
                      );
                      if (!ctx.mounted) return;
                      Navigator.pop(ctx);
                      await loadLocalData();
                      if (!mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Deuda registrada correctamente'),
                        ),
                      );
                    },
                    child: const Text('Registrar deuda'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _interpretVoiceText(String spokenText) async {
    final messenger = ScaffoldMessenger.of(context);
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const AlertDialog(
        content: Row(
          children: [
            SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            SizedBox(width: 12),
            Expanded(child: Text('Interpretando el movimiento…')),
          ],
        ),
      ),
    );

    try {
      final allCategories =
          (initialData?['categories'] as List<dynamic>?) ?? categories;
      final transactionMethods =
          await LocalDbService.getLocalTransactionMethods();
      final result = await VoiceTransactionService.interpret(
        spokenText: spokenText,
        accounts: accounts,
        categories: allCategories,
        transactionMethods: transactionMethods,
      );
      if (!mounted) return;
      Navigator.pop(context);

      final account = accounts.cast<Map>().where((item) {
        return item['name']?.toString().trim() == result.accountName?.trim();
      }).firstOrNull;
      final category = allCategories.cast<Map>().where((item) {
        return item['name']?.toString().trim() == result.categoryName?.trim() &&
            item['type'] == result.transactionType;
      }).firstOrNull;
      final prefilledItems = result.items.map((item) {
        final itemCategory = allCategories.cast<Map>().where((categoryItem) {
          return categoryItem['name']?.toString().trim() ==
                  item.categoryName?.trim() &&
              categoryItem['type'] == 'EXPENSE';
        }).firstOrNull;
        final totalPrice =
            item.totalPrice ?? (item.unitPrice ?? 0) * item.quantity;
        return {
          'productName': item.productName,
          'quantity': item.quantity,
          'unitPrice': item.unitPrice ?? 0,
          'totalPrice': totalPrice,
          'categoryId': itemCategory?['id'] ?? category?['id'],
        };
      }).toList();

      if (result.debtDirection != null &&
          result.debtAmount != null &&
          result.reimbursementPerson == null) {
        await _showVoiceDebtConfirmation(result);
        return;
      }

      await _showTxDialog(
        prefilledData: {
          'transactionType': result.transactionType,
          'amount': result.amount,
          'currency': result.currency,
          'accountId': account?['id'],
          'categoryId': category?['id'],
          'description': result.description ?? '',
          'storeName': result.storeName,
          'transactionMethod':
              transactionMethods.cast<Map>().any(
                (item) => item['name'] == result.transactionMethod,
              )
              ? result.transactionMethod
              : null,
          'date': result.date,
          'isHousehold': result.isHousehold,
          'isHouseholdShared': result.isHouseholdShared,
          'locationAddress': result.locationAddress,
          'items': prefilledItems,
          'reimbursementPerson': result.reimbursementPerson,
          'reimbursementAmount': result.reimbursementAmount,
          'reimbursementCurrency': result.reimbursementCurrency,
        },
      );
    } catch (error) {
      if (!mounted) return;
      Navigator.pop(context);
      messenger.showSnackBar(
        SnackBar(
          content: Text(error.toString().replaceFirst('Exception: ', '')),
        ),
      );
    }
  }

  // 1. DIÁLOGO DE TRANSACCIÓN (GASTO VS INGRESO + DESGLOSE DE PRODUCTOS)
  Future<void> _showTxDialog({
    Map<String, dynamic>? prefilledData,
    bool transferMode = false,
  }) async {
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

    final isEditing =
        prefilledData?['id'] != null && prefilledData?['type'] != null;
    final linkedReimbursement = isEditing
        ? await LocalDbService.getLocalPersonalDebtForTransaction(
            prefilledData!['id'] as int,
          )
        : null;
    final subscriptionId = prefilledData?['subscriptionId'] as int?;
    final subscriptionDueDate =
        prefilledData?['subscriptionDueDate'] as String?;
    final isSubscriptionPayment =
        subscriptionId != null && subscriptionDueDate != null;
    String selectedType = transferMode
        ? 'EXPENSE'
        : prefilledData?['transactionType'] ??
              prefilledData?['type'] ??
              'EXPENSE';
    final preferredAccounts = accounts
        .where(
          (account) =>
              (account['isPreferredForTransactions'] == 1 ||
                  account['isPreferredForTransactions'] == true) &&
              (account['availableForUse'] == null ||
                  account['availableForUse'] == 1 ||
                  account['availableForUse'] == true),
        )
        .toList();
    int selectedAcc =
        accounts.any((a) => a['id'] == prefilledData?['accountId'])
        ? prefilledData!['accountId'] as int
        : preferredAccounts.isNotEmpty
        ? preferredAccounts.first['id'] as int
        : accounts.first['id'] as int;
    int? transferAccountId;
    final initialMethods = transactionMethods
        .where(
          (m) =>
              (m['appliesTo'] == selectedType || m['appliesTo'] == 'BOTH') &&
              (transferMode ||
                  m['name'] != 'Transferencia entre mis cuentas') &&
              (!isSubscriptionPayment ||
                  m['name'] != 'Transferencia entre mis cuentas'),
        )
        .toList();
    var selectedMethod = transferMode
        ? 'Transferencia entre mis cuentas'
        : initialMethods.any(
            (method) => method['name'] == prefilledData?['transactionMethod'],
          )
        ? prefilledData!['transactionMethod'] as String
        : initialMethods.isNotEmpty
        ? initialMethods.first['name'] as String
        : 'Efectivo';

    List<dynamic> filteredCats = allCategories
        .where((c) => c['type'] == selectedType)
        .toList();
    int? selectedCat =
        filteredCats.any((c) => c['id'] == prefilledData?['categoryId'])
        ? prefilledData!['categoryId'] as int
        : (filteredCats.isNotEmpty ? filteredCats.first['id'] : null);

    bool isHome =
        !transferMode &&
        (prefilledData?['isHousehold'] == 1 ||
            prefilledData?['isHousehold'] == true);
    var isHouseholdShared =
        !transferMode &&
        (prefilledData?['isHouseholdShared'] == 1 ||
            prefilledData?['isHouseholdShared'] == true);
    var isReimbursement =
        !transferMode && linkedReimbursement != null ||
        (!transferMode &&
            (prefilledData?['reimbursementPerson'] as String?)
                    ?.trim()
                    .isNotEmpty ==
                true);
    final activeMemberId =
        profile['activeMemberId'] as String? ?? profile['ownerId'] as String;
    final prefilledMemberId = prefilledData?['memberId'] as String?;
    String selectedMemberId =
        members.any((member) => member['id'] == prefilledMemberId)
        ? prefilledMemberId ?? activeMemberId
        : activeMemberId;
    final isCreditCard = () =>
        (accounts.firstWhere((account) => account['id'] == selectedAcc)['type']
                    as String? ??
                '')
            .toLowerCase()
            .contains('crédito');
    var isInstallmentPurchase = false;
    final installmentTotalCtrl = TextEditingController(text: '1');
    final installmentPaidCtrl = TextEditingController(text: '0');
    final installmentAmountCtrl = TextEditingController();
    var isInstallmentAmountManuallyEdited = false;
    final selectedShareMemberIds = members
        .map((member) => member['id'] as String)
        .toSet();
    var customSplit = false;
    final customShareAmounts = <String, String>{};
    final amtCtrl = TextEditingController(
      text:
          prefilledData?['amount'] is num &&
              (prefilledData!['amount'] as num) > 0
          ? (prefilledData['amount'] as num).toStringAsFixed(2)
          : '',
    );
    final reimbursementPersonCtrl = TextEditingController(
      text:
          linkedReimbursement?['creditorName'] as String? ??
          prefilledData?['reimbursementPerson'] as String? ??
          '',
    );
    final reimbursementAmountCtrl = TextEditingController(
      text:
          (linkedReimbursement?['amount'] as num? ??
                  prefilledData?['reimbursementAmount'] as num? ??
                  prefilledData?['accountAmount'] as num? ??
                  prefilledData?['amount'] as num?)
              ?.toStringAsFixed(2) ??
          '',
    );
    var isReimbursementAmountManuallyEdited = linkedReimbursement != null;
    final selectedAccount = accounts.firstWhere(
      (account) => account['id'] == selectedAcc,
    );
    var selectedCurrency =
        prefilledData?['currency'] as String? ??
        selectedAccount['currency'] as String? ??
        'PEN';
    var exchangeRateSource =
        prefilledData?['exchangeRateSource'] as String? ?? 'MANUAL';
    final exchangeRateCtrl = TextEditingController(
      text: prefilledData?['exchangeRate'] == null
          ? ''
          : '${prefilledData!['exchangeRate']}',
    );
    double? dailyUsdToPen;
    DateTime? dailyRateDate;
    String? dailyRateProvider;
    DateTime? dailyRateEffectiveDate;
    var dailyRateRequestId = 0;
    var showAdvancedOptions =
        transferMode ||
        (prefilledData?['locationAddress'] as String?)?.trim().isNotEmpty ==
            true ||
        prefilledData?['items'] is List &&
            (prefilledData?['items'] as List).isNotEmpty ||
        (prefilledData?['reimbursementPerson'] as String?)?.trim().isNotEmpty ==
            true;
    var selectedDate =
        DateTime.tryParse(prefilledData?['date'] as String? ?? '') ??
        DateTime.now();
    final descCtrl = TextEditingController(
      text: prefilledData?['description'] ?? '',
    );
    final storeCtrl = TextEditingController(
      text: prefilledData?['storeName'] ?? '',
    );
    final addressCtrl = TextEditingController(
      text: prefilledData?['locationAddress'] as String? ?? '',
    );
    SelectedLocation? selectedLocation;
    final pendingAttachments = <LocalAttachmentFile>[];

    List<Map<String, dynamic>> items = [];
    final prefilledItems =
        prefilledData?['items'] ??
        (prefilledData?['itemsJson'] is String
            ? jsonDecode(prefilledData!['itemsJson'] as String)
            : null);
    if (prefilledItems is List) {
      for (var it in prefilledItems) {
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
      builder: (ctx) => Align(
        alignment: Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 580),
          child: Material(
            color: Theme.of(ctx).colorScheme.surface,
            clipBehavior: Clip.antiAlias,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            child: Padding(
              padding: EdgeInsets.only(
                top: 12,
                left: 20,
                right: 20,
                bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
              ),
              child: StatefulBuilder(
                builder: (ctx, setM) {
                  final isExpense = selectedType == 'EXPENSE';
                  final selectedAccount = accounts.firstWhere(
                    (account) => account['id'] == selectedAcc,
                  );
                  final accountCurrency =
                      selectedAccount['currency'] as String? ?? 'PEN';
                  final isAccountTransfer =
                      transferMode ||
                      selectedMethod == 'Transferencia entre mis cuentas';
                  final transferDestinationAccount =
                      isAccountTransfer &&
                          transferAccountId != null &&
                          transferAccountId != selectedAcc
                      ? accounts.cast<Map<String, dynamic>>().firstWhere(
                          (account) => account['id'] == transferAccountId,
                          orElse: () => <String, dynamic>{},
                        )
                      : null;
                  final transferDestinationCurrency =
                      transferDestinationAccount == null ||
                          transferDestinationAccount.isEmpty
                      ? null
                      : transferDestinationAccount['currency'] as String? ??
                            'PEN';
                  final allowsMultipleCurrencies =
                      selectedAccount['multiCurrency'] == 1 ||
                      selectedAccount['multiCurrency'] == true;
                  final hasCurrencyConversion =
                      selectedCurrency != accountCurrency;
                  final hasTransferCurrencyConversion =
                      isAccountTransfer &&
                      transferDestinationCurrency != null &&
                      transferDestinationCurrency != selectedCurrency;
                  final conversionAccountCurrency = hasCurrencyConversion
                      ? accountCurrency
                      : hasTransferCurrencyConversion
                      ? transferDestinationCurrency
                      : accountCurrency;
                  final showsExchangeRate =
                      hasCurrencyConversion || hasTransferCurrencyConversion;
                  final supportsDailyRate =
                      (selectedCurrency == 'USD' &&
                          conversionAccountCurrency == 'PEN') ||
                      (selectedCurrency == 'PEN' &&
                          conversionAccountCurrency == 'USD');

                  void prefillReimbursementAmount() {
                    if (isReimbursementAmountManuallyEdited) return;
                    final expenseAmount = double.tryParse(
                      amtCtrl.text.replaceAll(',', '.'),
                    );
                    if (expenseAmount == null ||
                        !expenseAmount.isFinite ||
                        expenseAmount <= 0) {
                      return;
                    }
                    var accountAmount = expenseAmount;
                    final currentAccountCurrency =
                        accounts.firstWhere(
                              (account) => account['id'] == selectedAcc,
                            )['currency']
                            as String? ??
                        'PEN';
                    if (selectedCurrency != currentAccountCurrency) {
                      final rate = double.tryParse(
                        exchangeRateCtrl.text.replaceAll(',', '.'),
                      );
                      if (rate == null || !rate.isFinite || rate <= 0) return;
                      accountAmount *= rate;
                    }
                    reimbursementAmountCtrl.text = accountAmount
                        .toStringAsFixed(2);
                  }

                  void updateInstallmentEstimate() {
                    if (!isInstallmentPurchase ||
                        isInstallmentAmountManuallyEdited) {
                      return;
                    }
                    final principal =
                        double.tryParse(amtCtrl.text.replaceAll(',', '.')) ?? 0;
                    final installmentCount =
                        int.tryParse(installmentTotalCtrl.text) ?? 0;
                    final account = accounts.firstWhere(
                      (item) => item['id'] == selectedAcc,
                    );
                    final annualTea = (account['installmentTea'] as num? ?? 0)
                        .toDouble();
                    if (!principal.isFinite ||
                        principal <= 0 ||
                        installmentCount <= 0 ||
                        !annualTea.isFinite ||
                        annualTea < 0) {
                      installmentAmountCtrl.clear();
                      return;
                    }
                    installmentAmountCtrl.text =
                        CardInstallmentCalculator.estimateFixedInstallment(
                          principal: principal,
                          installments: installmentCount,
                          annualTeaPercent: annualTea,
                        ).toStringAsFixed(2);
                  }

                  bool isSameDay(DateTime first, DateTime second) =>
                      first.year == second.year &&
                      first.month == second.month &&
                      first.day == second.day;

                  Future<double?> loadDailyRate(DateTime date) async {
                    final requestId = ++dailyRateRequestId;
                    bool isCurrentRequest() =>
                        requestId == dailyRateRequestId &&
                        exchangeRateSource == 'DAILY' &&
                        isSameDay(selectedDate, date);

                    try {
                      final quote = await ExchangeRateService.getUsdToPenQuote(
                        date: date,
                      );
                      if (!ctx.mounted || !isCurrentRequest()) return null;
                      setM(() {
                        dailyUsdToPen = quote.usdToPen;
                        dailyRateDate = date;
                        dailyRateProvider = quote.provider;
                        dailyRateEffectiveDate = quote.date;
                        exchangeRateCtrl.text =
                            (selectedCurrency == 'USD' &&
                                        conversionAccountCurrency == 'PEN'
                                    ? quote.usdToPen
                                    : 1 / quote.usdToPen)
                                .toStringAsFixed(4);
                        prefillReimbursementAmount();
                      });
                      if (quote.provider != 'BCRP' ||
                          !isSameDay(date, quote.date)) {
                        final message = 'Fuente: ${quote.provider}. ';
                        ScaffoldMessenger.of(ctx).showSnackBar(
                          SnackBar(
                            content: Text(
                              '$message'
                              '${isSameDay(date, quote.date) ? '' : 'No hay cambio publicado para ${DateFormat('dd/MM/yyyy', 'es_PE').format(date)}. '}'
                              'Cotización efectiva: ${DateFormat('dd/MM/yyyy', 'es_PE').format(quote.date)}.',
                            ),
                          ),
                        );
                      }
                      return quote.usdToPen;
                    } catch (error) {
                      if (!ctx.mounted || !isCurrentRequest()) return null;
                      setM(() {
                        exchangeRateSource = 'MANUAL';
                        dailyUsdToPen = null;
                        dailyRateDate = null;
                        dailyRateProvider = null;
                        dailyRateEffectiveDate = null;
                        exchangeRateCtrl.clear();
                      });
                      ScaffoldMessenger.of(ctx).showSnackBar(
                        SnackBar(
                          content: Text(
                            'No se pudo obtener el cambio para ${DateFormat('dd/MM/yyyy', 'es_PE').format(date)}: $error. Ingresa el cambio manualmente.',
                          ),
                        ),
                      );
                      return null;
                    }
                  }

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
                          child: Container(
                            width: 38,
                            height: 4,
                            decoration: BoxDecoration(
                              color: Theme.of(ctx).colorScheme.onSurfaceVariant
                                  .withValues(alpha: 0.45),
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                isEditing
                                    ? 'EDITAR MOVIMIENTO'
                                    : isSubscriptionPayment
                                    ? 'REGISTRAR PAGO'
                                    : transferMode
                                    ? 'NUEVA TRANSFERENCIA'
                                    : isExpense
                                    ? 'NUEVO GASTO'
                                    : 'NUEVO INGRESO',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 1.1,
                                  color: Theme.of(
                                    ctx,
                                  ).colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Cerrar',
                              visualDensity: VisualDensity.compact,
                              onPressed: () => Navigator.of(ctx).pop(),
                              icon: const Icon(Icons.close, size: 20),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        if (isSubscriptionPayment)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: Text(
                              'Pago de suscripción • Vencimiento ${DateFormat('dd/MM/yyyy').format(DateTime.parse(subscriptionDueDate))}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                color: AppColors.pastelSage,
                              ),
                            ),
                          )
                        else if (transferMode)
                          Container(
                            width: double.infinity,
                            margin: const EdgeInsets.only(bottom: 12),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: AppColors.pastelLavender.withValues(
                                alpha: 0.14,
                              ),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: const Text(
                              'Mueve dinero entre dos cuentas propias. No se registrará como ingreso ni como gasto.',
                            ),
                          )
                        else
                          SizedBox(
                            width: double.infinity,
                            child: SegmentedButton<String>(
                              showSelectedIcon: false,
                              segments: const [
                                ButtonSegment(
                                  value: 'EXPENSE',
                                  label: Text('Gasto'),
                                  icon: Icon(Icons.arrow_upward, size: 16),
                                ),
                                ButtonSegment(
                                  value: 'INCOME',
                                  label: Text('Ingreso'),
                                  icon: Icon(Icons.arrow_downward, size: 16),
                                ),
                              ],
                              selected: {selectedType},
                              onSelectionChanged: (s) {
                                setM(() {
                                  selectedType = s.first;
                                  final compatibleMethods = transactionMethods
                                      .where(
                                        (m) =>
                                            m['appliesTo'] == selectedType ||
                                            m['appliesTo'] == 'BOTH',
                                      )
                                      .toList();
                                  if (!compatibleMethods.any(
                                    (m) => m['name'] == selectedMethod,
                                  )) {
                                    selectedMethod =
                                        compatibleMethods.isNotEmpty
                                        ? compatibleMethods.first['name']
                                              as String
                                        : 'Efectivo';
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

                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            if (allowsMultipleCurrencies)
                              SizedBox(
                                width: 92,
                                child: DropdownButtonFormField<String>(
                                  value: selectedCurrency,
                                  isExpanded: true,
                                  decoration: const InputDecoration(
                                    isDense: true,
                                    contentPadding: EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 15,
                                    ),
                                  ),
                                  items: const [
                                    DropdownMenuItem(
                                      value: 'PEN',
                                      child: Text('PEN'),
                                    ),
                                    DropdownMenuItem(
                                      value: 'USD',
                                      child: Text('USD'),
                                    ),
                                    DropdownMenuItem(
                                      value: 'EUR',
                                      child: Text('EUR'),
                                    ),
                                  ],
                                  onChanged: (value) {
                                    setM(() {
                                      dailyRateRequestId++;
                                      selectedCurrency =
                                          value ?? accountCurrency;
                                      exchangeRateCtrl.clear();
                                      exchangeRateSource = 'MANUAL';
                                      dailyUsdToPen = null;
                                      dailyRateDate = null;
                                      dailyRateProvider = null;
                                      dailyRateEffectiveDate = null;
                                    });
                                    if (isReimbursement) {
                                      prefillReimbursementAmount();
                                    }
                                  },
                                ),
                              )
                            else
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 14,
                                ),
                                decoration: BoxDecoration(
                                  color: Theme.of(ctx)
                                      .colorScheme
                                      .surfaceContainerHighest
                                      .withValues(alpha: 0.55),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Text(
                                  accountCurrency,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: TextField(
                                controller: amtCtrl,
                                readOnly: isEditing,
                                onChanged: (_) {
                                  setM(() {});
                                  updateInstallmentEstimate();
                                  if (isReimbursement) {
                                    prefillReimbursementAmount();
                                  }
                                },
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                      decimal: true,
                                    ),
                                style: TextStyle(
                                  fontSize: 27,
                                  fontWeight: FontWeight.w700,
                                  color: isExpense
                                      ? transferMode
                                            ? AppColors.pastelLavender
                                            : Theme.of(ctx).colorScheme.error
                                      : AppColors.pastelMint,
                                ),
                                decoration: InputDecoration(
                                  labelText: isEditing
                                      ? 'Monto registrado'
                                      : 'Monto',
                                  hintText: '0,00',
                                  border: InputBorder.none,
                                  enabledBorder: InputBorder.none,
                                  focusedBorder: InputBorder.none,
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const Divider(height: 20),

                        TextField(
                          controller: descCtrl,
                          decoration: InputDecoration(
                            labelText: 'Concepto',
                            hintText: transferMode
                                ? 'Ej. Ahorro mensual'
                                : isExpense
                                ? 'Ej. Desayuno, compras...'
                                : 'Ej. Sueldo, venta...',
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(
                                color: Theme.of(ctx).colorScheme.outlineVariant,
                              ),
                            ),
                          ),
                        ),
                        if (!transferMode) ...[
                          const SizedBox(height: 14),
                          Text(
                            'Categoría',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 8),
                          if (filteredCats.isEmpty)
                            Text(
                              'No hay categorías para este tipo de movimiento.',
                              style: TextStyle(
                                color: Theme.of(
                                  ctx,
                                ).colorScheme.onSurfaceVariant,
                              ),
                            )
                          else
                            SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                children: [
                                  for (final category in filteredCats)
                                    Padding(
                                      padding: const EdgeInsets.only(right: 8),
                                      child: ChoiceChip(
                                        showCheckmark: false,
                                        avatar: _categoryIconWidget(
                                          Map<String, dynamic>.from(
                                            category as Map,
                                          ),
                                          size: 15,
                                          color: selectedCat == category['id']
                                              ? _categoryAccent(selectedType)
                                              : Theme.of(
                                                  ctx,
                                                ).colorScheme.onSurfaceVariant,
                                        ),
                                        label: Text(
                                          category['name'] as String,
                                          style: TextStyle(
                                            color: selectedCat == category['id']
                                                ? _categoryAccent(selectedType)
                                                : null,
                                          ),
                                        ),
                                        selected: selectedCat == category['id'],
                                        selectedColor: _categoryAccent(
                                          selectedType,
                                        ).withValues(alpha: 0.16),
                                        backgroundColor: Theme.of(ctx)
                                            .colorScheme
                                            .surfaceContainerHighest
                                            .withValues(alpha: 0.3),
                                        side: BorderSide(
                                          color: selectedCat == category['id']
                                              ? _categoryAccent(
                                                  selectedType,
                                                ).withValues(alpha: 0.55)
                                              : Theme.of(
                                                  ctx,
                                                ).colorScheme.outlineVariant,
                                        ),
                                        onSelected: (_) => setM(
                                          () => selectedCat =
                                              category['id'] as int,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          const SizedBox(height: 10),
                        ],
                        Row(
                          children: [
                            if (!transferMode)
                              IconButton(
                                tooltip: showAdvancedOptions
                                    ? 'Ocultar opciones'
                                    : 'Más opciones',
                                visualDensity: VisualDensity.compact,
                                onPressed: () => setM(
                                  () => showAdvancedOptions =
                                      !showAdvancedOptions,
                                ),
                                icon: Icon(
                                  showAdvancedOptions
                                      ? Icons.expand_less
                                      : Icons.tune_outlined,
                                ),
                              ),
                            const Spacer(),
                            OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 8,
                                ),
                              ),
                              icon: const Icon(
                                Icons.calendar_today_outlined,
                                size: 16,
                              ),
                              label: Text(
                                DateFormat(
                                  'dd MMM · HH:mm',
                                  'es_PE',
                                ).format(selectedDate),
                              ),
                              onPressed: () async {
                                final date = await showDatePicker(
                                  context: ctx,
                                  initialDate: selectedDate,
                                  firstDate: DateTime(2000),
                                  lastDate: DateTime.now(),
                                );
                                if (date == null || !ctx.mounted) return;
                                final time = await showTimePicker(
                                  context: ctx,
                                  initialTime: TimeOfDay.fromDateTime(
                                    selectedDate,
                                  ),
                                );
                                if (time == null || !ctx.mounted) return;
                                dailyRateRequestId++;
                                final shouldLoadDailyRate =
                                    exchangeRateSource == 'DAILY';
                                setM(() {
                                  selectedDate = DateTime(
                                    date.year,
                                    date.month,
                                    date.day,
                                    time.hour,
                                    time.minute,
                                  );
                                  if (shouldLoadDailyRate) {
                                    dailyUsdToPen = null;
                                    dailyRateDate = null;
                                    dailyRateProvider = null;
                                    dailyRateEffectiveDate = null;
                                    exchangeRateCtrl.clear();
                                  }
                                });
                                if (shouldLoadDailyRate) {
                                  await loadDailyRate(selectedDate);
                                }
                              },
                            ),
                          ],
                        ),
                        if (showAdvancedOptions || transferMode) ...[
                          const SizedBox(height: 10),
                          DropdownButtonFormField<int>(
                            initialValue: selectedAcc,
                            decoration: InputDecoration(
                              labelText: transferMode
                                  ? 'Cuenta de origen'
                                  : 'Cuenta o tarjeta',
                              prefixIcon: const Icon(Icons.credit_card),
                            ),
                            items: accounts
                                .map(
                                  (account) => DropdownMenuItem<int>(
                                    value: account['id'],
                                    child: Text(
                                      '${account['name']} (${account['type']})',
                                    ),
                                  ),
                                )
                                .toList(),
                            onChanged: (value) {
                              if (value == null) return;
                              setM(() {
                                selectedAcc = value;
                                dailyRateRequestId++;
                                exchangeRateCtrl.clear();
                                exchangeRateSource = 'MANUAL';
                                dailyUsdToPen = null;
                                dailyRateDate = null;
                                dailyRateProvider = null;
                                dailyRateEffectiveDate = null;
                                final account = accounts.firstWhere(
                                  (item) => item['id'] == value,
                                );
                                final supportsMultiple =
                                    account['multiCurrency'] == 1 ||
                                    account['multiCurrency'] == true;
                                if (!supportsMultiple) {
                                  selectedCurrency =
                                      account['currency'] as String? ?? 'PEN';
                                }
                                if (!isCreditCard()) {
                                  isInstallmentPurchase = false;
                                }
                                updateInstallmentEstimate();
                              });
                              if (isReimbursement) {
                                prefillReimbursementAmount();
                              }
                            },
                          ),
                          const SizedBox(height: 10),
                          if (!transferMode)
                            DropdownButtonFormField<String>(
                              initialValue: selectedMethod,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Medio de pago',
                                helperText:
                                    'Configúralos en Ajustes > Categorías y tipos',
                                prefixIcon: Icon(Icons.payments_outlined),
                              ),
                              items: transactionMethods
                                  .where(
                                    (method) =>
                                        (method['appliesTo'] == selectedType ||
                                            method['appliesTo'] == 'BOTH') &&
                                        method['name'] !=
                                            'Transferencia entre mis cuentas' &&
                                        (!isSubscriptionPayment ||
                                            method['name'] !=
                                                'Transferencia entre mis cuentas'),
                                  )
                                  .map(
                                    (method) => DropdownMenuItem<String>(
                                      value: method['name'] as String,
                                      child: Text(method['name'] as String),
                                    ),
                                  )
                                  .toList(),
                              onChanged: (value) => setM(() {
                                selectedMethod = value ?? selectedMethod;
                                if (selectedMethod !=
                                    'Transferencia entre mis cuentas') {
                                  transferAccountId = null;
                                }
                              }),
                            ),
                          if (selectedMethod ==
                              'Transferencia entre mis cuentas') ...[
                            const SizedBox(height: 10),
                            DropdownButtonFormField<int>(
                              initialValue: transferAccountId,
                              decoration: const InputDecoration(
                                labelText: 'Cuenta de destino',
                                prefixIcon: Icon(
                                  Icons.account_balance_outlined,
                                ),
                              ),
                              items: accounts
                                  .where(
                                    (account) => account['id'] != selectedAcc,
                                  )
                                  .map(
                                    (account) => DropdownMenuItem<int>(
                                      value: account['id'] as int,
                                      child: Text(account['name'] as String),
                                    ),
                                  )
                                  .toList(),
                              onChanged: (value) => setM(() {
                                transferAccountId = value;
                                if (selectedCurrency == accountCurrency) {
                                  exchangeRateCtrl.clear();
                                  exchangeRateSource = 'MANUAL';
                                  dailyUsdToPen = null;
                                  dailyRateDate = null;
                                  dailyRateProvider = null;
                                  dailyRateEffectiveDate = null;
                                }
                              }),
                            ),
                          ],
                        ],
                        if (showsExchangeRate && showAdvancedOptions) ...[
                          const SizedBox(height: 8),
                          Card(
                            color: AppColors.pastelSky.withOpacity(0.08),
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Conversión del movimiento a $conversionAccountCurrency',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  if (supportsDailyRate)
                                    SegmentedButton<String>(
                                      segments: const [
                                        ButtonSegment(
                                          value: 'DAILY',
                                          label: Text('Cambio del día'),
                                          icon: Icon(Icons.cloud_sync_outlined),
                                        ),
                                        ButtonSegment(
                                          value: 'MANUAL',
                                          label: Text('Manual'),
                                          icon: Icon(Icons.edit_outlined),
                                        ),
                                      ],
                                      selected: {exchangeRateSource},
                                      onSelectionChanged: (value) async {
                                        final source = value.first;
                                        if (source == 'MANUAL') {
                                          dailyRateRequestId++;
                                        }
                                        setM(() {
                                          exchangeRateSource = source;
                                          if (source == 'MANUAL') {
                                            dailyUsdToPen = null;
                                            dailyRateDate = null;
                                            dailyRateProvider = null;
                                            dailyRateEffectiveDate = null;
                                          }
                                        });
                                        if (source == 'DAILY') {
                                          await loadDailyRate(selectedDate);
                                        }
                                      },
                                    ),
                                  if (!supportsDailyRate)
                                    const Text(
                                      'Para esta moneda, ingresa el cambio manualmente.',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: Colors.grey,
                                      ),
                                    ),
                                  const SizedBox(height: 8),
                                  TextField(
                                    controller: exchangeRateCtrl,
                                    onChanged: (_) {
                                      setM(() {});
                                      if (isReimbursement) {
                                        prefillReimbursementAmount();
                                      }
                                    },
                                    readOnly:
                                        exchangeRateSource == 'DAILY' &&
                                        dailyUsdToPen != null,
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                          decimal: true,
                                        ),
                                    decoration: InputDecoration(
                                      labelText:
                                          '1 $selectedCurrency = ? $conversionAccountCurrency',
                                      suffixIcon:
                                          supportsDailyRate &&
                                              exchangeRateSource == 'DAILY'
                                          ? IconButton(
                                              tooltip:
                                                  'Actualizar tipo de cambio',
                                              onPressed: () =>
                                                  loadDailyRate(selectedDate),
                                              icon: const Icon(Icons.refresh),
                                            )
                                          : null,
                                    ),
                                  ),
                                  if (isAccountTransfer &&
                                      transferDestinationCurrency != null) ...[
                                    const SizedBox(height: 8),
                                    Builder(
                                      builder: (context) {
                                        final amount = double.tryParse(
                                          amtCtrl.text.replaceAll(',', '.'),
                                        );
                                        final manualRate = double.tryParse(
                                          exchangeRateCtrl.text.replaceAll(
                                            ',',
                                            '.',
                                          ),
                                        );
                                        double? usdToPenRate;
                                        if (exchangeRateSource == 'DAILY') {
                                          usdToPenRate = dailyUsdToPen;
                                        } else if (manualRate != null &&
                                            manualRate.isFinite &&
                                            manualRate > 0) {
                                          if (selectedCurrency == 'USD' &&
                                              conversionAccountCurrency ==
                                                  'PEN') {
                                            usdToPenRate = manualRate;
                                          } else if (selectedCurrency ==
                                                  'PEN' &&
                                              conversionAccountCurrency ==
                                                  'USD') {
                                            final reciprocal = 1 / manualRate;
                                            if (reciprocal.isFinite) {
                                              usdToPenRate = reciprocal;
                                            }
                                          }
                                        }
                                        double? sourceAmount;
                                        double? destinationAmount;
                                        if (amount != null &&
                                            amount.isFinite &&
                                            amount > 0) {
                                          if (selectedCurrency ==
                                              accountCurrency) {
                                            sourceAmount = amount;
                                          } else if (usdToPenRate != null) {
                                            sourceAmount =
                                                ExchangeRateService.convert(
                                                  amount: amount,
                                                  from: selectedCurrency,
                                                  to: accountCurrency,
                                                  usdToPen: usdToPenRate,
                                                );
                                          }
                                          if (transferDestinationCurrency ==
                                              selectedCurrency) {
                                            destinationAmount = amount;
                                          } else if (usdToPenRate != null) {
                                            destinationAmount =
                                                ExchangeRateService.convert(
                                                  amount: amount,
                                                  from: selectedCurrency,
                                                  to: transferDestinationCurrency,
                                                  usdToPen: usdToPenRate,
                                                );
                                          }
                                        }
                                        return Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              sourceAmount == null
                                                  ? 'Ingresa un monto y tipo de cambio válido para calcular el descuento.'
                                                  : 'Se descontará de la cuenta de origen: ${_format(sourceAmount, accountCurrency)}',
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                            const SizedBox(height: 4),
                                            Text(
                                              destinationAmount == null
                                                  ? 'Ingresa un tipo de cambio válido para ver cuánto se acreditará.'
                                                  : 'Se acreditará en la cuenta de destino: ${_format(destinationAmount, transferDestinationCurrency)}',
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ],
                                        );
                                      },
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 10),

                        if (showAdvancedOptions &&
                            !transferMode &&
                            isExpense &&
                            isCreditCard() &&
                            !isEditing) ...[
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text(
                              'Compra en cuotas',
                              style: TextStyle(fontWeight: FontWeight.w600),
                            ),
                            subtitle: const Text(
                              'Registra el gasto total y controla los abonos mensuales de la tarjeta.',
                            ),
                            value: isInstallmentPurchase,
                            onChanged: (value) => setM(() {
                              isInstallmentPurchase = value;
                              updateInstallmentEstimate();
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
                                      child: Text(
                                        'Plan de cuotas',
                                        style: TextStyle(
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                    Row(
                                      children: [
                                        Expanded(
                                          child: TextField(
                                            controller: installmentTotalCtrl,
                                            keyboardType: TextInputType.number,
                                            onChanged: (_) =>
                                                updateInstallmentEstimate(),
                                            decoration: const InputDecoration(
                                              labelText: 'Cuotas totales',
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: TextField(
                                            controller: installmentPaidCtrl,
                                            keyboardType: TextInputType.number,
                                            decoration: const InputDecoration(
                                              labelText: 'Ya pagadas',
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: TextField(
                                            controller: installmentAmountCtrl,
                                            keyboardType:
                                                const TextInputType.numberWithOptions(
                                                  decimal: true,
                                                ),
                                            onChanged: (_) =>
                                                isInstallmentAmountManuallyEdited =
                                                    true,
                                            decoration: const InputDecoration(
                                              labelText: 'Cuota aprox.',
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 6),
                                    const Align(
                                      alignment: Alignment.centerLeft,
                                      child: Text(
                                        'Puedes registrar una deuda ya iniciada: las cuotas pagadas se reflejarán como abonos históricos.',
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: Colors.grey,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          const SizedBox(height: 8),
                        ],

                        if (showAdvancedOptions &&
                            !transferMode &&
                            isExpense &&
                            !isEditing) ...[
                          TextField(
                            controller: storeCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Establecimiento / Tienda (Opcional)',
                              prefixIcon: Icon(Icons.storefront_outlined),
                              hintText: 'Ej: Tottus, Wong, Grifo Primax',
                            ),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: addressCtrl,
                                  decoration: InputDecoration(
                                    labelText: 'Lugar / Dirección (Opcional)',
                                    prefixIcon: Icon(
                                      Icons.location_on_outlined,
                                    ),
                                    hintText:
                                        'Ej: San Isidro, Av. Las Begonias',
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              IconButton.filledTonal(
                                tooltip: 'Seleccionar en mapa',
                                icon: const Icon(Icons.map_outlined),
                                onPressed: () async {
                                  final picked = await Navigator.of(ctx)
                                      .push<SelectedLocation>(
                                        MaterialPageRoute(
                                          builder: (_) => LocationPickerScreen(
                                            initialLocation: selectedLocation,
                                          ),
                                        ),
                                      );
                                  if (picked == null) return;
                                  setM(() {
                                    selectedLocation = picked;
                                    addressCtrl.text = picked.address;
                                    if (storeCtrl.text.trim().isEmpty)
                                      storeCtrl.text = picked.name;
                                  });
                                },
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                        ] else if (showAdvancedOptions && !transferMode) ...[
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

                        if (showAdvancedOptions)
                          StatefulBuilder(
                            builder: (context, setAttachmentState) => OutlinedButton.icon(
                              onPressed: () async {
                                final selected =
                                    await showModalBottomSheet<
                                      List<LocalAttachmentFile>
                                    >(
                                      context: context,
                                      builder: (sheetCtx) => SafeArea(
                                        child: Wrap(
                                          children: [
                                            ListTile(
                                              leading: const Icon(
                                                Icons.camera_alt_outlined,
                                              ),
                                              title: const Text('Tomar foto'),
                                              onTap: () async => Navigator.pop(
                                                sheetCtx,
                                                await AttachmentService.takePhoto(),
                                              ),
                                            ),
                                            ListTile(
                                              leading: const Icon(
                                                Icons.upload_file_outlined,
                                              ),
                                              title: const Text(
                                                'Elegir foto o documento',
                                              ),
                                              onTap: () async => Navigator.pop(
                                                sheetCtx,
                                                await AttachmentService.pickFiles(),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    );
                                if (selected == null) return;
                                pendingAttachments.addAll(selected);
                                setAttachmentState(() {});
                              },
                              icon: const Icon(Icons.attach_file),
                              label: Text(
                                pendingAttachments.isEmpty
                                    ? 'Adjuntar foto o documento'
                                    : '${pendingAttachments.length} archivo(s) seleccionado(s)',
                              ),
                            ),
                          ),
                        const SizedBox(height: 8),

                        if (showAdvancedOptions && !transferMode)
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              isExpense
                                  ? '🏠 Gasto del Hogar'
                                  : '🏠 Aporte al Fondo Común de la Casa',
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            subtitle: isExpense
                                ? const Text(
                                    'La división entre miembros se configura por separado.',
                                    style: TextStyle(fontSize: 12),
                                  )
                                : null,
                            value: isHome,
                            activeThumbColor: isExpense
                                ? AppColors.pastelCoral
                                : AppColors.pastelMint,
                            onChanged: (v) {
                              if (v && isReimbursement) {
                                final paid =
                                    (linkedReimbursement?['paidAmount'] as num?)
                                        ?.toDouble() ??
                                    0;
                                if (paid > 0) {
                                  ScaffoldMessenger.of(ctx).showSnackBar(
                                    const SnackBar(
                                      content: Text(
                                        'Este reembolso ya tiene pagos registrados y no se puede convertir en gasto del hogar.',
                                      ),
                                    ),
                                  );
                                  return;
                                }
                              }
                              setM(() {
                                if (v && isReimbursement) {
                                  isReimbursement = false;
                                }
                                isHome = v;
                                if (!v) isHouseholdShared = false;
                              });
                            },
                          ),
                        if (showAdvancedOptions &&
                            !transferMode &&
                            isHome &&
                            isExpense)
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text(
                              'Dividir este gasto entre miembros',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            subtitle: const Text(
                              'Si lo asumes tú, déjalo apagado. Si fue común, inclúyelo en el balance del hogar.',
                              style: TextStyle(fontSize: 12),
                            ),
                            value: isHouseholdShared,
                            activeThumbColor: AppColors.pastelLavender,
                            onChanged: (value) =>
                                setM(() => isHouseholdShared = value),
                          ),
                        if (showAdvancedOptions &&
                            !transferMode &&
                            isExpense) ...[
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text(
                              '💸 Alguien me debe (reembolso)',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            subtitle: const Text(
                              'Registra por separado quién te devolverá este gasto.',
                              style: TextStyle(fontSize: 12),
                            ),
                            value: isReimbursement,
                            activeThumbColor: AppColors.pastelMint,
                            onChanged: (value) {
                              if (!value) {
                                final paid =
                                    (linkedReimbursement?['paidAmount'] as num?)
                                        ?.toDouble() ??
                                    0;
                                if (paid > 0) {
                                  ScaffoldMessenger.of(ctx).showSnackBar(
                                    const SnackBar(
                                      content: Text(
                                        'Este reembolso ya tiene pagos registrados y no se puede quitar.',
                                      ),
                                    ),
                                  );
                                  return;
                                }
                              }
                              if (value) prefillReimbursementAmount();
                              setM(() {
                                isReimbursement = value;
                                if (value) {
                                  isHome = false;
                                  isHouseholdShared = false;
                                }
                              });
                            },
                          ),
                          if (isReimbursement) ...[
                            Padding(
                              padding: const EdgeInsets.only(left: 12),
                              child: Column(
                                children: [
                                  TextField(
                                    controller: reimbursementPersonCtrl,
                                    decoration: const InputDecoration(
                                      labelText: '¿Quién te debe?',
                                      prefixIcon: Icon(Icons.person_outline),
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  TextField(
                                    controller: reimbursementAmountCtrl,
                                    onChanged: (_) =>
                                        isReimbursementAmountManuallyEdited =
                                            true,
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                          decimal: true,
                                        ),
                                    decoration: InputDecoration(
                                      labelText:
                                          'Monto a devolver ($accountCurrency)',
                                      helperText:
                                          'Se completa con el total del gasto; puedes modificarlo.',
                                      prefixIcon: const Icon(
                                        Icons.payments_outlined,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ],
                        if (showAdvancedOptions && !transferMode && isHome) ...[
                          const SizedBox(height: 8),
                          DropdownButtonFormField<String>(
                            value: selectedMemberId,
                            decoration: const InputDecoration(
                              labelText: '¿Quién realizó este movimiento?',
                              prefixIcon: Icon(Icons.person_outline),
                            ),
                            items: members
                                .where(
                                  (member) => member['id'] == activeMemberId,
                                )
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
                          if (isExpense && isHouseholdShared) ...[
                            const SizedBox(height: 14),
                            const Text(
                              '¿Quiénes participan en este gasto?',
                              style: TextStyle(fontWeight: FontWeight.bold),
                            ),
                            const SizedBox(height: 4),
                            const Text(
                              'Solo estas personas asumirán una parte del gasto.',
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.grey,
                              ),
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
                                setM(
                                  () =>
                                      customSplit = selection.first == 'CUSTOM',
                                );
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
                                        initialValue:
                                            customShareAmounts[member['id']
                                                as String],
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
                                            customShareAmounts[member['id']
                                                    as String] =
                                                value,
                                      ),
                                    ),
                                  ),
                          ],
                        ],

                        if (showAdvancedOptions &&
                            !transferMode &&
                            isExpense) ...[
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
                          height: 48,
                          child: ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: isExpense
                                  ? AppColors.pastelSage
                                  : AppColors.pastelMint,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            onPressed: () async {
                              final a = double.tryParse(
                                amtCtrl.text.replaceAll(',', '.'),
                              );
                              if (a == null || a <= 0) {
                                ScaffoldMessenger.of(ctx).showSnackBar(
                                  const SnackBar(
                                    content: Text('Ingresa un monto válido.'),
                                  ),
                                );
                                return;
                              }
                              final alreadyReceived =
                                  (linkedReimbursement?['paidAmount'] as num?)
                                      ?.toDouble() ??
                                  0;
                              if (alreadyReceived > 0 &&
                                  (!isExpense || !isReimbursement)) {
                                ScaffoldMessenger.of(ctx).showSnackBar(
                                  const SnackBar(
                                    content: Text(
                                      'Este reembolso ya tiene pagos registrados y debe mantenerse vinculado al gasto.',
                                    ),
                                  ),
                                );
                                return;
                              }
                              {
                                final totalInstallments =
                                    int.tryParse(installmentTotalCtrl.text) ??
                                    1;
                                final paidInstallments =
                                    int.tryParse(installmentPaidCtrl.text) ?? 0;
                                final installmentAmount =
                                    double.tryParse(
                                      installmentAmountCtrl.text.replaceAll(
                                        ',',
                                        '.',
                                      ),
                                    ) ??
                                    (a / totalInstallments);
                                if (isInstallmentPurchase &&
                                    (totalInstallments < 2 ||
                                        paidInstallments < 0 ||
                                        paidInstallments > totalInstallments ||
                                        installmentAmount <= 0)) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text(
                                        'Revisa las cuotas totales, las ya pagadas y el monto de cuota.',
                                      ),
                                    ),
                                  );
                                  return;
                                }
                                List<Map<String, dynamic>>? householdShares;
                                if (isHome && isExpense && isHouseholdShared) {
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
                                      if (!selectedShareMemberIds.contains(
                                        id,
                                      )) {
                                        continue;
                                      }
                                      final share =
                                          double.tryParse(
                                            customShareAmounts[id] ?? '',
                                          ) ??
                                          -1;
                                      if (share < 0) {
                                        ScaffoldMessenger.of(
                                          context,
                                        ).showSnackBar(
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
                                      ScaffoldMessenger.of(
                                        context,
                                      ).showSnackBar(
                                        SnackBar(
                                          content: Text(
                                            'Los montos acordados deben sumar ${_format(a)}.',
                                          ),
                                        ),
                                      );
                                      return;
                                    }
                                  } else {
                                    final share =
                                        a / selectedShareMemberIds.length;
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
                                final accountCurrency =
                                    account['currency'] as String? ?? 'PEN';
                                if (isHome &&
                                    isExpense &&
                                    isHouseholdShared &&
                                    accountCurrency != 'PEN') {
                                  ScaffoldMessenger.of(ctx).showSnackBar(
                                    const SnackBar(
                                      content: Text(
                                        'Los gastos divididos se consolidan en soles. Para incluir este gasto en la división, usa una cuenta en PEN o desactiva “Dividir este gasto entre miembros”.',
                                      ),
                                    ),
                                  );
                                  return;
                                }
                                var accountAmount = a;
                                double? transactionExchangeRate;
                                var savedRateSource = 'SAME_CURRENCY';
                                String? savedRateProvider;
                                String? savedRateDate;
                                if (selectedCurrency != accountCurrency) {
                                  final supportsMultiple =
                                      account['multiCurrency'] == 1 ||
                                      account['multiCurrency'] == true;
                                  if (!supportsMultiple) {
                                    ScaffoldMessenger.of(ctx).showSnackBar(
                                      const SnackBar(
                                        content: Text(
                                          'Esta cuenta solo admite su moneda configurada.',
                                        ),
                                      ),
                                    );
                                    return;
                                  }
                                  if (exchangeRateSource == 'DAILY' &&
                                      ((selectedCurrency == 'USD' &&
                                              accountCurrency == 'PEN') ||
                                          (selectedCurrency == 'PEN' &&
                                              accountCurrency == 'USD'))) {
                                    final rateForSelectedDate =
                                        dailyUsdToPen != null &&
                                            dailyRateDate != null &&
                                            isSameDay(
                                              dailyRateDate!,
                                              selectedDate,
                                            )
                                        ? dailyUsdToPen
                                        : await loadDailyRate(selectedDate);
                                    if (rateForSelectedDate == null ||
                                        !ctx.mounted) {
                                      return;
                                    }
                                    accountAmount = ExchangeRateService.convert(
                                      amount: a,
                                      from: selectedCurrency,
                                      to: accountCurrency,
                                      usdToPen: rateForSelectedDate,
                                    );
                                    transactionExchangeRate = accountAmount / a;
                                    savedRateSource = 'DAILY';
                                    savedRateProvider = dailyRateProvider;
                                    savedRateDate = dailyRateEffectiveDate
                                        ?.toIso8601String()
                                        .split('T')
                                        .first;
                                  } else {
                                    final manualRate = double.tryParse(
                                      exchangeRateCtrl.text.replaceAll(
                                        ',',
                                        '.',
                                      ),
                                    );
                                    if (manualRate == null ||
                                        !manualRate.isFinite ||
                                        manualRate <= 0) {
                                      ScaffoldMessenger.of(ctx).showSnackBar(
                                        const SnackBar(
                                          content: Text(
                                            'Ingresa un tipo de cambio válido para convertir el movimiento.',
                                          ),
                                        ),
                                      );
                                      return;
                                    }
                                    transactionExchangeRate = manualRate;
                                    accountAmount = a * manualRate;
                                    savedRateSource = 'MANUAL';
                                  }
                                }
                                if (isExpense && !isCreditCard()) {
                                  var projectedBalance =
                                      (account['balance'] as num? ?? 0)
                                          .toDouble();
                                  if (isEditing) {
                                    final oldAccountId =
                                        prefilledData!['accountId'] as int?;
                                    final oldAmount =
                                        (prefilledData['accountAmount']
                                                    as num? ??
                                                prefilledData['amount'] as num?)
                                            ?.toDouble() ??
                                        0;
                                    if (oldAccountId == selectedAcc) {
                                      projectedBalance +=
                                          prefilledData['type'] == 'INCOME'
                                          ? -oldAmount
                                          : oldAmount;
                                    }
                                  }
                                  if (projectedBalance - accountAmount <
                                      -0.005) {
                                    ScaffoldMessenger.of(ctx).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          'Saldo insuficiente. La cuenta tiene ${_format(projectedBalance, accountCurrency)} y el gasto requiere ${_format(accountAmount, accountCurrency)}.',
                                        ),
                                      ),
                                    );
                                    return;
                                  }
                                }
                                final accountInstallmentAmount =
                                    installmentAmount * (accountAmount / a);
                                if (householdShares != null) {
                                  final accountCurrencyFactor =
                                      accountAmount / a;
                                  householdShares = householdShares
                                      .map(
                                        (share) => {
                                          ...share,
                                          'amount':
                                              (share['amount'] as num) *
                                              accountCurrencyFactor,
                                        },
                                      )
                                      .toList();
                                }
                                String? reimbursementPerson;
                                double? reimbursementAmount;
                                if (isReimbursement && isExpense) {
                                  reimbursementPerson = reimbursementPersonCtrl
                                      .text
                                      .trim();
                                  final enteredAmount = reimbursementAmountCtrl
                                      .text
                                      .trim();
                                  reimbursementAmount = enteredAmount.isEmpty
                                      ? accountAmount
                                      : double.tryParse(
                                          enteredAmount.replaceAll(',', '.'),
                                        );
                                  if (reimbursementPerson.isEmpty ||
                                      reimbursementAmount == null ||
                                      !reimbursementAmount.isFinite ||
                                      reimbursementAmount <= 0 ||
                                      reimbursementAmount >
                                          accountAmount + 0.01 ||
                                      reimbursementAmount < alreadyReceived) {
                                    ScaffoldMessenger.of(ctx).showSnackBar(
                                      const SnackBar(
                                        content: Text(
                                          'Indica quién te debe y un monto válido, igual o mayor a lo ya recibido y no superior al gasto.',
                                        ),
                                      ),
                                    );
                                    return;
                                  }
                                  if (reimbursementAmount > accountAmount) {
                                    reimbursementAmount = accountAmount;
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
                                final planId =
                                    isInstallmentPurchase && !isEditing
                                    ? 'cc-${DateTime.now().microsecondsSinceEpoch}'
                                    : null;
                                final installmentTea =
                                    (account['installmentTea'] as num? ?? 0)
                                        .toDouble();
                                final historicalInterestAmounts = <double>[];
                                var principalAfterHistoricalPayments = a;
                                if (isInstallmentPurchase) {
                                  for (var i = 0; i < paidInstallments; i++) {
                                    final interest =
                                        CardInstallmentCalculator.installmentInterest(
                                          principal:
                                              principalAfterHistoricalPayments,
                                          annualTeaPercent: installmentTea,
                                        );
                                    historicalInterestAmounts.add(interest);
                                    principalAfterHistoricalPayments =
                                        (principalAfterHistoricalPayments +
                                                interest -
                                                installmentAmount)
                                            .clamp(0, double.infinity)
                                            .toDouble();
                                    principalAfterHistoricalPayments =
                                        (principalAfterHistoricalPayments * 100)
                                            .roundToDouble() /
                                        100;
                                  }
                                }
                                final purchaseDate = selectedDate
                                    .toIso8601String();
                                if (selectedMethod ==
                                    'Transferencia entre mis cuentas') {
                                  if (selectedType != 'EXPENSE' ||
                                      transferAccountId == null ||
                                      transferAccountId == selectedAcc) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text(
                                          'Selecciona una cuenta de destino distinta.',
                                        ),
                                      ),
                                    );
                                    return;
                                  }
                                  final destinationAccount = accounts
                                      .firstWhere(
                                        (item) =>
                                            item['id'] == transferAccountId,
                                      );
                                  final destinationCurrency =
                                      destinationAccount['currency']
                                          as String? ??
                                      'PEN';
                                  final sourceBalance =
                                      (account['balance'] as num? ?? 0)
                                          .toDouble();
                                  final sourceType =
                                      (account['type'] as String? ?? '')
                                          .toLowerCase();
                                  final sourceName =
                                      (account['name'] as String? ?? '')
                                          .toLowerCase();
                                  final isSourceCredit =
                                      sourceType.contains('crédito') ||
                                      sourceType.contains('credito') ||
                                      sourceType.contains('credit') ||
                                      sourceName.contains('tarjeta');
                                  if (!isSourceCredit &&
                                      sourceBalance - accountAmount < -0.005) {
                                    ScaffoldMessenger.of(ctx).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          'Saldo insuficiente para realizar esta transferencia.',
                                        ),
                                      ),
                                    );
                                    return;
                                  }
                                  final sourceSupportsCurrency =
                                      ExchangeRateService.accountSupportsCurrency(
                                        accountCurrency: accountCurrency,
                                        transactionCurrency: selectedCurrency,
                                        multiCurrency:
                                            account['multiCurrency'] == 1 ||
                                            account['multiCurrency'] == true,
                                      );
                                  final destinationSupportsCurrency =
                                      ExchangeRateService.accountSupportsCurrency(
                                        accountCurrency: destinationCurrency,
                                        transactionCurrency: selectedCurrency,
                                        multiCurrency:
                                            destinationAccount['multiCurrency'] ==
                                                1 ||
                                            destinationAccount['multiCurrency'] ==
                                                true,
                                      );
                                  final destinationSupportsConversion =
                                      ExchangeRateService.supportsConversion(
                                        from: selectedCurrency,
                                        to: destinationCurrency,
                                      );
                                  if (!sourceSupportsCurrency ||
                                      (!destinationSupportsCurrency &&
                                          !destinationSupportsConversion)) {
                                    ScaffoldMessenger.of(ctx).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          'La transferencia entre $selectedCurrency y $destinationCurrency no admite conversión.',
                                        ),
                                      ),
                                    );
                                    return;
                                  }
                                  var transferUsdToPen = dailyUsdToPen;
                                  if (showsExchangeRate) {
                                    if (exchangeRateSource == 'DAILY') {
                                      if (transferUsdToPen == null ||
                                          dailyRateDate == null ||
                                          !isSameDay(
                                            dailyRateDate!,
                                            selectedDate,
                                          )) {
                                        transferUsdToPen = await loadDailyRate(
                                          selectedDate,
                                        );
                                      }
                                      if (transferUsdToPen == null ||
                                          !ctx.mounted) {
                                        return;
                                      }
                                    } else {
                                      final manualRate = double.tryParse(
                                        exchangeRateCtrl.text.replaceAll(
                                          ',',
                                          '.',
                                        ),
                                      );
                                      if (manualRate == null ||
                                          !manualRate.isFinite ||
                                          manualRate <= 0) {
                                        ScaffoldMessenger.of(ctx).showSnackBar(
                                          const SnackBar(
                                            content: Text(
                                              'Ingresa un tipo de cambio válido para la transferencia.',
                                            ),
                                          ),
                                        );
                                        return;
                                      }
                                      transferUsdToPen =
                                          selectedCurrency == 'USD' &&
                                              conversionAccountCurrency == 'PEN'
                                          ? manualRate
                                          : selectedCurrency == 'PEN' &&
                                                conversionAccountCurrency ==
                                                    'USD'
                                          ? 1 / manualRate
                                          : null;
                                    }
                                  }
                                  double getTransferAccountAmount(
                                    String targetCurrency,
                                  ) {
                                    if (targetCurrency == selectedCurrency) {
                                      return a;
                                    }
                                    final rate = transferUsdToPen;
                                    if (rate == null ||
                                        !rate.isFinite ||
                                        rate <= 0) {
                                      throw StateError(
                                        'No se pudo determinar el tipo de cambio de la transferencia.',
                                      );
                                    }
                                    final convertedAmount =
                                        ExchangeRateService.convert(
                                          amount: a,
                                          from: selectedCurrency,
                                          to: targetCurrency,
                                          usdToPen: rate,
                                        );
                                    return double.parse(
                                      convertedAmount.toStringAsFixed(2),
                                    );
                                  }

                                  final sourceAccountAmount = double.parse(
                                    accountAmount.toStringAsFixed(2),
                                  );
                                  final destinationAccountAmount =
                                      getTransferAccountAmount(
                                        destinationCurrency,
                                      );
                                  final transferId =
                                      await LocalDbService.insertLocalTransfer(
                                        fromAccountId: selectedAcc,
                                        toAccountId: transferAccountId!,
                                        amount: a,
                                        fromAccountAmount: sourceAccountAmount,
                                        toAccountAmount:
                                            destinationAccountAmount,
                                        date: purchaseDate,
                                        description: descCtrl.text.isEmpty
                                            ? 'Transferencia entre mis cuentas'
                                            : descCtrl.text,
                                        householdId: profile['id'] as String,
                                        memberId: selectedMemberId,
                                        paidBy: member['name'] as String,
                                        currency: selectedCurrency,
                                        exchangeRateSource:
                                            savedRateSource == 'SAME_CURRENCY'
                                            ? exchangeRateSource
                                            : savedRateSource,
                                        exchangeRateProvider: dailyRateProvider,
                                        exchangeRateDate: dailyRateEffectiveDate
                                            ?.toIso8601String()
                                            .split('T')
                                            .first,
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
                                if (isEditing) {
                                  await LocalDbService.updateLocalTransaction(
                                    id: prefilledData!['id'] as int,
                                    accountId: selectedAcc,
                                    accountName: account['name'] as String,
                                    categoryId: selectedCat,
                                    categoryName:
                                        category?['name'] as String? ??
                                        'General',
                                    type: selectedType,
                                    date: purchaseDate,
                                    description: descCtrl.text,
                                    isHouseholdExpense: isHome,
                                    isHouseholdShared: isHouseholdShared,
                                    householdId: profile['id'] as String,
                                    memberId: selectedMemberId,
                                    paidBy: member['name'] as String,
                                    currency: selectedCurrency,
                                    accountAmount: accountAmount,
                                    exchangeRate: transactionExchangeRate,
                                    exchangeRateSource: savedRateSource,
                                    exchangeRateProvider: savedRateProvider,
                                    exchangeRateDate: savedRateDate,
                                    householdShares: householdShares,
                                    reimbursementPerson: reimbursementPerson,
                                    reimbursementAmount: reimbursementAmount,
                                    reimbursementCurrency: accountCurrency,
                                    items: isExpense && items.isNotEmpty
                                        ? items
                                        : null,
                                    storeName: storeCtrl.text.isNotEmpty
                                        ? storeCtrl.text
                                        : null,
                                    locationAddress: addressCtrl.text.isNotEmpty
                                        ? addressCtrl.text
                                        : null,
                                    latitude:
                                        selectedLocation?.latitude ??
                                        (prefilledData['latitude'] as num?)
                                            ?.toDouble(),
                                    longitude:
                                        selectedLocation?.longitude ??
                                        (prefilledData['longitude'] as num?)
                                            ?.toDouble(),
                                    transactionMethod: selectedMethod,
                                    subscriptionId: subscriptionId,
                                    subscriptionDueDate: subscriptionDueDate,
                                  );
                                  Navigator.pop(ctx);
                                  await loadLocalData();
                                  return;
                                }
                                final transactionId =
                                    await LocalDbService.insertLocalTransaction(
                                      accountId: selectedAcc,
                                      categoryId: selectedCat,
                                      accountName: account['name'] as String,
                                      categoryName:
                                          category?['name'] as String? ??
                                          'General',
                                      amount: a,
                                      type: selectedType,
                                      date: purchaseDate,
                                      description: descCtrl.text,
                                      isHouseholdExpense: isHome,
                                      isHouseholdShared: isHouseholdShared,
                                      householdId: profile['id'] as String,
                                      memberId: selectedMemberId,
                                      paidBy: member['name'] as String,
                                      storeName: storeCtrl.text.isNotEmpty
                                          ? storeCtrl.text
                                          : null,
                                      locationAddress:
                                          addressCtrl.text.isNotEmpty
                                          ? addressCtrl.text
                                          : null,
                                      latitude: selectedLocation?.latitude,
                                      longitude: selectedLocation?.longitude,
                                      currency: selectedCurrency,
                                      items: (isExpense && items.isNotEmpty)
                                          ? items
                                          : null,
                                      householdShares: householdShares,
                                      reimbursementPerson: reimbursementPerson,
                                      reimbursementAmount: reimbursementAmount,
                                      reimbursementCurrency: accountCurrency,
                                      accountAmount: accountAmount,
                                      exchangeRate: transactionExchangeRate,
                                      exchangeRateSource: savedRateSource,
                                      exchangeRateProvider: savedRateProvider,
                                      exchangeRateDate: savedRateDate,
                                      subscriptionId: subscriptionId,
                                      subscriptionDueDate: subscriptionDueDate,
                                      installmentPlanId: planId,
                                      installmentTotal: isInstallmentPurchase
                                          ? totalInstallments
                                          : null,
                                      installmentPaid: isInstallmentPurchase
                                          ? paidInstallments
                                          : 0,
                                      installmentAmount: isInstallmentPurchase
                                          ? accountInstallmentAmount
                                          : null,
                                      installmentOriginalAmount:
                                          isInstallmentPurchase
                                          ? installmentAmount
                                          : null,
                                      installmentCurrency: isInstallmentPurchase
                                          ? selectedCurrency
                                          : null,
                                      installmentStartDate:
                                          isInstallmentPurchase
                                          ? purchaseDate
                                          : null,
                                      installmentTea: isInstallmentPurchase
                                          ? installmentTea
                                          : null,
                                      installmentPrincipalRemaining:
                                          isInstallmentPurchase
                                          ? principalAfterHistoricalPayments
                                          : null,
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
                                if (isInstallmentPurchase &&
                                    paidInstallments > 0) {
                                  for (var i = 1; i <= paidInstallments; i++) {
                                    final historicalInterest =
                                        historicalInterestAmounts[i - 1];
                                    if (historicalInterest > 0.005) {
                                      await LocalDbService.insertLocalTransaction(
                                        accountId: selectedAcc,
                                        categoryId: null,
                                        accountName: account['name'] as String,
                                        categoryName:
                                            'Intereses de compra en cuotas',
                                        amount: historicalInterest,
                                        type: 'EXPENSE',
                                        date: purchaseDate,
                                        description:
                                            'Interés histórico cuota $i/$totalInstallments • ${descCtrl.text}',
                                        isHouseholdExpense: false,
                                        householdId: profile['id'] as String,
                                        memberId: selectedMemberId,
                                        paidBy: member['name'] as String,
                                        currency: selectedCurrency,
                                        accountAmount:
                                            historicalInterest *
                                            (accountInstallmentAmount /
                                                installmentAmount),
                                        exchangeRate: transactionExchangeRate,
                                        exchangeRateSource: savedRateSource,
                                        exchangeRateProvider: savedRateProvider,
                                        exchangeRateDate: savedRateDate,
                                        installmentPlanId: planId,
                                      );
                                    }
                                    await LocalDbService.insertLocalTransaction(
                                      accountId: selectedAcc,
                                      categoryId: null,
                                      accountName: account['name'] as String,
                                      categoryName: 'Pago de tarjeta',
                                      amount: installmentAmount,
                                      type: 'INCOME',
                                      date: purchaseDate,
                                      description:
                                          'Abono histórico cuota $i/$totalInstallments • ${descCtrl.text}',
                                      isHouseholdExpense: false,
                                      householdId: profile['id'] as String,
                                      memberId: selectedMemberId,
                                      paidBy: member['name'] as String,
                                      currency: selectedCurrency,
                                      accountAmount: accountInstallmentAmount,
                                      exchangeRate: transactionExchangeRate,
                                      exchangeRateSource: savedRateSource,
                                      exchangeRateProvider: savedRateProvider,
                                      exchangeRateDate: savedRateDate,
                                      installmentPlanId: planId,
                                      transactionMethod: 'Pago de tarjeta',
                                    );
                                  }
                                }
                                Navigator.pop(ctx);
                                await loadLocalData();
                              }
                            },
                            child: const Text(
                              'Guardar',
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
    final hasTransactions =
        isEditing &&
        allTransactions.any(
          (transaction) => transaction['accountId'] == accountToEdit['id'],
        );
    final currencyLocked =
        isEditing &&
        (hasTransactions || (accountToEdit['balance'] as num? ?? 0) != 0);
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
    var multiCurrency =
        isEditing &&
        (accountToEdit['multiCurrency'] == 1 ||
            accountToEdit['multiCurrency'] == true);
    var availableForUse =
        !isEditing ||
        accountToEdit['availableForUse'] == 1 ||
        accountToEdit['availableForUse'] == true;
    var isPreferredForTransactions = isEditing
        ? accountToEdit['isPreferredForTransactions'] == 1 ||
              accountToEdit['isPreferredForTransactions'] == true
        : !accounts.any(
            (account) =>
                account['isPreferredForTransactions'] == 1 ||
                account['isPreferredForTransactions'] == true,
          );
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
    final installmentTeaCtrl = TextEditingController(
      text: isEditing ? '${accountToEdit['installmentTea'] ?? 0}' : '0',
    );
    final minimumPaymentPercentageCtrl = TextEditingController(
      text: isEditing
          ? '${accountToEdit['minimumPaymentPercentage'] ?? 0}'
          : '10',
    );

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Align(
        alignment: Alignment.bottomCenter,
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
                builder: (ctx, setM) => ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.of(ctx).size.height * 0.9,
                  ),
                  child: SingleChildScrollView(
                    child: Column(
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
                                )['name']
                                as String)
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
                                    prefixIcon: Icon(
                                      Icons.event_repeat_outlined,
                                    ),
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
                            controller: installmentTeaCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'TEA de financiamiento (%)',
                              hintText: '0 para cuotas sin intereses',
                              helperText:
                                  'Se usa para estimar la cuota fija; puedes cambiar el monto al registrar la compra.',
                              prefixIcon: Icon(Icons.percent_outlined),
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            controller: minimumPaymentPercentageCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Porcentaje mínimo estimado',
                              hintText: 'Ej. 10',
                              helperText:
                                  'Solo se usa como estimación si no cargas el pago mínimo real del estado de cuenta.',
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
                          onChanged: currencyLocked
                              ? null
                              : (v) => setM(() => selectedCurrency = v!),
                        ),
                        if (currencyLocked)
                          const Padding(
                            padding: EdgeInsets.only(top: 4),
                            child: Text(
                              'La moneda no se puede cambiar cuando la cuenta ya tiene saldo o movimientos; así se conservan los saldos históricos.',
                              style: TextStyle(
                                fontSize: 11,
                                color: Colors.grey,
                              ),
                            ),
                          ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text(
                            'Cuenta preferida para movimientos',
                          ),
                          subtitle: const Text(
                            'Se seleccionará automáticamente al registrar gastos e ingresos.',
                          ),
                          value: isPreferredForTransactions,
                          activeThumbColor: AppColors.pastelSage,
                          onChanged: (value) =>
                              setM(() => isPreferredForTransactions = value),
                        ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Permitir más de una moneda'),
                          subtitle: const Text(
                            'Los movimientos pueden registrarse en otra moneda y se convertirán al saldo de esta cuenta.',
                          ),
                          value: multiCurrency,
                          onChanged: (value) =>
                              setM(() => multiCurrency = value),
                        ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Dinero disponible para usar'),
                          subtitle: const Text(
                            'Desactívalo para ahorros que quieres mantener separados del dinero de uso diario.',
                          ),
                          value: availableForUse,
                          onChanged: (value) =>
                              setM(() => availableForUse = value),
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
                              final isCreditAccount = typeName
                                  .toLowerCase()
                                  .contains('crédito');
                              final statementDay = int.tryParse(
                                statementDayCtrl.text,
                              );
                              final paymentDueDay = int.tryParse(
                                paymentDueDayCtrl.text,
                              );
                              final installmentTeaText = installmentTeaCtrl.text
                                  .trim()
                                  .replaceAll(',', '.');
                              final installmentTea = installmentTeaText.isEmpty
                                  ? 0.0
                                  : double.tryParse(installmentTeaText);
                              final minimumPaymentPercentage =
                                  double.tryParse(
                                    minimumPaymentPercentageCtrl.text
                                        .replaceAll(',', '.'),
                                  ) ??
                                  0;
                              if (minimumPaymentPercentage < 0 ||
                                  minimumPaymentPercentage > 100) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text(
                                      'El porcentaje mínimo debe estar entre 0 y 100.',
                                    ),
                                  ),
                                );
                                return;
                              }
                              if (isCreditAccount &&
                                  (installmentTea == null ||
                                      !installmentTea.isFinite ||
                                      installmentTea < 0)) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text(
                                      'Ingresa una TEA válida mayor o igual a 0.',
                                    ),
                                  ),
                                );
                                return;
                              }
                              if (isCreditAccount &&
                                  ((statementDay != null &&
                                          (statementDay < 1 ||
                                              statementDay > 31)) ||
                                      (paymentDueDay != null &&
                                          (paymentDueDay < 1 ||
                                              paymentDueDay > 31)))) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text(
                                      'Los días de corte y pago deben estar entre 1 y 31.',
                                    ),
                                  ),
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
                                  allowHouseholdPayments:
                                      allowHouseholdPayments,
                                  multiCurrency: multiCurrency,
                                  availableForUse: availableForUse,
                                  statementDay: statementDay,
                                  paymentDueDay: paymentDueDay,
                                  installmentTea: installmentTea ?? 0,
                                  minimumPaymentPercentage:
                                      minimumPaymentPercentage,
                                  isPreferredForTransactions:
                                      isPreferredForTransactions,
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
                                  allowHouseholdPayments:
                                      allowHouseholdPayments,
                                  multiCurrency: multiCurrency,
                                  availableForUse: availableForUse,
                                  statementDay: statementDay,
                                  paymentDueDay: paymentDueDay,
                                  installmentTea: installmentTea ?? 0,
                                  minimumPaymentPercentage:
                                      minimumPaymentPercentage,
                                  isPreferredForTransactions:
                                      isPreferredForTransactions,
                                );
                              }
                              Navigator.pop(ctx);
                              loadLocalData();
                            },
                            child: Text(
                              isEditing ? 'Actualizar Cuenta' : 'Crear Cuenta',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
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
      ),
    );
  }

  // 3. DIÁLOGO CREAR BIEN / PATRIMONIO
  void _showAssetLocationsDialog() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(sheetContext).size.height * 0.75,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Ubicaciones del hogar',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Casa, departamento u otras viviendas donde están tus bienes.',
                    style: TextStyle(
                      color: Theme.of(
                        sheetContext,
                      ).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton.tonalIcon(
                      onPressed: () async {
                        await _editAssetLocation();
                        if (!sheetContext.mounted) return;
                        setSheetState(() {});
                      },
                      icon: const Icon(Icons.add),
                      label: const Text('Agregar ubicación'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      children: assetLocations.map((rawLocation) {
                        final location = Map<String, dynamic>.from(
                          rawLocation as Map,
                        );
                        final id = location['id'] as int;
                        final count = assets
                            .where((asset) => asset['locationId'] == id)
                            .length;
                        return ListTile(
                          leading: Icon(
                            location['type'] == 'OTHER'
                                ? Icons.house_siding_outlined
                                : Icons.home_outlined,
                          ),
                          title: Text(location['name'] as String),
                          subtitle: Text(
                            '${location['type'] == 'OTHER' ? 'Otra vivienda' : 'Residencia'} · $count ${count == 1 ? 'bien' : 'bienes'}',
                          ),
                          trailing: Wrap(
                            children: [
                              IconButton(
                                tooltip: 'Editar ubicación',
                                onPressed: () async {
                                  await _editAssetLocation(location: location);
                                  if (!sheetContext.mounted) return;
                                  setSheetState(() {});
                                },
                                icon: const Icon(Icons.edit_outlined),
                              ),
                              IconButton(
                                tooltip: 'Gestionar ambientes',
                                onPressed: () async {
                                  await _showAssetRoomsDialog(location);
                                  if (!sheetContext.mounted) return;
                                  setSheetState(() {});
                                },
                                icon: const Icon(Icons.meeting_room_outlined),
                              ),
                              IconButton(
                                tooltip: 'Eliminar ubicación',
                                onPressed: () async {
                                  final confirmed = await showDialog<bool>(
                                    context: sheetContext,
                                    builder: (dialogContext) => AlertDialog(
                                      title: const Text('Eliminar ubicación'),
                                      content: Text(
                                        '¿Eliminar "${location['name']}"? Solo se puede eliminar si ningún bien ni movimiento la utiliza.',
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
                                          child: const Text('Eliminar'),
                                        ),
                                      ],
                                    ),
                                  );
                                  if (confirmed != true) return;
                                  final deleted =
                                      await LocalDbService.deleteLocalAssetLocation(
                                        id,
                                      );
                                  if (!sheetContext.mounted) return;
                                  if (!deleted) {
                                    ScaffoldMessenger.of(
                                      sheetContext,
                                    ).showSnackBar(
                                      const SnackBar(
                                        content: Text(
                                          'No se puede eliminar: todavía hay bienes o movimientos asociados.',
                                        ),
                                      ),
                                    );
                                    return;
                                  }
                                  await loadLocalData();
                                  if (!sheetContext.mounted) return;
                                  setSheetState(() {});
                                },
                                icon: const Icon(Icons.delete_outline),
                              ),
                            ],
                          ),
                        );
                      }).toList(),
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

  Future<void> _showAssetRoomsDialog(Map<String, dynamic> location) async {
    final locationId = location['id'] as int;
    final locationName = location['name'] as String;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) {
          final rooms = assetRooms
              .map((room) => Map<String, dynamic>.from(room as Map))
              .where((room) => room['locationId'] == locationId)
              .toList();
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(sheetContext).size.height * 0.75,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Ambientes de $locationName',
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Elige nombres existentes al asignar bienes o agrega tus propios ambientes.',
                      style: TextStyle(
                        color: Theme.of(
                          sheetContext,
                        ).colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Align(
                      alignment: Alignment.centerRight,
                      child: FilledButton.tonalIcon(
                        onPressed: () async {
                          await _editAssetRoom(locationId: locationId);
                          if (!sheetContext.mounted) return;
                          setSheetState(() {});
                        },
                        icon: const Icon(Icons.add),
                        label: const Text('Agregar ambiente'),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Flexible(
                      child: ListView(
                        shrinkWrap: true,
                        children: rooms.map((room) {
                          return ListTile(
                            leading: const Icon(Icons.meeting_room_outlined),
                            title: Text(room['name'] as String),
                            trailing: Wrap(
                              children: [
                                IconButton(
                                  tooltip: 'Editar ambiente',
                                  onPressed: () async {
                                    await _editAssetRoom(
                                      locationId: locationId,
                                      room: room,
                                    );
                                    if (!sheetContext.mounted) return;
                                    setSheetState(() {});
                                  },
                                  icon: const Icon(Icons.edit_outlined),
                                ),
                                IconButton(
                                  tooltip: 'Eliminar ambiente',
                                  onPressed: () async {
                                    final confirmed = await showDialog<bool>(
                                      context: sheetContext,
                                      builder: (dialogContext) => AlertDialog(
                                        title: const Text('Eliminar ambiente'),
                                        content: Text(
                                          '¿Eliminar "${room['name']}" de $locationName?',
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
                                            child: const Text('Eliminar'),
                                          ),
                                        ],
                                      ),
                                    );
                                    if (confirmed != true) return;
                                    final deleted =
                                        await LocalDbService.deleteLocalAssetRoom(
                                          id: room['id'] as int,
                                          locationId: locationId,
                                        );
                                    if (!sheetContext.mounted) return;
                                    if (!deleted) {
                                      ScaffoldMessenger.of(
                                        sheetContext,
                                      ).showSnackBar(
                                        const SnackBar(
                                          content: Text(
                                            'No se puede eliminar: hay bienes asignados a este ambiente.',
                                          ),
                                        ),
                                      );
                                      return;
                                    }
                                    await loadLocalData();
                                    if (!sheetContext.mounted) return;
                                    setSheetState(() {});
                                  },
                                  icon: const Icon(Icons.delete_outline),
                                ),
                              ],
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _editAssetRoom({
    required int locationId,
    Map<String, dynamic>? room,
  }) async {
    final nameCtrl = TextEditingController(
      text: room?['name'] as String? ?? '',
    );
    try {
      final saved = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(room == null ? 'Nuevo ambiente' : 'Editar ambiente'),
          content: SizedBox(
            width: 400,
            child: TextField(
              controller: nameCtrl,
              autofocus: true,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Nombre del ambiente',
                hintText: 'Ej. Dormitorio principal',
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () async {
                if (nameCtrl.text.trim().isEmpty) {
                  ScaffoldMessenger.of(dialogContext).showSnackBar(
                    const SnackBar(
                      content: Text('Escribe un nombre para el ambiente.'),
                    ),
                  );
                  return;
                }
                try {
                  await LocalDbService.saveLocalAssetRoom(
                    id: room?['id'] as int?,
                    locationId: locationId,
                    name: nameCtrl.text,
                  );
                  if (dialogContext.mounted) {
                    Navigator.pop(dialogContext, true);
                  }
                } catch (error) {
                  if (!dialogContext.mounted) return;
                  ScaffoldMessenger.of(dialogContext).showSnackBar(
                    SnackBar(
                      content: Text('No se pudo guardar el ambiente: $error'),
                    ),
                  );
                }
              },
              child: const Text('Guardar'),
            ),
          ],
        ),
      );
      if (saved == true && mounted) await loadLocalData();
    } finally {
      nameCtrl.dispose();
    }
  }

  Future<void> _editAssetLocation({Map<String, dynamic>? location}) async {
    final nameCtrl = TextEditingController(
      text: location?['name'] as String? ?? '',
    );
    var type = location?['type'] as String? ?? 'RESIDENCE';
    try {
      final saved = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (dialogContext, setDialogState) => AlertDialog(
            title: Text(
              location == null ? 'Nueva ubicación' : 'Editar ubicación',
            ),
            content: SizedBox(
              width: 400,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameCtrl,
                    autofocus: true,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: const InputDecoration(
                      labelText: 'Nombre',
                      hintText: 'Ej. Departamento, Casa de Ana',
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: type,
                    decoration: const InputDecoration(labelText: 'Tipo'),
                    items: const [
                      DropdownMenuItem(
                        value: 'RESIDENCE',
                        child: Text('Residencia'),
                      ),
                      DropdownMenuItem(
                        value: 'OTHER',
                        child: Text('Otra vivienda'),
                      ),
                    ],
                    onChanged: (value) {
                      if (value != null) setDialogState(() => type = value);
                    },
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                onPressed: () async {
                  if (nameCtrl.text.trim().isEmpty) {
                    ScaffoldMessenger.of(dialogContext).showSnackBar(
                      const SnackBar(
                        content: Text('Escribe un nombre para la ubicación.'),
                      ),
                    );
                    return;
                  }
                  try {
                    await LocalDbService.saveLocalAssetLocation(
                      id: location?['id'] as int?,
                      name: nameCtrl.text,
                      type: type,
                    );
                    if (dialogContext.mounted) {
                      Navigator.pop(dialogContext, true);
                    }
                  } catch (error) {
                    if (!dialogContext.mounted) return;
                    ScaffoldMessenger.of(dialogContext).showSnackBar(
                      SnackBar(
                        content: Text(
                          'No se pudo guardar la ubicación: $error',
                        ),
                      ),
                    );
                  }
                },
                child: const Text('Guardar'),
              ),
            ],
          ),
        ),
      );
      if (saved == true && mounted) await loadLocalData();
    } finally {
      nameCtrl.dispose();
    }
  }

  void _showAssetDialog({Map<String, dynamic>? assetToEdit}) {
    final isEditing = assetToEdit != null;
    final nameCtrl = TextEditingController(
      text: assetToEdit?['name'] as String? ?? '',
    );
    final purchasePriceCtrl = TextEditingController(
      text: assetToEdit?['purchasePrice']?.toString() ?? '',
    );
    final estimatedValueCtrl = TextEditingController(
      text: assetToEdit?['currentEstimatedValue']?.toString() ?? '',
    );
    var selectedRoomLocation = assetToEdit?['roomLocation'] as String?;
    final responsiblePersonCtrl = TextEditingController(
      text: assetToEdit?['responsiblePerson'] as String? ?? '',
    );
    final existingLocationId = assetToEdit?['locationId'] as int?;
    var selectedLocationId =
        assetLocations.any(
          (rawLocation) => (rawLocation as Map)['id'] == existingLocationId,
        )
        ? existingLocationId
        : assetLocations.isEmpty
        ? null
        : (assetLocations.first as Map)['id'] as int;
    var locationStatus =
        assetToEdit?['locationStatus'] as String? ?? 'AT_LOCATION';
    final originCtrl = TextEditingController(
      text: assetToEdit?['origin'] as String? ?? '',
    );
    final customCategoryCtrl = TextEditingController(
      text: assetToEdit?['customCategory'] as String? ?? '',
    );
    DateTime? purchaseDate = DateTime.tryParse(
      assetToEdit?['purchaseDate'] as String? ?? '',
    );
    DateTime? warrantyDate = DateTime.tryParse(
      assetToEdit?['warrantyExpirationDate'] as String? ?? '',
    );
    final purchaseDateCtrl = TextEditingController(
      text: purchaseDate == null
          ? ''
          : DateFormat('dd/MM/yyyy').format(purchaseDate),
    );
    final warrantyDateCtrl = TextEditingController(
      text: warrantyDate == null
          ? ''
          : DateFormat('dd/MM/yyyy').format(warrantyDate),
    );

    final availableCategories =
        <String>{
          for (final category in categories)
            if (category['type'] == 'ASSET') category['name'] as String,
          for (final rawAsset in assets)
            ..._assetCategories(Map<String, dynamic>.from(rawAsset as Map)),
        }.toList()..sort(
          (first, second) =>
              first.toLowerCase().compareTo(second.toLowerCase()),
        );
    String? defaultAssetCategory;
    for (final category in categories) {
      if (category['type'] == 'ASSET') {
        defaultAssetCategory = category['name'] as String;
        break;
      }
    }
    final customCategory = assetToEdit?['customCategory'] as String? ?? '';
    final selectedCategories = <String>{
      if (isEditing)
        ..._assetCategories(
          assetToEdit,
        ).where((category) => category != customCategory)
      else if (defaultAssetCategory != null)
        defaultAssetCategory
      else if (availableCategories.isNotEmpty)
        availableCategories.first,
    };
    bool isShared = isEditing
        ? assetToEdit['isShared'] == 1 || assetToEdit['isShared'] == true
        : initialData?['household'] != null;
    var currentValueEdited = isEditing;
    final pendingAttachments = <LocalAttachmentFile>[];

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Align(
        alignment: Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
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
                builder: (ctx, setM) => ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.of(ctx).size.height * 0.9,
                  ),
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isEditing ? 'Editar bien' : 'Nuevo bien',
                          style: const TextStyle(
                            fontSize: 21,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          isEditing
                              ? 'Actualiza los datos de este registro.'
                              : 'Registra el valor, la ubicación y otros detalles.',
                          style: TextStyle(
                            color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 18),
                        TextField(
                          controller: nameCtrl,
                          textCapitalization: TextCapitalization.sentences,
                          decoration: const InputDecoration(
                            labelText: 'Nombre del bien',
                            prefixIcon: Icon(Icons.inventory_2_outlined),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: purchasePriceCtrl,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                      decimal: true,
                                    ),
                                decoration: const InputDecoration(
                                  labelText: 'Precio de compra (S/)',
                                  prefixIcon: Icon(Icons.shopping_bag_outlined),
                                ),
                                onChanged: (value) {
                                  if (!currentValueEdited) {
                                    estimatedValueCtrl.text = value;
                                  }
                                },
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: TextField(
                                controller: estimatedValueCtrl,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                      decimal: true,
                                    ),
                                decoration: const InputDecoration(
                                  labelText: 'Valor actual (S/)',
                                  prefixIcon: Icon(Icons.trending_up),
                                ),
                                onChanged: (_) => currentValueEdited = true,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: purchaseDateCtrl,
                                readOnly: true,
                                onTap: () async {
                                  final selected = await showDatePicker(
                                    context: ctx,
                                    initialDate: purchaseDate ?? DateTime.now(),
                                    firstDate: DateTime(1900),
                                    lastDate: DateTime(2100),
                                  );
                                  if (selected == null) return;
                                  setM(() {
                                    purchaseDate = selected;
                                    purchaseDateCtrl.text = DateFormat(
                                      'dd/MM/yyyy',
                                    ).format(selected);
                                  });
                                },
                                decoration: InputDecoration(
                                  labelText: 'Fecha de compra',
                                  hintText: 'Opcional',
                                  prefixIcon: const Icon(
                                    Icons.calendar_month_outlined,
                                  ),
                                  suffixIcon: purchaseDate == null
                                      ? null
                                      : IconButton(
                                          tooltip: 'Quitar fecha',
                                          onPressed: () => setM(() {
                                            purchaseDate = null;
                                            purchaseDateCtrl.clear();
                                          }),
                                          icon: const Icon(Icons.close),
                                        ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: TextField(
                                controller: warrantyDateCtrl,
                                readOnly: true,
                                onTap: () async {
                                  final selected = await showDatePicker(
                                    context: ctx,
                                    initialDate: warrantyDate ?? DateTime.now(),
                                    firstDate: DateTime(1900),
                                    lastDate: DateTime(2100),
                                  );
                                  if (selected == null) return;
                                  setM(() {
                                    warrantyDate = selected;
                                    warrantyDateCtrl.text = DateFormat(
                                      'dd/MM/yyyy',
                                    ).format(selected);
                                  });
                                },
                                decoration: InputDecoration(
                                  labelText: 'Vence garantía',
                                  hintText: 'Opcional',
                                  prefixIcon: const Icon(
                                    Icons.verified_user_outlined,
                                  ),
                                  suffixIcon: warrantyDate == null
                                      ? null
                                      : IconButton(
                                          tooltip: 'Quitar garantía',
                                          onPressed: () => setM(() {
                                            warrantyDate = null;
                                            warrantyDateCtrl.clear();
                                          }),
                                          icon: const Icon(Icons.close),
                                        ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        DropdownButtonFormField<int>(
                          initialValue: selectedLocationId,
                          decoration: const InputDecoration(
                            labelText: 'Vivienda o ubicación',
                            prefixIcon: Icon(Icons.location_on_outlined),
                          ),
                          items: assetLocations.map((rawLocation) {
                            final location = Map<String, dynamic>.from(
                              rawLocation as Map,
                            );
                            return DropdownMenuItem<int>(
                              value: location['id'] as int,
                              child: Text(location['name'] as String),
                            );
                          }).toList(),
                          onChanged: (value) => setM(() {
                            if (value != selectedLocationId) {
                              selectedRoomLocation = null;
                            }
                            selectedLocationId = value;
                          }),
                        ),
                        const SizedBox(height: 12),
                        DropdownButtonFormField<String>(
                          initialValue: locationStatus,
                          decoration: const InputDecoration(
                            labelText: 'Situación del bien',
                            prefixIcon: Icon(Icons.inventory_2_outlined),
                          ),
                          items: const [
                            DropdownMenuItem(
                              value: 'AT_LOCATION',
                              child: Text('En esta ubicación'),
                            ),
                            DropdownMenuItem(
                              value: 'STORED',
                              child: Text('Guardado'),
                            ),
                            DropdownMenuItem(
                              value: 'IN_CUSTODY',
                              child: Text('Encargado a otra persona'),
                            ),
                            DropdownMenuItem(
                              value: 'IN_TRANSIT',
                              child: Text('En tránsito'),
                            ),
                          ],
                          onChanged: (value) {
                            if (value != null) {
                              setM(() => locationStatus = value);
                            }
                          },
                        ),
                        if (locationStatus == 'IN_CUSTODY') ...[
                          const SizedBox(height: 12),
                          TextField(
                            controller: responsiblePersonCtrl,
                            textCapitalization: TextCapitalization.words,
                            decoration: const InputDecoration(
                              labelText: 'Persona encargada',
                              hintText: 'Ej. Ana',
                              prefixIcon: Icon(Icons.person_outline),
                            ),
                          ),
                        ],
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                initialValue: selectedRoomLocation,
                                hint: const Text('Sin especificar'),
                                decoration: const InputDecoration(
                                  labelText: 'Ambiente o habitación',
                                  prefixIcon: Icon(Icons.room_outlined),
                                ),
                                items:
                                    _assetRoomNamesForLocation(
                                          selectedLocationId,
                                          preserve: selectedRoomLocation,
                                        )
                                        .map(
                                          (name) => DropdownMenuItem<String>(
                                            value: name,
                                            child: Text(name),
                                          ),
                                        )
                                        .toList(),
                                onChanged: (value) =>
                                    setM(() => selectedRoomLocation = value),
                              ),
                            ),
                            const SizedBox(width: 4),
                            IconButton(
                              tooltip: 'Gestionar ambientes',
                              onPressed: selectedLocationId == null
                                  ? null
                                  : () async {
                                      final location = _findAssetLocation(
                                        selectedLocationId,
                                      );
                                      if (location == null) return;
                                      await _showAssetRoomsDialog(location);
                                      if (!ctx.mounted) return;
                                      setM(() {});
                                    },
                              icon: const Icon(Icons.settings_outlined),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: originCtrl,
                          textCapitalization: TextCapitalization.sentences,
                          decoration: const InputDecoration(
                            labelText: 'Origen o tienda',
                            hintText: 'Opcional',
                            prefixIcon: Icon(Icons.storefront_outlined),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Row(
                          children: [
                            const Expanded(
                              child: Text(
                                'Categorías',
                                style: TextStyle(fontWeight: FontWeight.w700),
                              ),
                            ),
                            Text(
                              'Puedes elegir varias',
                              style: TextStyle(
                                color: Theme.of(
                                  ctx,
                                ).colorScheme.onSurfaceVariant,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 128),
                          child: SingleChildScrollView(
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              children: availableCategories.map((name) {
                                return FilterChip(
                                  label: Text(name),
                                  selected: selectedCategories.contains(name),
                                  onSelected: (selected) => setM(() {
                                    if (selected) {
                                      selectedCategories.add(name);
                                    } else {
                                      selectedCategories.remove(name);
                                    }
                                  }),
                                );
                              }).toList(),
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: customCategoryCtrl,
                          textCapitalization: TextCapitalization.sentences,
                          decoration: const InputDecoration(
                            labelText: 'Otra categoría',
                            hintText: 'Opcional',
                            prefixIcon: Icon(Icons.add_box_outlined),
                          ),
                        ),
                        if (initialData?['household'] != null || isShared)
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Bien compartido en el hogar'),
                            value: isShared,
                            activeColor: AppColors.pastelSage,
                            onChanged: (value) => setM(() => isShared = value),
                          ),
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                          onPressed: () async {
                            final selected =
                                await showModalBottomSheet<
                                  List<LocalAttachmentFile>
                                >(
                                  context: ctx,
                                  builder: (sheetContext) => SafeArea(
                                    child: Wrap(
                                      children: [
                                        ListTile(
                                          leading: const Icon(
                                            Icons.camera_alt_outlined,
                                          ),
                                          title: const Text('Tomar foto'),
                                          onTap: () async => Navigator.pop(
                                            sheetContext,
                                            await AttachmentService.takePhoto(),
                                          ),
                                        ),
                                        ListTile(
                                          leading: const Icon(
                                            Icons.upload_file_outlined,
                                          ),
                                          title: const Text(
                                            'Elegir foto o documento',
                                          ),
                                          onTap: () async => Navigator.pop(
                                            sheetContext,
                                            await AttachmentService.pickFiles(),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                            if (selected != null) {
                              setM(() => pendingAttachments.addAll(selected));
                            }
                          },
                          icon: const Icon(Icons.attach_file),
                          label: Text(
                            pendingAttachments.isEmpty
                                ? 'Adjuntar archivo'
                                : '${pendingAttachments.length} archivo(s) seleccionados',
                          ),
                        ),
                        const SizedBox(height: 16),
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                            onPressed: () async {
                              final name = nameCtrl.text.trim();
                              final purchasePrice = double.tryParse(
                                purchasePriceCtrl.text.trim().replaceAll(
                                  ',',
                                  '.',
                                ),
                              );
                              final currentValue = double.tryParse(
                                estimatedValueCtrl.text.trim().replaceAll(
                                  ',',
                                  '.',
                                ),
                              );
                              final custom = customCategoryCtrl.text.trim();
                              if (name.isEmpty ||
                                  purchasePrice == null ||
                                  currentValue == null ||
                                  purchasePrice < 0 ||
                                  currentValue < 0 ||
                                  (selectedCategories.isEmpty &&
                                      custom.isEmpty) ||
                                  (locationStatus == 'IN_CUSTODY' &&
                                      responsiblePersonCtrl.text
                                          .trim()
                                          .isEmpty)) {
                                ScaffoldMessenger.of(ctx).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      locationStatus == 'IN_CUSTODY' &&
                                              responsiblePersonCtrl.text
                                                  .trim()
                                                  .isEmpty
                                          ? 'Indica quién tiene encargado el bien.'
                                          : 'Completa el nombre, ambos valores y al menos una categoría.',
                                    ),
                                  ),
                                );
                                return;
                              }

                              final category = selectedCategories.isNotEmpty
                                  ? selectedCategories.first
                                  : custom;
                              try {
                                final assetId = isEditing
                                    ? assetToEdit['id'] as int
                                    : await LocalDbService.insertLocalAsset(
                                        name: name,
                                        category: category,
                                        purchasePrice: purchasePrice,
                                        currentEstimatedValue: currentValue,
                                        roomLocation: selectedRoomLocation,
                                        locationId: selectedLocationId,
                                        locationStatus: locationStatus,
                                        responsiblePerson:
                                            locationStatus == 'IN_CUSTODY'
                                            ? responsiblePersonCtrl.text
                                            : null,
                                        categories: selectedCategories.toList(),
                                        customCategory: custom,
                                        origin: originCtrl.text,
                                        purchaseDate: purchaseDate == null
                                            ? null
                                            : DateFormat(
                                                'yyyy-MM-dd',
                                              ).format(purchaseDate!),
                                        warrantyExpirationDate:
                                            warrantyDate == null
                                            ? null
                                            : DateFormat(
                                                'yyyy-MM-dd',
                                              ).format(warrantyDate!),
                                        isShared: isShared,
                                      );
                                if (isEditing) {
                                  await LocalDbService.updateLocalAsset(
                                    id: assetId,
                                    name: name,
                                    category: category,
                                    purchasePrice: purchasePrice,
                                    currentEstimatedValue: currentValue,
                                    categories: selectedCategories.toList(),
                                    customCategory: custom,
                                    roomLocation: selectedRoomLocation,
                                    locationId: selectedLocationId,
                                    locationStatus: locationStatus,
                                    responsiblePerson:
                                        locationStatus == 'IN_CUSTODY'
                                        ? responsiblePersonCtrl.text
                                        : null,
                                    origin: originCtrl.text,
                                    purchaseDate: purchaseDate == null
                                        ? null
                                        : DateFormat(
                                            'yyyy-MM-dd',
                                          ).format(purchaseDate!),
                                    warrantyExpirationDate: warrantyDate == null
                                        ? null
                                        : DateFormat(
                                            'yyyy-MM-dd',
                                          ).format(warrantyDate!),
                                    isShared: isShared,
                                  );
                                }
                                for (final file in pendingAttachments) {
                                  await LocalDbService.insertLocalAttachment(
                                    entityType: 'ASSET',
                                    entityId: assetId,
                                    filePath: file.filePath,
                                    fileName: file.fileName,
                                    mimeType: file.mimeType,
                                  );
                                }
                                if (!ctx.mounted) return;
                                Navigator.pop(ctx);
                                await loadLocalData();
                              } catch (error) {
                                if (!ctx.mounted) return;
                                ScaffoldMessenger.of(ctx).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      'No se pudo guardar el bien: $error',
                                    ),
                                  ),
                                );
                              }
                            },
                            icon: Icon(
                              isEditing ? Icons.save_outlined : Icons.add,
                            ),
                            label: Text(
                              isEditing ? 'Guardar cambios' : 'Agregar bien',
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
      ),
    );
  }

  Future<void> _importNotionAssetsCsv() async {
    try {
      final selected = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['csv'],
        withData: true,
      );
      if (selected == null) return;
      if (selected.files.isEmpty || selected.files.single.bytes == null) {
        throw const FormatException('No se pudo leer el archivo seleccionado.');
      }

      final csvContents = utf8.decode(selected.files.single.bytes!);
      final rows = NotionAssetCsvImportService.parse(csvContents);
      if (!mounted) return;

      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text('Importar ${rows.length} bienes'),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Precio se guardará como precio de compra y valor estimado actual. Se conservarán el origen y todas las categorías. La fecha de compra quedará vacía porque el CSV no la incluye.',
                ),
                const SizedBox(height: 12),
                ...rows
                    .take(4)
                    .map(
                      (row) => ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          row.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          row.categories.join(', '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: Text(
                          'S/ ${row.purchasePrice.toStringAsFixed(2)}',
                        ),
                      ),
                    ),
                if (rows.length > 4) Text('y ${rows.length - 4} bienes más...'),
                const SizedBox(height: 8),
                const Text(
                  'Si ya importaste este archivo, las filas idénticas se omitirán.',
                  style: TextStyle(fontSize: 12),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Importar'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;

      final result = await LocalDbService.importNotionAssets(rows);
      await loadLocalData();
      if (!mounted) return;
      final message = result.skipped == 0
          ? '${result.imported} bienes importados.'
          : '${result.imported} bienes importados; ${result.skipped} filas idénticas omitidas.';
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo importar el CSV: $error')),
      );
    }
  }

  // 4. DIÁLOGO CREAR SUSCRIPCIÓN / PAGO FIJO (CON MONEDA DINÁMICA)
  void _showSubDialog({Map<String, dynamic>? subscriptionToEdit}) {
    final isEditing = subscriptionToEdit != null;
    final nameCtrl = TextEditingController(
      text: subscriptionToEdit?['name'] as String? ?? '',
    );
    final amtCtrl = TextEditingController(
      text: subscriptionToEdit?['amount']?.toString() ?? '',
    );
    final dayCtrl = TextEditingController(
      text: subscriptionToEdit?['dueDay']?.toString() ?? '1',
    );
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

    int accId =
        accounts.any(
          (account) => account['id'] == subscriptionToEdit?['accountId'],
        )
        ? subscriptionToEdit!['accountId'] as int
        : accounts.first['id'] as int;
    int? categoryId =
        expenseCategories.any(
          (category) => category['id'] == subscriptionToEdit?['categoryId'],
        )
        ? subscriptionToEdit!['categoryId'] as int
        : expenseCategories.isEmpty
        ? null
        : expenseCategories.first['id'] as int;
    String selectedCurrency =
        subscriptionToEdit?['currency'] as String? ?? 'PEN';
    bool variableAmount = subscriptionToEdit?['amountType'] == 'VARIABLE';
    bool autoPayment = (subscriptionToEdit?['autoPayment'] as int? ?? 0) == 1;
    bool reminderEnabled =
        (subscriptionToEdit?['reminderEnabled'] as int? ?? 1) == 1;
    bool isShared =
        subscriptionToEdit?['isShared'] == 1 ||
        subscriptionToEdit?['isShared'] == true;
    final reminderDaysCtrl = TextEditingController(
      text: subscriptionToEdit?['reminderDaysBefore']?.toString() ?? '5',
    );

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Align(
        alignment: Alignment.bottomCenter,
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
                      Text(
                        isEditing
                            ? 'Editar Pago Fijo o Suscripción'
                            : 'Nuevo Pago Fijo o Suscripción',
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
                          ButtonSegment(
                            value: false,
                            label: Text('Monto fijo'),
                            icon: Icon(Icons.lock_outline),
                          ),
                          ButtonSegment(
                            value: true,
                            label: Text('Monto variable'),
                            icon: Icon(Icons.tune_outlined),
                          ),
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
                                labelText: variableAmount
                                    ? 'Monto estimado (opcional)'
                                    : 'Monto Mensual',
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
                      if (initialData?['household'] != null)
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Compartir con el hogar'),
                          value: isShared,
                          onChanged: (value) => setM(() => isShared = value),
                        ),
                      const SizedBox(height: 8),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Registrar gasto automáticamente'),
                        subtitle: const Text(
                          'Al abrir la app en o después del vencimiento. No realiza el cargo bancario.',
                        ),
                        value: autoPayment,
                        onChanged: variableAmount
                            ? null
                            : (value) => setM(() => autoPayment = value),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Avisarme antes del vencimiento'),
                        subtitle: const Text(
                          'Recibirás un recordatorio sin registrar ni descontar el pago.',
                        ),
                        value: reminderEnabled,
                        onChanged: (value) =>
                            setM(() => reminderEnabled = value),
                      ),
                      if (reminderEnabled)
                        TextField(
                          controller: reminderDaysCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText:
                                'Avisar con cuántos días de anticipación',
                            prefixIcon: Icon(
                              Icons.notifications_active_outlined,
                            ),
                            suffixText: 'días',
                          ),
                        ),
                      DropdownButtonFormField<int>(
                        initialValue: categoryId,
                        decoration: const InputDecoration(
                          labelText: 'Categoría del gasto',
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
                      if (autoPayment)
                        const Text(
                          'La notificación del vencimiento depende del permiso del sistema. Los vencimientos pendientes se registrarán al abrir la app.',
                          style: TextStyle(fontSize: 12, color: Colors.grey),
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
                            final amount = double.tryParse(amtCtrl.text) ?? 0.0;
                            final dueDay = int.tryParse(dayCtrl.text);
                            final reminderDays =
                                int.tryParse(reminderDaysCtrl.text) ?? 5;
                            if (nameCtrl.text.trim().isEmpty ||
                                (!variableAmount && amount <= 0) ||
                                dueDay == null ||
                                dueDay < 1 ||
                                dueDay > 31 ||
                                (reminderEnabled &&
                                    (reminderDays < 0 || reminderDays > 30)) ||
                                ((autoPayment || variableAmount) &&
                                    categoryId == null) ||
                                (variableAmount && autoPayment)) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Completa el nombre, monto y vencimiento; revisa también la categoría y los días de recordatorio.',
                                  ),
                                ),
                              );
                              return;
                            }

                            final selectedCategory = categoryId == null
                                ? null
                                : expenseCategories.firstWhere(
                                    (category) => category['id'] == categoryId,
                                  );
                            final selectedAccount = accounts.firstWhere(
                              (account) => account['id'] == accId,
                            );
                            if (autoPayment &&
                                !ExchangeRateService.accountSupportsCurrency(
                                  accountCurrency:
                                      selectedAccount['currency'] as String? ??
                                      'PEN',
                                  transactionCurrency: selectedCurrency,
                                  multiCurrency:
                                      selectedAccount['multiCurrency'] == 1 ||
                                      selectedAccount['multiCurrency'] == true,
                                )) {
                              ScaffoldMessenger.of(ctx).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'La cuenta vinculada no admite la moneda de este pago automático. Activa multidivisa para usar PEN y USD.',
                                  ),
                                ),
                              );
                              return;
                            }
                            final nextAutomaticDate =
                                (autoPayment || reminderEnabled)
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
                            final accountName =
                                selectedAccount['name'] as String;
                            if (isEditing) {
                              await LocalDbService.updateLocalSubscription(
                                id: subscriptionToEdit['id'] as int,
                                name: nameCtrl.text.trim(),
                                amount: amount,
                                amountType: variableAmount
                                    ? 'VARIABLE'
                                    : 'FIXED',
                                currency: selectedCurrency,
                                dueDay: dueDay,
                                accountId: accId,
                                accountName: accountName,
                                isShared: isShared,
                                autoPayment: autoPayment,
                                categoryId: selectedCategory?['id'] as int?,
                                categoryName:
                                    selectedCategory?['name'] as String?,
                                nextAutomaticDate: nextAutomaticDate,
                                reminderEnabled: reminderEnabled,
                                reminderDaysBefore: reminderDays,
                              );
                            } else {
                              await LocalDbService.insertLocalSubscription(
                                name: nameCtrl.text.trim(),
                                amount: amount,
                                amountType: variableAmount
                                    ? 'VARIABLE'
                                    : 'FIXED',
                                currency: selectedCurrency,
                                dueDay: dueDay,
                                accountId: accId,
                                accountName: accountName,
                                isShared: isShared,
                                autoPayment: autoPayment,
                                categoryId: selectedCategory?['id'] as int?,
                                categoryName:
                                    selectedCategory?['name'] as String?,
                                nextAutomaticDate: nextAutomaticDate,
                                reminderEnabled: reminderEnabled,
                                reminderDaysBefore: reminderDays,
                              );
                            }
                            if (!mounted || !ctx.mounted) return;
                            Navigator.pop(ctx);
                            await loadLocalData();
                            _showNotificationPermissionWarning(permission);
                          },
                          child: Text(
                            isEditing ? 'Guardar cambios' : 'Guardar Pago Fijo',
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
    var variableAmount =
        (subscription['amountType'] as String? ?? 'FIXED') == 'VARIABLE';
    var reminderEnabled = (subscription['reminderEnabled'] as int? ?? 1) == 1;
    final reminderDaysCtrl = TextEditingController(
      text: '${subscription['reminderDaysBefore'] ?? 5}',
    );
    int? categoryId =
        expenseCategories.any(
          (category) => category['id'] == subscription['categoryId'],
        )
        ? subscription['categoryId'] as int
        : expenseCategories.isEmpty
        ? null
        : expenseCategories.first['id'] as int;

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
                      ButtonSegment(
                        value: false,
                        label: Text('Monto fijo'),
                        icon: Icon(Icons.lock_outline),
                      ),
                      ButtonSegment(
                        value: true,
                        label: Text('Monto variable'),
                        icon: Icon(Icons.tune_outlined),
                      ),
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
                    subtitle: const Text(
                      'Recibirás un recordatorio sin registrar ni descontar el pago.',
                    ),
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
                  DropdownButtonFormField<int>(
                    initialValue: categoryId,
                    decoration: const InputDecoration(
                      labelText: 'Categoría del gasto',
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
                  if (autoPayment) ...[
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
                        final linkedAccount = accounts
                            .cast<Map<String, dynamic>>()
                            .firstWhere(
                              (account) =>
                                  account['id'] == subscription['accountId'],
                            );
                        if (autoPayment &&
                            !ExchangeRateService.accountSupportsCurrency(
                              accountCurrency:
                                  linkedAccount['currency'] as String? ?? 'PEN',
                              transactionCurrency:
                                  subscription['currency'] as String? ?? 'PEN',
                              multiCurrency:
                                  linkedAccount['multiCurrency'] == 1 ||
                                  linkedAccount['multiCurrency'] == true,
                            )) {
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'La cuenta vinculada no admite la moneda de este pago automático. Activa multidivisa para usar PEN y USD.',
                              ),
                            ),
                          );
                          return;
                        }
                        final selectedCategory = categoryId == null
                            ? null
                            : expenseCategories.firstWhere(
                                (category) => category['id'] == categoryId,
                              );
                        final reminderDays =
                            int.tryParse(reminderDaysCtrl.text) ?? 5;
                        if (reminderEnabled &&
                            (reminderDays < 0 || reminderDays > 30)) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Los días de anticipación deben estar entre 0 y 30.',
                              ),
                            ),
                          );
                          return;
                        }
                        final nextAutomaticDate =
                            (autoPayment || reminderEnabled)
                            ? (subscription['nextAutomaticDate'] as String? ??
                                  AutomaticPaymentSchedule.formatDate(
                                    AutomaticPaymentSchedule.firstDueDateOnOrAfter(
                                      DateTime.now(),
                                      subscription['dueDay'] as int,
                                    ),
                                  ))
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
    final savingsAccounts = accounts.where((account) {
      final type = (account['type'] as String? ?? '').toLowerCase();
      return type.contains('ahorro') ||
          type.contains('alcanc') ||
          type.contains('billetera') ||
          type.contains('digital');
    }).toList();
    final availableAccounts = savingsAccounts.isNotEmpty
        ? savingsAccounts
        : accounts.where((account) {
            return !(account['type'] as String? ?? '').toLowerCase().contains(
              'crédito',
            );
          }).toList();
    final selectedAccountIds = <int>{};
    String selectedCurrency = 'PEN';

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Align(
        alignment: Alignment.bottomCenter,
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
                            onChanged: (v) => setM(() {
                              selectedCurrency = v!;
                              selectedAccountIds.removeWhere((id) {
                                final account = availableAccounts.firstWhere(
                                  (item) => item['id'] == id,
                                );
                                return (account['currency'] as String? ??
                                        'PEN') !=
                                    selectedCurrency;
                              });
                              savedCtrl.text = selectedAccountIds.isEmpty
                                  ? '0.00'
                                  : availableAccounts
                                        .where(
                                          (account) => selectedAccountIds
                                              .contains(account['id']),
                                        )
                                        .fold<num>(
                                          0,
                                          (total, account) =>
                                              total +
                                              (account['balance'] as num? ?? 0),
                                        )
                                        .toStringAsFixed(2);
                            }),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'Cuentas de ahorro o alcancías digitales vinculadas',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 6),
                    if (availableAccounts.isEmpty)
                      const Text(
                        'Crea primero una cuenta de ahorro o billetera digital.',
                        style: TextStyle(color: Colors.grey, fontSize: 12),
                      )
                    else
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: availableAccounts
                            .where(
                              (account) =>
                                  (account['currency'] as String? ?? 'PEN') ==
                                  selectedCurrency,
                            )
                            .map((account) {
                              final id = account['id'] as int;
                              return FilterChip(
                                label: Text(account['name'] as String),
                                selected: selectedAccountIds.contains(id),
                                onSelected: (selected) => setM(() {
                                  if (selected) {
                                    selectedAccountIds.add(id);
                                  } else {
                                    selectedAccountIds.remove(id);
                                  }
                                  savedCtrl.text = selectedAccountIds.isEmpty
                                      ? '0.00'
                                      : availableAccounts
                                            .where(
                                              (item) => selectedAccountIds
                                                  .contains(item['id']),
                                            )
                                            .fold<num>(
                                              0,
                                              (total, item) =>
                                                  total +
                                                  (item['balance'] as num? ??
                                                      0),
                                            )
                                            .toStringAsFixed(2);
                                }),
                              );
                            })
                            .toList(),
                      ),
                    const SizedBox(height: 8),
                    const SizedBox(height: 8),
                    TextField(
                      controller: savedCtrl,
                      readOnly: selectedAccountIds.isNotEmpty,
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
                              accountIds: selectedAccountIds.toList(),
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
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Align(
        alignment: Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 500),
          child: Material(
            color: Theme.of(ctx).cardColor,
            clipBehavior: Clip.antiAlias,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                20,
                20,
                20,
                MediaQuery.of(ctx).viewInsets.bottom + 20,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Nuevo tipo de cuenta',
                    style: Theme.of(ctx).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: nameCtrl,
                    autofocus: true,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: const InputDecoration(
                      labelText: 'Nombre',
                      hintText: 'Ej: Billetera digital',
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text('Cancelar'),
                      ),
                      const SizedBox(width: 8),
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
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<String?> _selectCategoryEmoji({
    required String initialEmoji,
    required String title,
    required String type,
  }) async {
    final emojiController = TextEditingController(text: initialEmoji);
    var selectedEmoji = initialEmoji;
    final accent = _categoryAccent(type);

    return showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Align(
        alignment: Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Material(
            color: Theme.of(ctx).colorScheme.surface,
            clipBehavior: Clip.antiAlias,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                20,
                20,
                20,
                MediaQuery.of(ctx).viewInsets.bottom + 20,
              ),
              child: StatefulBuilder(
                builder: (ctx, setM) => Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: Theme.of(ctx).textTheme.titleMedium),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Text(
                          selectedEmoji.isEmpty ? '🙂' : selectedEmoji,
                          style: const TextStyle(fontSize: 32),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            'Elige un emoji desde el teclado.',
                            style: Theme.of(ctx).textTheme.bodySmall,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: emojiController,
                      autofocus: true,
                      keyboardType: TextInputType.text,
                      onChanged: (value) => setM(() => selectedEmoji = value),
                      decoration: InputDecoration(
                        labelText: 'Emoji',
                        hintText: 'Ej. 🍔',
                        prefixIcon: const Icon(Icons.emoji_emotions_outlined),
                        suffixIcon: selectedEmoji.isEmpty
                            ? null
                            : IconButton(
                                tooltip: 'Borrar emoji',
                                onPressed: () {
                                  emojiController.clear();
                                  setM(() => selectedEmoji = '');
                                },
                                icon: const Icon(Icons.close),
                              ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: accent,
                          foregroundColor: Colors.white,
                        ),
                        onPressed: () =>
                            Navigator.pop(ctx, selectedEmoji.trim()),
                        child: const Text('Guardar emoji'),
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

  Future<void> _showCategoryIconDialog(Map<String, dynamic> category) async {
    final selectedEmoji = await _selectCategoryEmoji(
      initialEmoji: category['iconEmoji'] as String? ?? '',
      title: 'Emoji de ${category['name']}',
      type: category['type'] as String? ?? 'EXPENSE',
    );
    if (selectedEmoji == null || !mounted) return;

    final updated = await LocalDbService.updateLocalCategoryEmoji(
      id: category['id'] as int,
      iconEmoji: selectedEmoji,
    );
    if (!mounted) return;
    if (updated == 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No se encontró la categoría para actualizar.'),
        ),
      );
      return;
    }
    await loadLocalData();
  }

  // 6. DIÁLOGO CREAR CATEGORÍA
  void _showCatDialog() {
    final nameCtrl = TextEditingController();
    String selectedType = 'EXPENSE';
    var selectedEmoji = '';

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Align(
        alignment: Alignment.bottomCenter,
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
                    Text('Emoji', style: Theme.of(ctx).textTheme.titleSmall),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      icon: Text(
                        selectedEmoji.isEmpty ? '🙂' : selectedEmoji,
                        style: const TextStyle(fontSize: 22),
                      ),
                      label: const Text('Elegir emoji'),
                      onPressed: () async {
                        final emoji = await _selectCategoryEmoji(
                          initialEmoji: selectedEmoji,
                          title: 'Emoji de la categoría',
                          type: selectedType,
                        );
                        if (emoji == null || !ctx.mounted) return;
                        setM(() => selectedEmoji = emoji);
                      },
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
                                iconEmoji: selectedEmoji.trim().isEmpty
                                    ? null
                                    : selectedEmoji.trim(),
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
                        ButtonSegment(
                          value: 'TRANSFER',
                          label: Text('Transferencias'),
                        ),
                        ButtonSegment(
                          value: 'CARD_PAYMENT',
                          label: Text('Pagos de tarjeta'),
                        ),
                        ButtonSegment(
                          value: 'REIMBURSEMENT',
                          label: Text('Reembolsos'),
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
                          value:
                              profile['activeMemberId'] as String? ?? ownerId,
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
