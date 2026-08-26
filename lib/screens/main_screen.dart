import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import '../services/api_service.dart';
import 'dart:io';
import '../theme/app_theme.dart';
import '../widgets/animated_bank_card.dart';
import '../widgets/animated_kpi_card.dart';
import '../widgets/animated_transaction_tile.dart';

class MainScreen extends StatefulWidget {
  final VoidCallback onLogout;
  final VoidCallback onToggleTheme;
  final bool isDarkMode;

  const MainScreen({
    super.key,
    required this.onLogout,
    required this.onToggleTheme,
    required this.isDarkMode,
  });

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  int currentIndex = 0;
  bool isLoading = true;

  // Datos globales
  Map<String, dynamic>? initialData;
  List<dynamic> transactions = [];
  List<dynamic> assets = [];
  List<dynamic> subscriptions = [];
  List<dynamic> savingsGoals = [];
  Map<String, dynamic>? settlement;

  // Controladores de Paginación y Filtros
  final ScrollController _scrollController = ScrollController();
  final TextEditingController _searchCtrl = TextEditingController();
  int _currentPage = 1;
  bool _hasMore = true;
  bool _isLoadingMore = false;

  String currentScope = 'ALL';
  String currentType = '';
  int? filterAccountId;
  int? filterCategoryId;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    loadAll();
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scrollController.position.pixels >= _scrollController.position.maxScrollExtent - 250) {
      if (!_isLoadingMore && _hasMore) {
        _loadMoreTransactions();
      }
    }
  }

  Future<void> loadAll() async {
    setState(() => isLoading = true);
    _currentPage = 1;
    _hasMore = true;

    initialData = await ApiService.getInitialData();
    assets = await ApiService.getAssets();
    subscriptions = await ApiService.getSubscriptions();
    savingsGoals = await ApiService.getSavingsGoals();
    settlement = await ApiService.getHouseholdSettlement();

    final txData = await ApiService.getTransactionsPaginated(
      page: 1,
      pageSize: 20,
      scope: currentScope,
      type: currentType,
      accountId: filterAccountId,
      categoryId: filterCategoryId,
      search: _searchCtrl.text,
    );

    transactions = txData?['items'] as List<dynamic>? ?? [];
    _hasMore = txData?['hasMore'] ?? false;

    setState(() => isLoading = false);
  }

  Future<void> _loadMoreTransactions() async {
    if (_isLoadingMore || !_hasMore) return;
    setState(() => _isLoadingMore = true);

    final nextPage = _currentPage + 1;
    final txData = await ApiService.getTransactionsPaginated(
      page: nextPage,
      pageSize: 20,
      scope: currentScope,
      type: currentType,
      accountId: filterAccountId,
      categoryId: filterCategoryId,
      search: _searchCtrl.text,
    );

    final newItems = txData?['items'] as List<dynamic>? ?? [];
    setState(() {
      _currentPage = nextPage;
      transactions.addAll(newItems);
      _hasMore = txData?['hasMore'] ?? false;
      _isLoadingMore = false;
    });
  }

  String _format(num? val, [String curr = 'PEN']) {
    final symbol = curr.toUpperCase() == 'PEN'
        ? 'S/'
        : (curr.toUpperCase() == 'EUR' ? '€' : '\$');
    return '$symbol ${NumberFormat("#,##0.00", "es_PE").format(val ?? 0)}';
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
            if (initialData?['household'] != null)
              InkWell(
                onTap: _showHouseholdInfoModal,
                borderRadius: BorderRadius.circular(6),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '🏠 ${initialData!['household']['name']}',
                        style: const TextStyle(fontSize: 11, color: AppColors.pastelLavender, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(width: 4),
                      const Icon(Icons.share_outlined, size: 12, color: AppColors.pastelLavender),
                    ],
                  ),
                ),
              ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.description_outlined, color: AppColors.pastelSky),
            tooltip: 'Exportar Logs',
            onPressed: _showExportLogModal,
          ),
          IconButton(
            icon: Icon(widget.isDarkMode ? Icons.light_mode_outlined : Icons.dark_mode_outlined),
            onPressed: widget.onToggleTheme,
            tooltip: 'Cambiar tema',
          ),
          IconButton(
            icon: const Icon(Icons.logout_outlined, color: AppColors.pastelCoral),
            onPressed: widget.onLogout,
            tooltip: 'Cerrar sesión',
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: isLoading
          ? const Center(child: CircularProgressIndicator(color: AppColors.pastelSage))
          : Row(
              children: [
                if (isWide)
                  NavigationRail(
                    selectedIndex: currentIndex,
                    onDestinationSelected: (i) => setState(() => currentIndex = i),
                    labelType: NavigationRailLabelType.all,
                    backgroundColor: isDark ? AppColors.darkCard : AppColors.lightCard,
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
                      NavigationRailDestination(icon: Icon(Icons.dashboard_outlined), selectedIcon: Icon(Icons.dashboard), label: Text('Resumen')),
                      NavigationRailDestination(icon: Icon(Icons.credit_card_outlined), selectedIcon: Icon(Icons.credit_card), label: Text('Cuentas')),
                      NavigationRailDestination(icon: Icon(Icons.inventory_2_outlined), selectedIcon: Icon(Icons.inventory_2), label: Text('Patrimonio')),
                      NavigationRailDestination(icon: Icon(Icons.savings_outlined), selectedIcon: Icon(Icons.savings), label: Text('Pagos/Metas')),
                      NavigationRailDestination(icon: Icon(Icons.category_outlined), selectedIcon: Icon(Icons.category), label: Text('Categorías')),
                    ],
                  ),
                Expanded(
                  child: RefreshIndicator(
                    onRefresh: loadAll,
                    color: AppColors.pastelSage,
                    child: [
                      _buildDashboardTab(isWide),
                      _buildAccountsTab(isWide),
                      _buildAssetsTab(isWide),
                      _buildBillsAndGoalsTab(isWide),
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
                NavigationDestination(icon: Icon(Icons.dashboard_outlined), selectedIcon: Icon(Icons.dashboard), label: 'Resumen'),
                NavigationDestination(icon: Icon(Icons.credit_card_outlined), selectedIcon: Icon(Icons.credit_card), label: 'Cuentas'),
                NavigationDestination(icon: Icon(Icons.inventory_2_outlined), selectedIcon: Icon(Icons.inventory_2), label: 'Patrimonio'),
                NavigationDestination(icon: Icon(Icons.savings_outlined), selectedIcon: Icon(Icons.savings), label: 'Pagos/Metas'),
                NavigationDestination(icon: Icon(Icons.category_outlined), selectedIcon: Icon(Icons.category), label: 'Categorías'),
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
    final hasActiveFilters = filterAccountId != null || filterCategoryId != null || currentType.isNotEmpty || _searchCtrl.text.isNotEmpty;

    return ListView(
      controller: _scrollController,
      padding: EdgeInsets.symmetric(horizontal: isWide ? 28 : 16, vertical: 16),
      children: [
        // KPIs Horizontales
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              AnimatedKpiCard(title: 'Disponible', amount: summary['liquidBalance'], color: AppColors.pastelSage, icon: Icons.wallet_outlined, index: 0),
              AnimatedKpiCard(title: 'Deuda Tarjetas', amount: summary['creditCardDebt'], color: AppColors.pastelHoney, icon: Icons.credit_card_outlined, index: 1),
              AnimatedKpiCard(title: 'Patrimonio Bienes', amount: summary['totalAssetsValue'], color: AppColors.pastelSky, icon: Icons.inventory_2_outlined, index: 2),
              AnimatedKpiCard(title: 'Ingresos Mes', amount: summary['monthlyIncome'], color: AppColors.pastelMint, icon: Icons.trending_up, index: 3),
              AnimatedKpiCard(title: 'Gastos Mes', amount: summary['monthlyExpense'], color: AppColors.pastelCoral, icon: Icons.trending_down, index: 4),
            ],
          ),
        ),
        const SizedBox(height: 20),

        // Tarjeta Splitwise: Balance de la Casa
        if (settlement != null && initialData?['household'] != null) ...[
          Card(
            color: AppColors.pastelLavender.withOpacity(0.12),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.handshake_outlined, color: AppColors.pastelLavender),
                      SizedBox(width: 8),
                      Text('Balance del Hogar este Mes', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text('Total gastos comunes: ${_format(settlement!['totalHouseholdExpense'])} (Cuota justa: ${_format(settlement!['fairSharePerPerson'])} c/u)', style: const TextStyle(fontSize: 12, color: Colors.grey)),
                  const Divider(height: 20),
                  ...((settlement!['breakdown'] as List<dynamic>?) ?? []).map((m) {
                    final b = (m['balance'] as num).toDouble();
                    final owes = b < 0;
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(m['name'], style: const TextStyle(fontWeight: FontWeight.w600)),
                          Text(
                            owes ? 'Debe ${_format(b.abs())}' : 'Le deben ${_format(b)}',
                            style: TextStyle(fontWeight: FontWeight.bold, color: owes ? AppColors.pastelCoral : AppColors.pastelMint, fontSize: 13),
                          ),
                        ],
                      ),
                    );
                  }),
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
            const Text('Movimientos', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            DropdownButton<String>(
              value: currentScope,
              underline: const SizedBox(),
              items: const [
                DropdownMenuItem(value: 'ALL', child: Text('Todos')),
                DropdownMenuItem(value: 'PERSONAL', child: Text('Privados')),
                DropdownMenuItem(value: 'HOUSEHOLD', child: Text('Del Hogar 🏠')),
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
        if (transactions.isEmpty && !isLoading)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(40),
              child: Text('No hay movimientos que coincidan con la búsqueda.', style: TextStyle(color: Colors.grey)),
            ),
          )
        else ...[
          ...List.generate(
            transactions.length,
            (idx) => AnimatedTransactionTile(transaction: transactions[idx], index: idx),
          ),
          if (_isLoadingMore)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator(color: AppColors.pastelSage, strokeWidth: 3)),
            )
          else if (!_hasMore && transactions.isNotEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(child: Text('🎉 Has llegado al final de los movimientos', style: TextStyle(color: Colors.grey, fontSize: 12))),
            ),
        ],
      ],
    );
  }

  // =========================================================================
  // TAB 2: CUENTAS Y TARJETAS
  // =========================================================================
  Widget _buildAccountsTab(bool isWide) {
    final accounts = initialData?['accounts'] as List<dynamic>? ?? [];
    final crossCount = isWide ? 2 : 1;

    return ListView(
      padding: EdgeInsets.symmetric(horizontal: isWide ? 28 : 16, vertical: 16),
      children: [
        const Text('Mis Tarjetas y Cuentas', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        const SizedBox(height: 16),
        if (accounts.isEmpty)
          const Center(child: Padding(padding: EdgeInsets.all(40), child: Text('No tienes cuentas creadas aún. Presiona + para crear una.')))
        else if (isWide)
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: crossCount, crossAxisSpacing: 16, mainAxisSpacing: 16, mainAxisExtent: 215),
            itemCount: accounts.length,
            itemBuilder: (ctx, idx) => AnimatedBankCard(
              account: accounts[idx],
              index: idx,
              onEdit: () => _showAccDialog(accountToEdit: accounts[idx]),
              onDelete: () => _confirmDeleteAccount(accounts[idx]['id'], accounts[idx]['name']),
            ),
          )
        else
          ...List.generate(
            accounts.length,
            (idx) => AnimatedBankCard(
              account: accounts[idx],
              index: idx,
              onEdit: () => _showAccDialog(accountToEdit: accounts[idx]),
              onDelete: () => _confirmDeleteAccount(accounts[idx]['id'], accounts[idx]['name']),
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
        const Text('Inventario y Patrimonio del Hogar', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        const SizedBox(height: 14),
        if (assets.isEmpty)
          const Center(child: Padding(padding: EdgeInsets.all(40), child: Text('No has registrado bienes aún. Presiona + para agregar uno.')))
        else
          ...assets.map((a) => Card(
                margin: const EdgeInsets.only(bottom: 12),
                child: ListTile(
                  leading: CircleAvatar(
                    backgroundColor: AppColors.pastelSky.withOpacity(0.2),
                    child: const Icon(Icons.chair_outlined, color: AppColors.pastelSky),
                  ),
                  title: Row(
                    children: [
                      Text(a['name'], style: const TextStyle(fontWeight: FontWeight.bold)),
                      if (a['isShared'] == true) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(color: AppColors.pastelLavender.withOpacity(0.2), borderRadius: BorderRadius.circular(6)),
                          child: const Text('Casa', style: TextStyle(fontSize: 10, color: AppColors.pastelLavender, fontWeight: FontWeight.bold)),
                        ),
                      ],
                    ],
                  ),
                  subtitle: Text('${a['category']} • Ubicación: ${a['roomLocation']}'),
                  trailing: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(_format(a['currentEstimatedValue']), style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.pastelSage, fontSize: 14)),
                      if (a['warrantyExpirationDate'] != null) Text('Garantía: ${a['warrantyExpirationDate']}', style: const TextStyle(fontSize: 10, color: Colors.grey)),
                    ],
                  ),
                ),
              )),
      ],
    );
  }

  // =========================================================================
  // TAB 4: PAGOS FIJOS & METAS DE AHORRO
  // =========================================================================
  Widget _buildBillsAndGoalsTab(bool isWide) {
    return ListView(
      padding: EdgeInsets.symmetric(horizontal: isWide ? 28 : 16, vertical: 16),
      children: [
        // Metas de Ahorro
        const Text('Metas de Ahorro', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        const SizedBox(height: 10),
        if (savingsGoals.isEmpty)
          const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('No hay metas activas. Presiona + para crear una.', style: TextStyle(color: Colors.grey, fontSize: 13)))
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
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(g['name'], style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                        Text('${(progress * 100).toInt()}%', style: const TextStyle(fontWeight: FontWeight.bold, color: AppColors.pastelMint)),
                      ],
                    ),
                    const SizedBox(height: 8),
                    LinearProgressIndicator(value: progress, backgroundColor: Colors.grey.withOpacity(0.2), color: AppColors.pastelMint, minHeight: 8, borderRadius: BorderRadius.circular(4)),
                    const SizedBox(height: 6),
                    Text('${_format(saved, curr)} de ${_format(target, curr)}', style: const TextStyle(fontSize: 12, color: Colors.grey)),
                  ],
                ),
              ),
            );
          }),

        const SizedBox(height: 24),

        // Suscripciones y Pagos Fijos
        const Text('Suscripciones y Pagos Fijos', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        const SizedBox(height: 10),
        if (subscriptions.isEmpty)
          const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('No hay suscripciones registradas. Presiona + para agregar una.', style: TextStyle(color: Colors.grey, fontSize: 13)))
        else
          ...subscriptions.map((s) {
            final curr = s['currency'] as String? ?? 'PEN';
            return Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: ListTile(
                leading: CircleAvatar(backgroundColor: AppColors.pastelHoney.withOpacity(0.2), child: const Icon(Icons.calendar_month, color: AppColors.pastelHoney)),
                title: Text(s['name'], style: const TextStyle(fontWeight: FontWeight.bold)),
                subtitle: Text('Vence el día ${s['dueDay']} de cada mes • ${s['accountName']}'),
                trailing: Text(_format(s['amount'], curr), style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.pastelCoral)),
              ),
            );
          }),
      ],
    );
  }

  // =========================================================================
  // TAB 5: CATEGORÍAS (INGRESOS, GASTOS/PRODUCTOS Y PATRIMONIO)
  // =========================================================================
  Widget _buildCategoriesTab(bool isWide) {
    final categories = (initialData?['categories'] as List<dynamic>?) ?? [];
    final incomeCats = categories.where((c) => c['type'] == 'INCOME').toList();
    final expenseCats = categories.where((c) => c['type'] == 'EXPENSE').toList();
    final assetCats = categories.where((c) => c['type'] == 'ASSET').toList();

    return ListView(
      padding: EdgeInsets.symmetric(horizontal: isWide ? 28 : 16, vertical: 16),
      children: [
        const Text('Categorías del Sistema', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        const SizedBox(height: 16),

        // 1. Ingresos
        const Row(
          children: [
            Icon(Icons.arrow_downward, color: AppColors.pastelMint, size: 18),
            SizedBox(width: 6),
            Text('Categorías de Ingreso (+)', style: TextStyle(color: AppColors.pastelMint, fontWeight: FontWeight.bold, fontSize: 15)),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8, runSpacing: 8,
          children: incomeCats.map((c) => Chip(
            backgroundColor: AppColors.pastelMint.withOpacity(0.15),
            side: BorderSide(color: AppColors.pastelMint.withOpacity(0.35)),
            label: Text(c['name'], style: const TextStyle(fontWeight: FontWeight.bold, color: AppColors.pastelMint)),
          )).toList(),
        ),
        const SizedBox(height: 24),

        // 2. Gastos & Productos
        const Row(
          children: [
            Icon(Icons.shopping_cart_outlined, color: AppColors.pastelCoral, size: 18),
            SizedBox(width: 6),
            Text('Categorías de Gastos & Productos (-)', style: TextStyle(color: AppColors.pastelCoral, fontWeight: FontWeight.bold, fontSize: 15)),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8, runSpacing: 8,
          children: expenseCats.map((c) => Chip(
            backgroundColor: AppColors.pastelCoral.withOpacity(0.15),
            side: BorderSide(color: AppColors.pastelCoral.withOpacity(0.35)),
            label: Text(c['name'], style: const TextStyle(fontWeight: FontWeight.bold, color: AppColors.pastelCoral)),
          )).toList(),
        ),
        const SizedBox(height: 24),

        // 3. Patrimonio / Bienes
        const Row(
          children: [
            Icon(Icons.chair_outlined, color: AppColors.pastelSky, size: 18),
            SizedBox(width: 6),
            Text('Tipos de Patrimonio & Bienes (🛋️)', style: TextStyle(color: AppColors.pastelSky, fontWeight: FontWeight.bold, fontSize: 15)),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8, runSpacing: 8,
          children: assetCats.map((c) => Chip(
            backgroundColor: AppColors.pastelSky.withOpacity(0.15),
            side: BorderSide(color: AppColors.pastelSky.withOpacity(0.35)),
            label: Text(c['name'], style: const TextStyle(fontWeight: FontWeight.bold, color: AppColors.pastelSky)),
          )).toList(),
        ),
      ],
    );
  }

  // =========================================================================
  // ENRUTADOR DEL BOTÓN + PRINCIPAL
  // =========================================================================
  void _showAddModal() {
     if (currentIndex == 0) _showTxCreationOptionsSelector();
    if (currentIndex == 1) _showAccDialog();
    if (currentIndex == 2) _showAssetDialog();
    if (currentIndex == 3) _showBillsOrGoalsSelector();
    if (currentIndex == 4) _showCatDialog();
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
                  const Text('¿Qué deseas registrar?', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 16),
                  ListTile(
                    leading: CircleAvatar(
                      backgroundColor: AppColors.pastelMint.withOpacity(0.2),
                      child: const Icon(Icons.savings_outlined, color: AppColors.pastelMint),
                    ),
                    title: const Text('Nueva Meta de Ahorro', style: TextStyle(fontWeight: FontWeight.bold)),
                    subtitle: const Text('Fondos de viaje, emergencia, etc.', style: TextStyle(fontSize: 12)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    onTap: () {
                      Navigator.pop(ctx);
                      _showGoalDialog();
                    },
                  ),
                  const SizedBox(height: 8),
                  ListTile(
                    leading: CircleAvatar(
                      backgroundColor: AppColors.pastelHoney.withOpacity(0.2),
                      child: const Icon(Icons.calendar_month_outlined, color: AppColors.pastelHoney),
                    ),
                    title: const Text('Nuevo Pago Fijo o Suscripción', style: TextStyle(fontWeight: FontWeight.bold)),
                    subtitle: const Text('Internet, Netflix, alquiler, luz con día de corte', style: TextStyle(fontSize: 12)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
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
                        Text('Escanear Boleta (1 o varias fotos)', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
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
                      const Text('Fotos capturadas para esta boleta:', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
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
                                  border: Border.all(color: AppColors.pastelSage, width: 2),
                                  image: DecorationImage(
                                    image: FileImage(File(capturedPhotos[i].path)),
                                    fit: BoxFit.cover,
                                  ),
                                ),
                              ),
                              Positioned(
                                top: 2,
                                right: 12,
                                child: GestureDetector(
                                  onTap: () => setM(() => capturedPhotos.removeAt(i)),
                                  child: Container(
                                    padding: const EdgeInsets.all(3),
                                    decoration: const BoxDecoration(color: Colors.red, shape: BoxShape.circle),
                                    child: const Icon(Icons.close, size: 14, color: Colors.white),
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
                            style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 12)),
                            icon: const Icon(Icons.camera_alt_outlined),
                            label: Text(capturedPhotos.isEmpty ? 'Tomar Foto' : '+ Otra Foto'),
                            onPressed: () async {
                              final picker = ImagePicker();
                              final photo = await picker.pickImage(source: ImageSource.camera, imageQuality: 80, maxWidth: 1400);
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
                            style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 12)),
                            icon: const Icon(Icons.photo_library_outlined),
                            label: const Text('De Galería'),
                            onPressed: () async {
                              final picker = ImagePicker();
                              final images = await picker.pickMultiImage(imageQuality: 80, maxWidth: 1400);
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
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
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
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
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
          content: Text('No se pudo extraer información de la boleta. Intenta con una foto más clara.'),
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
                  const Text('Nuevo Movimiento', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 16),

                  // Opción 1: Escáner con IA
                  ListTile(
                    leading: CircleAvatar(
                      backgroundColor: AppColors.pastelSage.withOpacity(0.2),
                      child: const Icon(Icons.camera_alt, color: AppColors.pastelSage),
                    ),
                    title: const Text('Escanear Boleta con Azure AI', style: TextStyle(fontWeight: FontWeight.bold)),
                    subtitle: const Text('Toma 1 o varias fotos para autocompletar productos y total', style: TextStyle(fontSize: 12)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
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
                      child: const Icon(Icons.edit_note, color: AppColors.pastelSky),
                    ),
                    title: const Text('Registro Manual', style: TextStyle(fontWeight: FontWeight.bold)),
                    subtitle: const Text('Ingresa el monto, cuenta y descripción manualmente', style: TextStyle(fontSize: 12)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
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
  void _showTxDialog({Map<String, dynamic>? prefilledData}) {
    final accounts = (initialData?['accounts'] as List<dynamic>?) ?? [];
    final allCategories = (initialData?['categories'] as List<dynamic>?) ?? [];
    if (accounts.isEmpty) return;

    String selectedType = prefilledData?['transactionType'] ?? 'EXPENSE';
    int selectedAcc = accounts.first['id'];
    
    List<dynamic> filteredCats = allCategories.where((c) => c['type'] == selectedType).toList();
    int? selectedCat = filteredCats.isNotEmpty ? filteredCats.first['id'] : null;

    bool isHome = false;
    final amtCtrl = TextEditingController(
      text: prefilledData != null ? (prefilledData['amount'] as num).toStringAsFixed(2) : '',
    );
    final descCtrl = TextEditingController(text: prefilledData?['description'] ?? '');
    final storeCtrl = TextEditingController(text: prefilledData?['storeName'] ?? '');
    final addressCtrl = TextEditingController();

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
              padding: EdgeInsets.only(top: 20, left: 20, right: 20, bottom: MediaQuery.of(ctx).viewInsets.bottom + 20),
              child: StatefulBuilder(
                builder: (ctx, setM) {
                  final isExpense = selectedType == 'EXPENSE';

                  double calculateItemsTotal() {
                    return items.fold(0.0, (sum, it) => sum + ((it['totalPrice'] as num?)?.toDouble() ?? 0.0));
                  }

                  return SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Center(
                          child: SegmentedButton<String>(
                            segments: const [
                              ButtonSegment(value: 'EXPENSE', label: Text('Gasto (-)'), icon: Icon(Icons.arrow_upward, color: AppColors.pastelCoral, size: 18)),
                              ButtonSegment(value: 'INCOME', label: Text('Ingreso (+)'), icon: Icon(Icons.arrow_downward, color: AppColors.pastelMint, size: 18)),
                            ],
                            selected: {selectedType},
                            onSelectionChanged: (s) {
                              setM(() {
                                selectedType = s.first;
                                filteredCats = allCategories.where((c) => c['type'] == selectedType).toList();
                                selectedCat = filteredCats.isNotEmpty ? filteredCats.first['id'] : null;
                                if (!isExpense) items.clear();
                              });
                            },
                          ),
                        ),
                        const SizedBox(height: 16),

                        TextField(
                          controller: amtCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                          decoration: InputDecoration(
                            labelText: isExpense ? 'Monto Total del Gasto' : 'Monto Recibido',
                            prefixIcon: const Icon(Icons.attach_money),
                            hintText: '0.00',
                          ),
                        ),
                        const SizedBox(height: 10),

                        DropdownButtonFormField<int>(
                          value: selectedAcc,
                          decoration: InputDecoration(
                            labelText: isExpense ? 'Cuenta de Origen (Sale dinero)' : 'Cuenta de Destino (Entra dinero)',
                            prefixIcon: const Icon(Icons.credit_card),
                          ),
                          items: accounts.map((a) => DropdownMenuItem<int>(value: a['id'], child: Text('${a['name']} (${a['type']})'))).toList(),
                          onChanged: (v) => setM(() => selectedAcc = v!),
                        ),
                        const SizedBox(height: 10),

                        DropdownButtonFormField<int>(
                          value: selectedCat,
                          decoration: InputDecoration(
                            labelText: isExpense ? 'Categoría del Gasto' : 'Categoría del Ingreso',
                            prefixIcon: const Icon(Icons.category),
                          ),
                          items: filteredCats.map((c) => DropdownMenuItem<int>(value: c['id'], child: Text(c['name']))).toList(),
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
                          TextField(
                            controller: addressCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Lugar / Dirección (Opcional)',
                              prefixIcon: Icon(Icons.location_on_outlined),
                              hintText: 'Ej: San Isidro, Av. Las Begonias',
                            ),
                          ),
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
                          decoration: const InputDecoration(
                            labelText: 'Detalle o Descripción',
                            prefixIcon: Icon(Icons.notes_outlined),
                            hintText: 'Ej: Compra quincenal de víveres',
                          ),
                        ),
                        const SizedBox(height: 8),

                        if (initialData?['household'] != null)
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              isExpense ? '🏠 Compartir como Gasto del Hogar' : '🏠 Aporte al Fondo Común de la Casa',
                              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                            ),
                            value: isHome,
                            activeColor: isExpense ? AppColors.pastelCoral : AppColors.pastelMint,
                            onChanged: (v) => setM(() => isHome = v),
                          ),

                        if (isExpense) ...[
                          const Divider(height: 28),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('📦 Desglose de Productos', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                                  Text('Detalla cada producto de la boleta', style: TextStyle(fontSize: 11, color: Colors.grey)),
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
                            final expenseCats = allCategories.where((c) => c['type'] == 'EXPENSE').toList();

                            return Container(
                              margin: const EdgeInsets.only(bottom: 10),
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: Theme.of(ctx).scaffoldBackgroundColor.withOpacity(0.6),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(color: Colors.grey.withOpacity(0.15)),
                              ),
                              child: Column(
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: TextField(
                                          controller: TextEditingController(text: item['productName'])
                                            ..selection = TextSelection.collapsed(offset: (item['productName'] as String? ?? '').length),
                                          decoration: const InputDecoration(hintText: 'Producto (Ej: Leche Gloria 1L)', isDense: true, contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8)),
                                          onChanged: (v) => item['productName'] = v,
                                        ),
                                      ),
                                      IconButton(icon: const Icon(Icons.delete_outline, size: 20, color: AppColors.pastelCoral), onPressed: () => setM(() => items.removeAt(i))),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  Row(
                                    children: [
                                      Expanded(
                                        flex: 2,
                                        child: TextField(
                                          controller: TextEditingController(text: item['quantity'].toString())
                                            ..selection = TextSelection.collapsed(offset: item['quantity'].toString().length),
                                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                          decoration: const InputDecoration(labelText: 'Cant.', isDense: true, contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8)),
                                          onChanged: (v) {
                                            setM(() {
                                              item['quantity'] = double.tryParse(v) ?? 1.0;
                                              item['totalPrice'] = item['quantity'] * item['unitPrice'];
                                            });
                                          },
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        flex: 3,
                                        child: TextField(
                                          controller: TextEditingController(text: (item['unitPrice'] as double).toStringAsFixed(2))
                                            ..selection = TextSelection.collapsed(offset: (item['unitPrice'] as double).toStringAsFixed(2).length),
                                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                          decoration: const InputDecoration(labelText: 'P. Unit (S/)', isDense: true, contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8)),
                                          onChanged: (v) {
                                            setM(() {
                                              item['unitPrice'] = double.tryParse(v) ?? 0.0;
                                              item['totalPrice'] = item['quantity'] * item['unitPrice'];
                                            });
                                          },
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        flex: 3,
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
                                          decoration: BoxDecoration(color: AppColors.pastelSage.withOpacity(0.1), borderRadius: BorderRadius.circular(8)),
                                          child: Text('S/ ${(item['totalPrice'] as double).toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.bold, color: AppColors.pastelSage), textAlign: TextAlign.center),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  DropdownButtonFormField<int>(
                                    value: item['categoryId'] ?? selectedCat,
                                    isDense: true,
                                    decoration: const InputDecoration(labelText: 'Categoría del producto', contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8)),
                                    items: expenseCats.map((c) => DropdownMenuItem<int>(value: c['id'], child: Text(c['name'], style: const TextStyle(fontSize: 12)))).toList(),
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
                                label: Text('Aplicar suma de ítems al total (S/ ${calculateItemsTotal().toStringAsFixed(2)})'),
                              ),
                            ),
                        ],

                        const SizedBox(height: 18),

                        SizedBox(
                          width: double.infinity,
                          height: 50,
                          child: ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: isExpense ? AppColors.pastelSage : AppColors.pastelMint,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                            ),
                            onPressed: () async {
                              final a = double.tryParse(amtCtrl.text);
                              if (a != null && a > 0) {
                                await ApiService.createTransaction(
                                  accountId: selectedAcc,
                                  categoryId: selectedCat,
                                  amount: a,
                                  type: selectedType,
                                  date: DateTime.now().toIso8601String().split('T')[0],
                                  description: descCtrl.text,
                                  isHouseholdExpense: isHome,
                                  storeName: storeCtrl.text.isNotEmpty ? storeCtrl.text : null,
                                  locationAddress: addressCtrl.text.isNotEmpty ? addressCtrl.text : null,
                                  items: (isExpense && items.isNotEmpty) ? items : null,
                                );
                                Navigator.pop(ctx);
                                loadAll();
                              }
                            },
                            child: Text(isExpense ? 'Guardar Gasto' : 'Guardar Ingreso', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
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
    final accountTypes = (initialData?['accountTypes'] as List<dynamic>?) ?? [
      {'id': 1, 'name': 'Efectivo'},
      {'id': 2, 'name': 'Tarjeta de Débito'},
      {'id': 3, 'name': 'Tarjeta de Crédito'},
      {'id': 4, 'name': 'Cuenta de Ahorros'},
    ];

    final nameCtrl = TextEditingController(text: isEditing ? accountToEdit['name'] : '');
    final balCtrl = TextEditingController(text: isEditing ? accountToEdit['balance'].toString() : '0.00');
    int selectedTypeId = isEditing ? (accountToEdit['accountTypeId'] ?? accountTypes.first['id']) : accountTypes.first['id'];
    String selectedCurrency = isEditing ? (accountToEdit['currency'] ?? 'PEN') : 'PEN';
    bool isShared = isEditing ? (accountToEdit['isShared'] == true) : false;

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
              padding: EdgeInsets.only(top: 20, left: 20, right: 20, bottom: MediaQuery.of(ctx).viewInsets.bottom + 20),
              child: StatefulBuilder(
                builder: (ctx, setM) => Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(isEditing ? 'Editar Cuenta' : 'Nueva Cuenta', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
                    const SizedBox(height: 14),
                    TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Nombre de la cuenta', prefixIcon: Icon(Icons.credit_card_outlined))),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<int>(
                      value: selectedTypeId,
                      decoration: const InputDecoration(labelText: 'Tipo de Cuenta', prefixIcon: Icon(Icons.account_balance_outlined)),
                      items: accountTypes.map((t) => DropdownMenuItem<int>(value: t['id'], child: Text(t['name']))).toList(),
                      onChanged: (v) => setM(() => selectedTypeId = v!),
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      value: selectedCurrency,
                      decoration: const InputDecoration(labelText: 'Moneda', prefixIcon: Icon(Icons.monetization_on_outlined)),
                      items: const [
                        DropdownMenuItem(value: 'PEN', child: Text('Soles (PEN - S/)')),
                        DropdownMenuItem(value: 'USD', child: Text('Dólares (USD - \$)')),
                        DropdownMenuItem(value: 'EUR', child: Text('Euros (EUR - €)')),
                      ],
                      onChanged: (v) => setM(() => selectedCurrency = v!),
                    ),
                    if (!isEditing) ...[
                      const SizedBox(height: 8),
                      TextField(controller: balCtrl, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Saldo Inicial / Línea Total', prefixIcon: Icon(Icons.attach_money))),
                    ],
                    if (initialData?['household'] != null)
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('👥 Fondo Compartido del Hogar', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
                        value: isShared,
                        activeColor: AppColors.pastelSage,
                        onChanged: (v) => setM(() => isShared = v),
                      ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(backgroundColor: AppColors.pastelSage, foregroundColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
                        onPressed: () async {
                          if (nameCtrl.text.trim().isEmpty) return;
                          if (isEditing) {
                            await ApiService.updateAccount(accountId: accountToEdit['id'], name: nameCtrl.text.trim(), accountTypeId: selectedTypeId, currency: selectedCurrency, isSharedHousehold: isShared);
                          } else {
                            await ApiService.createAccount(name: nameCtrl.text.trim(), accountTypeId: selectedTypeId, initialBalance: double.tryParse(balCtrl.text) ?? 0.0, currency: selectedCurrency, isSharedHousehold: isShared);
                          }
                          Navigator.pop(ctx);
                          loadAll();
                        },
                        child: Text(isEditing ? 'Actualizar Cuenta' : 'Crear Cuenta', style: const TextStyle(fontWeight: FontWeight.bold)),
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
    final allCategories = (initialData?['categories'] as List<dynamic>?) ?? [];
    final assetCats = allCategories.where((c) => c['type'] == 'ASSET').toList();

    String selectedCategory = assetCats.isNotEmpty ? assetCats.first['name'] : 'Muebles y Decoración';
    bool isShared = true;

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
              padding: EdgeInsets.only(top: 20, left: 20, right: 20, bottom: MediaQuery.of(ctx).viewInsets.bottom + 20),
              child: StatefulBuilder(
                builder: (ctx, setM) => Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Registrar Bien o Patrimonio', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
                    const SizedBox(height: 12),
                    TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Nombre del bien (Ej: Cama King, Smart TV 55)', prefixIcon: Icon(Icons.inventory_2_outlined))),
                    const SizedBox(height: 8),
                    TextField(controller: priceCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Valor Estimado Actual (S/)', prefixIcon: Icon(Icons.attach_money))),
                    const SizedBox(height: 8),
                    TextField(controller: roomCtrl, decoration: const InputDecoration(labelText: 'Habitación / Ubicación (Ej: Dormitorio, Sala)', prefixIcon: Icon(Icons.room_preferences_outlined))),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      value: selectedCategory,
                      decoration: const InputDecoration(labelText: 'Tipo de Bien', prefixIcon: Icon(Icons.category_outlined)),
                      items: assetCats.map((t) => DropdownMenuItem<String>(value: t['name'] as String, child: Text(t['name']))).toList(),
                      onChanged: (v) => setM(() => selectedCategory = v!),
                    ),
                    const SizedBox(height: 8),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('👥 Bien compartido del Hogar', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                      value: isShared,
                      activeColor: AppColors.pastelSage,
                      onChanged: (v) => setM(() => isShared = v),
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(backgroundColor: AppColors.pastelSage, foregroundColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
                        onPressed: () async {
                          final p = double.tryParse(priceCtrl.text) ?? 0.0;
                          if (nameCtrl.text.isNotEmpty) {
                            await ApiService.createAsset(name: nameCtrl.text.trim(), category: selectedCategory, purchasePrice: p, currentEstimatedValue: p, roomLocation: roomCtrl.text.trim(), isSharedHousehold: isShared);
                            Navigator.pop(ctx);
                            loadAll();
                          }
                        },
                        child: const Text('Guardar Bien', style: TextStyle(fontWeight: FontWeight.bold)),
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
    final accounts = (initialData?['accounts'] as List<dynamic>?) ?? [];
    if (accounts.isEmpty) return;

    int accId = accounts.first['id'];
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
              padding: EdgeInsets.only(top: 20, left: 20, right: 20, bottom: MediaQuery.of(ctx).viewInsets.bottom + 20),
              child: StatefulBuilder(
                builder: (ctx, setM) => Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Nuevo Pago Fijo o Suscripción', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
                    const SizedBox(height: 12),
                    TextField(
                      controller: nameCtrl,
                      decoration: const InputDecoration(labelText: 'Servicio / Gasto Fijo', hintText: 'Ej: Netflix, Internet Fibra, Alquiler', prefixIcon: Icon(Icons.receipt_long_outlined)),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: TextField(
                            controller: amtCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: const InputDecoration(labelText: 'Monto Mensual', prefixIcon: Icon(Icons.attach_money)),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 2,
                          child: DropdownButtonFormField<String>(
                            value: selectedCurrency,
                            decoration: const InputDecoration(labelText: 'Moneda'),
                            items: const [
                              DropdownMenuItem(value: 'PEN', child: Text('Soles (S/)')),
                              DropdownMenuItem(value: 'USD', child: Text('USD (\$)')),
                              DropdownMenuItem(value: 'EUR', child: Text('EUR (€)')),
                            ],
                            onChanged: (v) => setM(() => selectedCurrency = v!),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: dayCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Día de vencimiento (1 al 31)', prefixIcon: Icon(Icons.calendar_today_outlined)),
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<int>(
                      value: accId,
                      decoration: const InputDecoration(labelText: 'Cuenta asociada al cobro', prefixIcon: Icon(Icons.credit_card)),
                      items: accounts.map((a) => DropdownMenuItem<int>(value: a['id'], child: Text(a['name']))).toList(),
                      onChanged: (v) => setM(() => accId = v!),
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(backgroundColor: AppColors.pastelSage, foregroundColor: Colors.white),
                        onPressed: () async {
                          final a = double.tryParse(amtCtrl.text) ?? 0.0;
                          final d = int.tryParse(dayCtrl.text) ?? 1;
                          if (nameCtrl.text.isNotEmpty && a > 0) {
                            await ApiService.createSubscription(
                              name: nameCtrl.text.trim(),
                              amount: a,
                              dueDay: d,
                              accountId: accId,
                              currency: selectedCurrency,
                              isSharedHousehold: true,
                            );
                            Navigator.pop(ctx);
                            loadAll();
                          }
                        },
                        child: const Text('Guardar Pago Fijo', style: TextStyle(fontWeight: FontWeight.bold)),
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
              padding: EdgeInsets.only(top: 20, left: 20, right: 20, bottom: MediaQuery.of(ctx).viewInsets.bottom + 20),
              child: StatefulBuilder(
                builder: (ctx, setM) => Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Nueva Meta de Ahorro', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
                    const SizedBox(height: 12),
                    TextField(
                      controller: nameCtrl,
                      decoration: const InputDecoration(labelText: 'Nombre de la Meta', hintText: 'Ej: Vacaciones Europa, Fondo Emergencia', prefixIcon: Icon(Icons.flag_outlined)),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: TextField(
                            controller: targetCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: const InputDecoration(labelText: 'Monto Objetivo', prefixIcon: Icon(Icons.attach_money)),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 2,
                          child: DropdownButtonFormField<String>(
                            value: selectedCurrency,
                            decoration: const InputDecoration(labelText: 'Moneda'),
                            items: const [
                              DropdownMenuItem(value: 'PEN', child: Text('Soles (S/)')),
                              DropdownMenuItem(value: 'USD', child: Text('USD (\$)')),
                              DropdownMenuItem(value: 'EUR', child: Text('EUR (€)')),
                            ],
                            onChanged: (v) => setM(() => selectedCurrency = v!),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: savedCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'Ahorro Inicial Acumulado', prefixIcon: Icon(Icons.savings_outlined)),
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(backgroundColor: AppColors.pastelMint, foregroundColor: Colors.white),
                        onPressed: () async {
                          final t = double.tryParse(targetCtrl.text) ?? 0.0;
                          final s = double.tryParse(savedCtrl.text) ?? 0.0;
                          if (nameCtrl.text.isNotEmpty && t > 0) {
                            await ApiService.createSavingsGoal(
                              name: nameCtrl.text.trim(),
                              targetAmount: t,
                              currentSavedAmount: s,
                              currency: selectedCurrency,
                              isSharedHousehold: true,
                            );
                            Navigator.pop(ctx);
                            loadAll();
                          }
                        },
                        child: const Text('Crear Meta', style: TextStyle(fontWeight: FontWeight.bold)),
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
              padding: EdgeInsets.only(top: 20, left: 20, right: 20, bottom: MediaQuery.of(ctx).viewInsets.bottom + 20),
              child: StatefulBuilder(
                builder: (ctx, setM) => Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Nueva Categoría', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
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
                      decoration: const InputDecoration(labelText: 'Tipo de Categoría', prefixIcon: Icon(Icons.category_outlined)),
                      items: const [
                        DropdownMenuItem(value: 'EXPENSE', child: Text('Gasto o Producto de Boleta (-)')),
                        DropdownMenuItem(value: 'INCOME', child: Text('Ingreso (+)')),
                        DropdownMenuItem(value: 'ASSET', child: Text('Tipo de Patrimonio / Bien (🛋️)')),
                      ],
                      onChanged: (v) => setM(() => selectedType = v!),
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(backgroundColor: AppColors.pastelSage, foregroundColor: Colors.white),
                        onPressed: () async {
                          if (nameCtrl.text.trim().isNotEmpty) {
                            await ApiService.createCategory(name: nameCtrl.text.trim(), type: selectedType);
                            Navigator.pop(ctx);
                            loadAll();
                          }
                        },
                        child: const Text('Guardar Categoría', style: TextStyle(fontWeight: FontWeight.bold)),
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
    final accounts = (initialData?['accounts'] as List<dynamic>?) ?? [];
    final categories = (initialData?['categories'] as List<dynamic>?) ?? [];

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
                        const Text('Filtros Avanzados', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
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

                    const Text('Tipo de Transacción', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.grey)),
                    const SizedBox(height: 6),
                    SegmentedButton<String>(
                      segments: const [
                        ButtonSegment(value: '', label: Text('Ambos')),
                        ButtonSegment(value: 'INCOME', label: Text('+ Ingresos')),
                        ButtonSegment(value: 'EXPENSE', label: Text('- Gastos')),
                      ],
                      selected: {currentType},
                      onSelectionChanged: (s) => setM(() => currentType = s.first),
                    ),
                    const SizedBox(height: 14),

                    const Text('Filtrar por Cuenta / Tarjeta', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.grey)),
                    const SizedBox(height: 6),
                    DropdownButtonFormField<int?>(
                      value: filterAccountId,
                      decoration: const InputDecoration(hintText: 'Todas las cuentas', isDense: true),
                      items: [
                        const DropdownMenuItem(value: null, child: Text('Todas las cuentas')),
                        ...accounts.map((a) => DropdownMenuItem<int?>(value: a['id'], child: Text(a['name']))),
                      ],
                      onChanged: (v) => setM(() => filterAccountId = v),
                    ),
                    const SizedBox(height: 14),

                    const Text('Filtrar por Categoría', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.grey)),
                    const SizedBox(height: 6),
                    DropdownButtonFormField<int?>(
                      value: filterCategoryId,
                      decoration: const InputDecoration(hintText: 'Todas las categorías', isDense: true),
                      items: [
                        const DropdownMenuItem(value: null, child: Text('Todas las categorías')),
                        ...categories.map((c) => DropdownMenuItem<int?>(value: c['id'], child: Text(c['name']))),
                      ],
                      onChanged: (v) => setM(() => filterCategoryId = v),
                    ),
                    const SizedBox(height: 20),

                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(backgroundColor: AppColors.pastelSage, foregroundColor: Colors.white),
                        onPressed: () {
                          Navigator.pop(ctx);
                          loadAll();
                        },
                        child: const Text('Aplicar Filtros', style: TextStyle(fontWeight: FontWeight.bold)),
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
        content: Text('¿Deseas eliminar "$name"? Se conservarán los movimientos pasados en el historial.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.pastelCoral, foregroundColor: Colors.white),
            onPressed: () async {
              Navigator.pop(ctx);
              await ApiService.deleteAccount(accountId);
              loadAll();
            },
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
  }

  // 9. MODAL INFORMACIÓN Y CÓDIGO DEL HOGAR
  void _showHouseholdInfoModal() {
    final household = initialData?['household'];
    if (household == null) return;

    final homeName = household['name'] ?? 'Mi Hogar';
    final inviteCode = household['inviteCode'] ?? 'CASA-0000';
    final role = household['role'] ?? 'MEMBER';

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Material(
            color: Theme.of(ctx).cardColor,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            child: Padding(
              padding: const EdgeInsets.all(26),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: AppColors.pastelLavender.withOpacity(0.18),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.home_outlined, size: 36, color: AppColors.pastelLavender),
                  ),
                  const SizedBox(height: 14),
                  Text(homeName, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 4),
                  Text('Rol: $role', style: const TextStyle(color: Colors.grey, fontSize: 12)),
                  const SizedBox(height: 20),

                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 20),
                    decoration: BoxDecoration(
                      color: Theme.of(ctx).scaffoldBackgroundColor,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: AppColors.pastelLavender.withOpacity(0.4)),
                    ),
                    child: Column(
                      children: [
                        const Text('CÓDIGO DE INVITACIÓN', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.grey, letterSpacing: 1)),
                        const SizedBox(height: 6),
                        SelectableText(
                          inviteCode,
                          style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900, letterSpacing: 3, color: AppColors.pastelLavender),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'Comparte este código con los miembros de tu familia para que puedan unirse al hogar al registrarse en la app.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                  const SizedBox(height: 22),

                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.pastelLavender,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      icon: const Icon(Icons.copy),
                      label: const Text('Copiar Código'),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: inviteCode));
                        Navigator.pop(ctx);
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            backgroundColor: AppColors.pastelMint,
                            content: Text('✅ Código $inviteCode copiado al portapapeles.'),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 8),

                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.chat_outlined),
                      label: const Text('Copiar Mensaje para WhatsApp'),
                      onPressed: () {
                        final message = '¡Hola! Únete a nuestro hogar "$homeName" en la app de Finanzas usando este código de invitación: $inviteCode';
                        Clipboard.setData(ClipboardData(text: message));
                        Navigator.pop(ctx);
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            backgroundColor: AppColors.pastelMint,
                            content: Text('📋 Mensaje para WhatsApp copiado al portapapeles.'),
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
                      Text('Registro de Diagnóstico', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const Text('Puedes guardar el archivo de texto en tu carpeta Descargas o copiar todo el contenido.', style: TextStyle(fontSize: 12, color: Colors.grey)),
                  const SizedBox(height: 16),

                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.pastelSage,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      icon: const Icon(Icons.download),
                      label: const Text('Guardar archivo en Descargas (Download)'),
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
                              content: Text('No se pudo guardar el archivo. Usa el botón de copiar.'),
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
                        Clipboard.setData(ClipboardData(text: ApiService.allLogs));
                        Navigator.pop(ctx);
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('📋 Registro completo copiado al portapapeles.')),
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