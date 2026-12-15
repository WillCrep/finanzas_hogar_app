import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import 'api_service.dart';
import 'local_db_service.dart';

class FinanceSyncService {
  static const _pageSize = 100;
  static const _resources = <_Resource>[
    _Resource(
      'account_types',
      'account-types',
      'accountTypes',
      'accountTypeId',
    ),
    _Resource('accounts', 'accounts', 'accounts', 'accountId'),
    _Resource('assets', 'assets', 'assets', 'assetId'),
    _Resource(
      'subscriptions',
      'subscriptions',
      'subscriptions',
      'subscriptionId',
    ),
    _Resource('transactions', 'transactions', 'transactions', 'transactionId'),
    _Resource(
      'personal_debts',
      'personal-debts',
      'personalDebts',
      'personalDebtId',
    ),
    _Resource(
      'savings_goals',
      'savings-goals',
      'savingsGoals',
      'savingsGoalId',
    ),
    _Resource(
      'household_expense_shares',
      'household-expense-shares',
      'householdExpenseShares',
      'expenseShareId',
    ),
    _Resource(
      'household_settlements',
      'household-settlements',
      'householdSettlements',
      'settlementId',
    ),
    _Resource(
      'card_payment_schedules',
      'card-payment-schedules',
      'cardPaymentSchedules',
      'cardPaymentScheduleId',
    ),
    _Resource(
      'transaction_methods',
      'transaction-methods',
      'transactionMethods',
      'transactionMethodId',
    ),
  ];

  static Future<List<Map<String, dynamic>>> listCloudHouseholds() async {
    final response = await ApiService.requestJson(
      method: 'GET',
      path: '/v1/households',
    );
    final rows = response['households'];
    if (rows is! List) {
      throw const FormatException('Respuesta inválida al consultar hogares.');
    }
    return rows.whereType<Map>().map((row) {
      final household = Map<String, dynamic>.from(row);
      if (household['householdId'] is! int ||
          household['name'] is! String ||
          household['role'] is! String) {
        throw const FormatException('El servicio devolvió un hogar inválido.');
      }
      return household;
    }).toList();
  }

  static Future<FinanceSyncReport> synchronize({
    required String localHouseholdId,
  }) async {
    final token = await ApiService.getToken();
    if (token == null || token.trim().isEmpty) {
      throw const ApiServiceException('Inicia sesión para sincronizar.');
    }
    final cloudUserId = await ApiService.getAuthenticatedUserId();
    final cloudHouseholdId = await LocalDbService.getLinkedCloudHouseholdId(
      localHouseholdId,
    );
    final linkedCloudUserId = await LocalDbService.getLinkedCloudUserId(
      localHouseholdId,
    );
    if (cloudHouseholdId == null) {
      throw StateError('Vincula el hogar local antes de sincronizar.');
    }
    if (linkedCloudUserId != cloudUserId) {
      throw StateError(
        'El hogar está vinculado a otra cuenta cloud. No se transferirán datos.',
      );
    }

    final downloaded = await _downloadAll(cloudHouseholdId, cloudUserId);
    final appliedCount = await _applyDownloaded(
      localHouseholdId,
      cloudHouseholdId,
      downloaded,
    );
    final uploadedCount = await _uploadPending(
      localHouseholdId,
      cloudHouseholdId,
      downloaded,
    );
    await _saveCursors(downloaded);
    return FinanceSyncReport(
      downloaded: appliedCount,
      uploaded: uploadedCount,
      synchronizedAt: DateTime.now(),
    );
  }

  static Future<_DownloadBatch> _downloadAll(
    int cloudHouseholdId,
    String cloudUserId,
  ) async {
    final database = await LocalDbService.db;
    final resources = <String, List<Map<String, dynamic>>>{};
    final cursors = <String, String>{};

    final memberScope = 'household:$cloudHouseholdId';
    final memberCursor = await _readCursor(
      database,
      'household-members',
      memberScope,
    );
    final members = await _downloadPages(
      path: '/v1/finance/households/$cloudHouseholdId/members',
      collection: 'members',
      cursor: memberCursor,
    );
    resources['household-members'] = members.records;
    cursors['household-members|$memberScope'] =
        members.cursor ?? memberCursor ?? _zeroVersion;

    final resourceScope = 'user:$cloudUserId:household:$cloudHouseholdId';
    for (final resource in _resources) {
      final scopeKey = resourceScope;
      final cursor = await _readCursor(database, resource.route, scopeKey);
      final result = await _downloadPages(
        path: '/v1/finance/${resource.route}',
        collection: resource.collection,
        cursor: cursor,
      );
      resources[resource.table] = result.records;
      cursors['${resource.route}|$scopeKey'] =
          result.cursor ?? cursor ?? _zeroVersion;
    }
    return _DownloadBatch(resources, cursors);
  }

  static Future<_PageResult> _downloadPages({
    required String path,
    required String collection,
    required String? cursor,
  }) async {
    final records = <Map<String, dynamic>>[];
    var page = 1;
    var hasMore = true;
    var latestVersion = cursor;
    while (hasMore) {
      final query = <String, String>{
        'page': '$page',
        'pageSize': '$_pageSize',
        'afterVersion': ?cursor,
      };
      final response = await ApiService.requestJson(
        method: 'GET',
        path: path,
        queryParameters: query,
      );
      final rows = response[collection];
      if (rows is! List || response['hasMore'] is! bool) {
        throw FormatException('Respuesta inválida para $collection.');
      }
      for (final item in rows) {
        if (item is! Map) {
          throw FormatException('Registro inválido en $collection.');
        }
        final record = Map<String, dynamic>.from(item);
        if (record['clientId'] is! String || record['version'] is! String) {
          throw FormatException('Versión o clientId inválido en $collection.');
        }
        records.add(record);
        latestVersion = _newerVersion(
          latestVersion,
          record['version'] as String,
        );
      }
      hasMore = response['hasMore'] as bool;
      final nextVersion = response['nextVersion'];
      if (cursor != null && nextVersion is String) {
        latestVersion = _newerVersion(latestVersion, nextVersion);
      }
      page++;
    }
    return _PageResult(records, latestVersion);
  }

  static Future<int> _applyDownloaded(
    String localHouseholdId,
    int cloudHouseholdId,
    _DownloadBatch batch,
  ) async {
    var count = 0;
    final database = await LocalDbService.db;
    count += await _applyMembers(
      database,
      localHouseholdId,
      batch.resources['household-members'] ?? const [],
    );
    final applyOrder = [
      'account_types',
      'accounts',
      'assets',
      'subscriptions',
      'transactions',
      'personal_debts',
      'transactions',
      'savings_goals',
      'household_expense_shares',
      'household_settlements',
      'card_payment_schedules',
      'transaction_methods',
    ];
    for (var index = 0; index < applyOrder.length; index++) {
      final table = applyOrder[index];
      final resource = _resources.firstWhere((entry) => entry.table == table);
      count += await _applyResource(
        database,
        resource,
        batch.resources[resource.table] ?? const [],
        localHouseholdId,
        cloudHouseholdId,
        countApplied:
            table != 'transactions' || applyOrder.indexOf(table) == index,
      );
    }
    return count;
  }

  static Future<int> _applyMembers(
    Database database,
    String localHouseholdId,
    List<Map<String, dynamic>> records,
  ) async {
    var applied = 0;
    await database.transaction((txn) async {
      await txn.update('sync_control', {'applyingRemote': 1}, where: 'id = 1');
      try {
        for (final record in records) {
          final clientId = record['clientId'] as String;
          final tombstones = await txn.query(
            'sync_tombstones',
            columns: ['clientId'],
            where: 'tableName = ? AND clientId = ?',
            whereArgs: ['household_members', clientId],
            limit: 1,
          );
          if (tombstones.isNotEmpty) continue;
          final existing = await txn.query(
            'household_members',
            where: 'householdId = ? AND cloudClientId = ?',
            whereArgs: [localHouseholdId, clientId],
            limit: 1,
          );
          Map<String, dynamic>? target = existing.isEmpty
              ? null
              : existing.first;
          if (record['isCurrentUser'] == true) {
            final owners = await txn.query(
              'household_members',
              where: 'householdId = ? AND isOwner = 1',
              whereArgs: [localHouseholdId],
              limit: 1,
            );
            if (owners.isNotEmpty) target = owners.first;
          }
          if (record['deletedAt'] != null) {
            if (target != null) {
              await txn.update(
                'household_members',
                {
                  'cloudVersion': record['version'],
                  'cloudDeletedAt': record['deletedAt'],
                  'isActive': 0,
                  'is_synced': 1,
                },
                where: 'id = ?',
                whereArgs: [target['id']],
              );
              applied++;
            }
            continue;
          }
          final values = <String, Object?>{
            'cloudClientId': clientId,
            'cloudVersion': record['version'],
            'cloudDeletedAt': null,
            'name': record['name'] as String,
            'role': record['role'] as String,
            'isActive': record['isActive'] == true ? 1 : 0,
            'is_synced': 1,
            'updatedAt': record['updatedAt'] as String,
          };
          if (target != null) {
            if (target['is_synced'] == 0) continue;
            if (record['isCurrentUser'] != true) {
              values['isOwner'] = 0;
            }
            await txn.update(
              'household_members',
              values,
              where: 'id = ?',
              whereArgs: [target['id']],
            );
          } else {
            final owners = record['isCurrentUser'] == true
                ? await txn.query(
                    'household_members',
                    columns: ['id'],
                    where: 'householdId = ? AND isOwner = 1',
                    whereArgs: [localHouseholdId],
                    limit: 1,
                  )
                : <Map<String, Object?>>[];
            final localId = owners.isNotEmpty
                ? owners.first['id'] as String
                : clientId;
            await txn.insert('household_members', {
              'id': localId,
              'householdId': localHouseholdId,
              'name': values['name'],
              'role': values['role'],
              'isOwner': record['isCurrentUser'] == true ? 1 : 0,
              'isActive': values['isActive'],
              'createdAt': values['updatedAt'],
              'updatedAt': values['updatedAt'],
              'is_synced': 1,
              'cloudClientId': clientId,
              'cloudVersion': record['version'],
            }, conflictAlgorithm: ConflictAlgorithm.ignore);
          }
          applied++;
        }
      } finally {
        await txn.update('sync_control', {
          'applyingRemote': 0,
        }, where: 'id = 1');
      }
    });
    return applied;
  }

  static Future<int> _applyResource(
    Database database,
    _Resource resource,
    List<Map<String, dynamic>> records,
    String localHouseholdId,
    int cloudHouseholdId, {
    bool countApplied = true,
  }) async {
    var applied = 0;
    await database.transaction((txn) async {
      await txn.update('sync_control', {'applyingRemote': 1}, where: 'id = 1');
      try {
        for (final record in records) {
          if (record['householdId'] != null &&
              record['householdId'] != cloudHouseholdId) {
            continue;
          }
          final clientId = record['clientId'] as String;
          final tombstones = await txn.query(
            'sync_tombstones',
            columns: ['clientId'],
            where: 'tableName = ? AND clientId = ?',
            whereArgs: [resource.table, clientId],
            limit: 1,
          );
          if (tombstones.isNotEmpty) continue;
          final existingRows = await txn.query(
            resource.table,
            where: 'cloudClientId = ?',
            whereArgs: [clientId],
            limit: 1,
          );
          var existing = existingRows.isEmpty ? null : existingRows.first;
          var matchingLocalType = false;
          if (existing == null && resource.table == 'account_types') {
            final matchingTypes = await txn.query(
              'account_types',
              where: 'cloudClientId IS NULL AND LOWER(name) = LOWER(?)',
              whereArgs: [record['name']],
              limit: 1,
            );
            if (matchingTypes.isNotEmpty) {
              existing = matchingTypes.first;
              matchingLocalType = true;
            }
          }
          if (record['deletedAt'] != null) {
            if (existing != null) {
              await txn.update(
                resource.table,
                {
                  'cloudVersion': record['version'],
                  'cloudDeletedAt': record['deletedAt'],
                  'is_synced': 1,
                },
                where: 'id = ?',
                whereArgs: [existing['id']],
              );
              if (countApplied) applied++;
            }
            continue;
          }
          if (existing != null &&
              existing['is_synced'] == 0 &&
              !matchingLocalType) {
            continue;
          }
          final values = await _toLocalValues(
            txn,
            resource,
            record,
            localHouseholdId,
            cloudHouseholdId,
          );
          values.addAll({
            'cloudClientId': clientId,
            'syncCloudId': record[resource.idProperty],
            'cloudVersion': record['version'],
            'cloudDeletedAt': null,
            'is_synced': 1,
          });
          if (existing == null) {
            await txn.insert(resource.table, values);
          } else {
            await txn.update(
              resource.table,
              values,
              where: 'id = ?',
              whereArgs: [existing['id']],
            );
          }
          if (countApplied) applied++;
        }
      } finally {
        await txn.update('sync_control', {
          'applyingRemote': 0,
        }, where: 'id = 1');
      }
    });
    return applied;
  }

  static Future<Map<String, Object?>> _toLocalValues(
    DatabaseExecutor txn,
    _Resource resource,
    Map<String, dynamic> record,
    String localHouseholdId,
    int cloudHouseholdId,
  ) async {
    final household = record['householdId'] == cloudHouseholdId
        ? localHouseholdId
        : null;
    switch (resource.table) {
      case 'account_types':
        return {'name': record['name'] as String};
      case 'accounts':
        final typeId = record['accountTypeId'] as int?;
        final localTypeId = typeId == null
            ? null
            : await _localIdForCloudMaybe(txn, 'account_types', typeId);
        return {
          'name': record['name'],
          'type': record['type'],
          'balance': record['balance'],
          'currency': record['currency'],
          'isShared': record['isShared'] == true ? 1 : 0,
          'ownerMemberId': await _localMemberId(
            txn,
            localHouseholdId,
            record['ownerMemberId'] as String?,
          ),
          'allowHouseholdPayments': record['allowHouseholdPayments'] == true
              ? 1
              : 0,
          'statementDay': record['statementDay'],
          'paymentDueDay': record['paymentDueDay'],
          'installmentInterestRate': record['installmentInterestRate'] ?? 0,
          'installmentTea': record['installmentTea'] ?? 0,
          'minimumPaymentPercentage': record['minimumPaymentPercentage'] ?? 0,
          'accountTypeId': localTypeId,
          'multiCurrency': record['multiCurrency'] == true ? 1 : 0,
          'availableForUse': record['availableForUse'] == true ? 1 : 0,
          'isPreferredForTransactions':
              record['isPreferredForTransactions'] == true ? 1 : 0,
        };
      case 'transactions':
        final accountId = await _requiredLocalIdForCloud(
          txn,
          'accounts',
          record['accountId'] as int,
        );
        final transferAccountId = record['transferAccountId'] as int?;
        final subscriptionId = record['subscriptionId'] as int?;
        final debtId = record['reimbursementDebtId'] as int?;
        return {
          'accountId': accountId,
          'categoryId': await _localCategoryId(
            txn,
            record['categoryName'] as String?,
            record['type'] as String,
          ),
          'category': record['categoryName'],
          'account': record['accountName'],
          'amount': record['amount'],
          'type': record['type'],
          'date': record['date'],
          'description': record['description'],
          'storeName': record['storeName'],
          'locationAddress': record['locationAddress'],
          'latitude': record['latitude'],
          'longitude': record['longitude'],
          'paidBy': record['paidBy'],
          'householdId': household,
          'memberId': await _localMemberId(
            txn,
            localHouseholdId,
            record['memberId'] as String?,
          ),
          'currency': record['currency'] ?? 'PEN',
          'isHousehold': record['isHousehold'] == true ? 1 : 0,
          'isHouseholdShared': record['isHouseholdShared'] == true ? 1 : 0,
          'itemsJson': record['items'] == null
              ? null
              : jsonEncode(record['items']),
          'installmentPlanId': record['installmentPlanId'],
          'installmentTotal': record['installmentTotal'],
          'installmentPaid': record['installmentPaid'] ?? 0,
          'installmentAmount': record['installmentAmount'],
          'installmentOriginalAmount': record['installmentOriginalAmount'],
          'installmentCurrency': record['installmentCurrency'],
          'installmentStartDate': record['installmentStartDate'],
          'installmentTea': record['installmentTea'],
          'installmentPrincipalRemaining':
              record['installmentPrincipalRemaining'],
          'transactionMethod': record['transactionMethod'],
          'transferId': record['transferId'],
          'transferAccountId': transferAccountId == null
              ? null
              : await _requiredLocalIdForCloud(
                  txn,
                  'accounts',
                  transferAccountId,
                ),
          'accountAmount': record['accountAmount'],
          'exchangeRate': record['exchangeRate'],
          'exchangeRateSource': record['exchangeRateSource'],
          'exchangeRateProvider': record['exchangeRateProvider'],
          'exchangeRateDate': record['exchangeRateDate'],
          'subscriptionId': subscriptionId == null
              ? null
              : await _requiredLocalIdForCloud(
                  txn,
                  'subscriptions',
                  subscriptionId,
                ),
          'subscriptionDueDate': record['subscriptionDueDate'],
          'reimbursementDebtId': debtId == null
              ? null
              : await _requiredLocalIdForCloud(txn, 'personal_debts', debtId),
        };
      case 'assets':
        return {
          'name': record['name'],
          'category': record['category'],
          'purchasePrice': record['purchasePrice'],
          'currentEstimatedValue': record['currentEstimatedValue'],
          'roomLocation': record['roomLocation'],
          'categoriesJson': record['categoriesJson'],
          'customCategory': record['customCategory'],
          'warrantyExpirationDate': record['warrantyExpirationDate'],
          'isShared': record['isShared'] == true ? 1 : 0,
        };
      case 'subscriptions':
        return {
          'name': record['name'],
          'amount': record['amount'],
          'amountType': record['amountType'],
          'currency': record['currency'],
          'dueDay': record['dueDay'],
          'accountId': await _requiredLocalIdForCloud(
            txn,
            'accounts',
            record['accountId'] as int,
          ),
          'accountName': record['accountName'],
          'autoPayment': record['autoPayment'] == true ? 1 : 0,
          'categoryId': await _localCategoryId(
            txn,
            record['categoryName'] as String?,
            'EXPENSE',
          ),
          'categoryName': record['categoryName'],
          'nextAutomaticDate': record['nextAutomaticDate'],
          'reminderEnabled': record['reminderEnabled'] == true ? 1 : 0,
          'reminderDaysBefore': record['reminderDaysBefore'] ?? 5,
          'isShared': record['isShared'] == true ? 1 : 0,
        };
      case 'personal_debts':
        return {
          'title': record['title'],
          'direction': record['direction'],
          'creditorName': record['creditorName'],
          'accountId': record['accountId'] == null
              ? null
              : await _requiredLocalIdForCloud(
                  txn,
                  'accounts',
                  record['accountId'] as int,
                ),
          'expenseTransactionId': record['expenseTransactionId'] == null
              ? null
              : await _requiredLocalIdForCloud(
                  txn,
                  'transactions',
                  record['expenseTransactionId'] as int,
                ),
          'amount': record['amount'],
          'paidAmount': record['paidAmount'] ?? 0,
          'currency': record['currency'],
          'dueDate': record['dueDate'],
          'note': record['note'],
          'status': record['status'],
        };
      case 'savings_goals':
        final accountIds = record['accountIds'];
        final parsedIds = accountIds is String
            ? jsonDecode(accountIds)
            : accountIds;
        if (parsedIds != null && parsedIds is! List) {
          throw const FormatException('Lista de cuentas cloud inválida.');
        }
        final ids = parsedIds == null
            ? <int>[]
            : (parsedIds as List<dynamic>).whereType<int>().toList();
        final localIds = <int>[];
        for (final id in ids) {
          localIds.add(await _requiredLocalIdForCloud(txn, 'accounts', id));
        }
        return {
          'name': record['name'],
          'targetAmount': record['targetAmount'],
          'currentSavedAmount': record['currentSavedAmount'],
          'currency': record['currency'],
          'accountIds': jsonEncode(localIds),
          'isShared': record['isShared'] == true ? 1 : 0,
        };
      case 'household_expense_shares':
        return {
          'transactionId': await _requiredLocalIdForCloud(
            txn,
            'transactions',
            record['transactionId'] as int,
          ),
          'householdId': localHouseholdId,
          'memberId': await _localMemberId(
            txn,
            localHouseholdId,
            record['memberId'] as String?,
          ),
          'amount': record['amount'],
        };
      case 'household_settlements':
        return {
          'householdId': localHouseholdId,
          'fromMemberId': await _localMemberId(
            txn,
            localHouseholdId,
            record['fromMemberId'] as String?,
          ),
          'toMemberId': await _localMemberId(
            txn,
            localHouseholdId,
            record['toMemberId'] as String?,
          ),
          'registeredByMemberId': await _localMemberId(
            txn,
            localHouseholdId,
            record['registeredByMemberId'] as String?,
          ),
          'amount': record['amount'],
          'date': record['date'],
          'note': record['note'],
          'expenseTransactionId': record['expenseTransactionId'] == null
              ? null
              : await _requiredLocalIdForCloud(
                  txn,
                  'transactions',
                  record['expenseTransactionId'] as int,
                ),
          'incomeTransactionId': record['incomeTransactionId'] == null
              ? null
              : await _requiredLocalIdForCloud(
                  txn,
                  'transactions',
                  record['incomeTransactionId'] as int,
                ),
        };
      case 'card_payment_schedules':
        return {
          'accountId': await _requiredLocalIdForCloud(
            txn,
            'accounts',
            record['accountId'] as int,
          ),
          'billingMonth': record['billingMonth'],
          'statementDate': record['statementDate'],
          'paymentDueDate': record['paymentDueDate'],
          'minimumPaymentAmount': record['minimumPaymentAmount'],
        };
      case 'transaction_methods':
        return {
          'name': record['name'],
          'appliesTo': record['appliesTo'],
          'isDefault': record['isDefault'] == true ? 1 : 0,
          'isPreferred': record['isPreferred'] == true ? 1 : 0,
        };
      default:
        throw StateError('Recurso de sincronización desconocido.');
    }
  }

  static Future<int> _uploadPending(
    String localHouseholdId,
    int cloudHouseholdId,
    _DownloadBatch downloaded,
  ) async {
    var uploaded = 0;
    final memberPath = '/v1/finance/households/$cloudHouseholdId/members';
    final database = await LocalDbService.db;
    final localMembers = await database.query(
      'household_members',
      where: 'householdId = ?',
      whereArgs: [localHouseholdId],
    );
    for (final member in localMembers) {
      if (member['is_synced'] == 1 && member['cloudClientId'] != null) {
        continue;
      }
      final clientId =
          member['cloudClientId'] as String? ?? member['id'] as String;
      final body = <String, dynamic>{
        'clientId': clientId,
        'name': member['name'],
        'role': member['role'],
        'isOwner': member['isOwner'] == 1,
        'isActive': member['isActive'] == 1,
        if (member['cloudVersion'] is String) 'version': member['cloudVersion'],
      };
      final response = await ApiService.requestJson(
        method: 'POST',
        path: memberPath,
        body: body,
      );
      await database.transaction((txn) async {
        await txn.update('sync_control', {
          'applyingRemote': 1,
        }, where: 'id = 1');
        try {
          await txn.update(
            'household_members',
            {
              'cloudClientId': response['clientId'] as String,
              'cloudVersion': response['version'] as String,
              'cloudDeletedAt': response['deletedAt'],
              'is_synced': 1,
              'updatedAt': response['updatedAt'] as String,
            },
            where: 'id = ?',
            whereArgs: [member['id']],
          );
        } finally {
          await txn.update('sync_control', {
            'applyingRemote': 0,
          }, where: 'id = 1');
        }
      });
      uploaded++;
    }

    final newlyCreatedDebtIds = (await database.query(
      'personal_debts',
      columns: ['id'],
      where: 'syncCloudId IS NULL',
    )).map((row) => row['id'] as int).toSet();

    for (final resource in _resources) {
      uploaded += await _uploadResource(
        database,
        resource,
        localHouseholdId,
        cloudHouseholdId,
      );
    }
    if (newlyCreatedDebtIds.isNotEmpty) {
      final transactions = await database.query(
        'transactions',
        columns: ['id', 'reimbursementDebtId'],
      );
      final relatedTransactionIds = transactions
          .where(
            (row) => newlyCreatedDebtIds.contains(row['reimbursementDebtId']),
          )
          .map((row) => row['id'] as int)
          .toSet();
      if (relatedTransactionIds.isNotEmpty) {
        uploaded += await _uploadResource(
          database,
          _resources.firstWhere((entry) => entry.table == 'transactions'),
          localHouseholdId,
          cloudHouseholdId,
          forceLocalIds: relatedTransactionIds,
        );
      }
    }
    uploaded += await _uploadTombstones(database, cloudHouseholdId, downloaded);
    return uploaded;
  }

  static Future<int> _uploadResource(
    Database database,
    _Resource resource,
    String localHouseholdId,
    int cloudHouseholdId, {
    Set<int> forceLocalIds = const {},
  }) async {
    final rows = await database.query(resource.table, orderBy: 'id ASC');
    var uploaded = 0;
    for (final row in rows) {
      if (resource.table == 'account_types' && (row['id'] as int) <= 5) {
        continue;
      }
      if (resource.table == 'transaction_methods' && row['isDefault'] == 1) {
        continue;
      }
      final pending = row['is_synced'] != 1 || row['cloudClientId'] == null;
      if (!pending && !forceLocalIds.contains(row['id'])) continue;

      final isHouseholdRecord = _isHouseholdRecord(resource.table, row);
      final recordHouseholdId = _localHouseholdIdFor(resource.table, row);
      if (isHouseholdRecord &&
          recordHouseholdId != null &&
          recordHouseholdId != localHouseholdId) {
        continue;
      }
      final clientId =
          row['cloudClientId'] as String? ?? LocalDbService.newSyncClientId();
      if (row['cloudClientId'] == null) {
        await database.update(
          resource.table,
          {'cloudClientId': clientId, 'is_synced': 0},
          where: 'id = ?',
          whereArgs: [row['id']],
        );
      }
      final body = await _toCloudBody(
        database,
        resource,
        row,
        localHouseholdId,
        cloudHouseholdId,
        clientId,
      );
      if (row['cloudVersion'] is String) {
        body['version'] = row['cloudVersion'];
      }
      final response = await ApiService.requestJson(
        method: 'POST',
        path: '/v1/finance/${resource.route}',
        body: body,
      );
      await database.transaction((txn) async {
        await txn.update('sync_control', {
          'applyingRemote': 1,
        }, where: 'id = 1');
        try {
          await txn.update(
            resource.table,
            {
              'cloudClientId': response['clientId'] as String,
              'syncCloudId': response[resource.idProperty] as int,
              'cloudVersion': response['version'] as String,
              'cloudDeletedAt': response['deletedAt'],
              'is_synced': 1,
            },
            where: 'id = ?',
            whereArgs: [row['id']],
          );
        } finally {
          await txn.update('sync_control', {
            'applyingRemote': 0,
          }, where: 'id = 1');
        }
      });
      uploaded++;
    }
    return uploaded;
  }

  static Future<int> _uploadTombstones(
    Database database,
    int cloudHouseholdId,
    _DownloadBatch downloaded,
  ) async {
    final tombstones = await database.query(
      'sync_tombstones',
      orderBy: 'createdAt ASC',
    );
    for (final tombstone in tombstones) {
      final table = tombstone['tableName'] as String;
      final clientId = tombstone['clientId'] as String;
      var version = tombstone['version'] as String?;
      if (version == null) {
        final downloadedRecords = table == 'household_members'
            ? downloaded.resources['household-members'] ?? const []
            : downloaded.resources[table] ?? const [];
        final matching = downloadedRecords.where(
          (record) => record['clientId'] == clientId,
        );
        if (matching.isNotEmpty) {
          version = matching.first['version'] as String?;
        }
      }
      if (version == null) {
        throw StateError(
          'No se pudo resolver la versión del borrado pendiente ($table).',
        );
      }
      final path = switch (table) {
        'accounts' || 'transactions' => '/v1/finance/$table/$clientId',
        'household_members' =>
          '/v1/finance/households/$cloudHouseholdId/members/$clientId',
        _ => '/v1/finance/${_routeForTable(table)}/$clientId',
      };
      try {
        await ApiService.requestJson(
          method: 'DELETE',
          path: path,
          body: {'version': version},
        );
      } on ApiServiceException catch (error) {
        if (error.statusCode != 404) rethrow;
      }
      await database.delete(
        'sync_tombstones',
        where: 'tableName = ? AND clientId = ?',
        whereArgs: [table, clientId],
      );
    }
    return tombstones.length;
  }

  static String _routeForTable(String table) {
    return _resources.firstWhere((resource) => resource.table == table).route;
  }

  static Future<Map<String, dynamic>> _toCloudBody(
    DatabaseExecutor db,
    _Resource resource,
    Map<String, dynamic> row,
    String localHouseholdId,
    int cloudHouseholdId,
    String clientId,
  ) async {
    final shared = _isSharedRow(resource.table, row);
    final cloudHousehold = shared ? cloudHouseholdId : null;
    switch (resource.table) {
      case 'account_types':
        return {'clientId': clientId, 'name': row['name']};
      case 'accounts':
        final localTypeId = row['accountTypeId'] as int?;
        final accountTypeId = localTypeId == null
            ? null
            : await _cloudIdForLocalMaybe(db, 'account_types', localTypeId);
        return {
          'clientId': clientId,
          'householdId': cloudHousehold,
          'name': row['name'],
          'type': row['type'],
          'balance': row['balance'],
          'currency': row['currency'],
          'isShared': shared,
          'ownerMemberId': shared
              ? null
              : await _cloudMemberId(
                  db,
                  localHouseholdId,
                  row['ownerMemberId'] as String?,
                ),
          'allowHouseholdPayments': row['allowHouseholdPayments'] == 1,
          'statementDay': row['statementDay'],
          'paymentDueDay': row['paymentDueDay'],
          'installmentInterestRate': row['installmentInterestRate'] ?? 0,
          'installmentTea': row['installmentTea'] ?? 0,
          'minimumPaymentPercentage': row['minimumPaymentPercentage'] ?? 0,
          'accountTypeId': accountTypeId,
          'accountTypeName': row['type'],
          'multiCurrency': row['multiCurrency'] == 1,
          'availableForUse': row['availableForUse'] != 0,
          'isPreferredForTransactions': row['isPreferredForTransactions'] == 1,
        };
      case 'transactions':
        final householdTransaction = row['isHousehold'] == 1;
        if (householdTransaction && cloudHousehold == null) {
          throw StateError(
            'Vincula el hogar antes de sincronizar sus movimientos.',
          );
        }
        final accountId = await _cloudIdForLocal(
          db,
          'accounts',
          row['accountId'] as int,
        );
        final transferId = row['transferAccountId'] as int?;
        final subscriptionId = row['subscriptionId'] as int?;
        final debtId = row['reimbursementDebtId'] as int?;
        return {
          'clientId': clientId,
          'householdId': householdTransaction ? cloudHouseholdId : null,
          'accountId': accountId,
          'categoryId': null,
          'categoryName': row['category'],
          'accountName': row['account'],
          'amount': row['amount'],
          'type': row['type'],
          'date': row['date'],
          'description': row['description'],
          'storeName': row['storeName'],
          'locationAddress': row['locationAddress'],
          'latitude': row['latitude'],
          'longitude': row['longitude'],
          'paidBy': row['paidBy'],
          'memberId': householdTransaction
              ? await _cloudMemberId(
                  db,
                  localHouseholdId,
                  row['memberId'] as String?,
                )
              : null,
          'currency': row['currency'] ?? 'PEN',
          'isHousehold': householdTransaction,
          'isHouseholdShared': row['isHouseholdShared'] == 1,
          'items': row['itemsJson'] == null
              ? null
              : jsonDecode(row['itemsJson'] as String),
          'installmentPlanId': row['installmentPlanId'],
          'installmentTotal': row['installmentTotal'],
          'installmentPaid': row['installmentPaid'] ?? 0,
          'installmentAmount': row['installmentAmount'],
          'installmentOriginalAmount': row['installmentOriginalAmount'],
          'installmentCurrency': row['installmentCurrency'],
          'installmentStartDate': row['installmentStartDate'],
          'installmentTea': row['installmentTea'],
          'installmentPrincipalRemaining': row['installmentPrincipalRemaining'],
          'transactionMethod': row['transactionMethod'],
          'transferId': row['transferId'],
          'transferAccountId': transferId == null
              ? null
              : await _cloudIdForLocal(db, 'accounts', transferId),
          'accountAmount': row['accountAmount'],
          'exchangeRate': row['exchangeRate'],
          'exchangeRateSource': row['exchangeRateSource'],
          'exchangeRateProvider': row['exchangeRateProvider'],
          'exchangeRateDate': row['exchangeRateDate'],
          'subscriptionId': subscriptionId == null
              ? null
              : await _cloudIdForLocal(db, 'subscriptions', subscriptionId),
          'subscriptionDueDate': row['subscriptionDueDate'],
          'reimbursementDebtId': debtId == null
              ? null
              : await _cloudIdForLocalMaybe(db, 'personal_debts', debtId),
        };
      case 'assets':
        return {
          'clientId': clientId,
          'householdId': cloudHousehold,
          'name': row['name'],
          'category': row['category'],
          'purchasePrice': row['purchasePrice'],
          'currentEstimatedValue': row['currentEstimatedValue'],
          'roomLocation': row['roomLocation'],
          'categoriesJson': row['categoriesJson'],
          'customCategory': row['customCategory'],
          'warrantyExpirationDate': row['warrantyExpirationDate'],
          'isShared': shared,
        };
      case 'subscriptions':
        return {
          'clientId': clientId,
          'householdId': cloudHousehold,
          'name': row['name'],
          'amount': row['amount'],
          'amountType': row['amountType'] ?? 'FIXED',
          'currency': row['currency'] ?? 'PEN',
          'dueDay': row['dueDay'],
          'accountId': await _cloudIdForLocal(
            db,
            'accounts',
            row['accountId'] as int,
          ),
          'accountName': row['accountName'],
          'autoPayment': row['autoPayment'] == 1,
          'categoryId': null,
          'categoryName': row['categoryName'],
          'nextAutomaticDate': row['nextAutomaticDate'],
          'reminderEnabled': row['reminderEnabled'] != 0,
          'reminderDaysBefore': row['reminderDaysBefore'] ?? 5,
          'isShared': shared,
        };
      case 'personal_debts':
        final accountId = row['accountId'] as int?;
        final transactionId = row['expenseTransactionId'] as int?;
        return {
          'clientId': clientId,
          'title': row['title'],
          'direction': row['direction'],
          'creditorName': row['creditorName'],
          'accountId': accountId == null
              ? null
              : await _cloudIdForLocal(db, 'accounts', accountId),
          'expenseTransactionId': transactionId == null
              ? null
              : await _cloudIdForLocal(db, 'transactions', transactionId),
          'amount': row['amount'],
          'paidAmount': row['paidAmount'] ?? 0,
          'currency': row['currency'] ?? 'PEN',
          'dueDate': row['dueDate'],
          'note': row['note'],
          'status': row['status'] ?? 'OPEN',
        };
      case 'savings_goals':
        final localAccountIds = row['accountIds'] == null
            ? <int>[]
            : (jsonDecode(row['accountIds'] as String) as List<dynamic>)
                  .whereType<int>()
                  .toList();
        final cloudAccountIds = <int>[];
        for (final accountId in localAccountIds) {
          cloudAccountIds.add(
            await _cloudIdForLocal(db, 'accounts', accountId),
          );
        }
        return {
          'clientId': clientId,
          'householdId': cloudHousehold,
          'name': row['name'],
          'targetAmount': row['targetAmount'],
          'currentSavedAmount': row['currentSavedAmount'],
          'currency': row['currency'] ?? 'PEN',
          'accountIds': cloudAccountIds,
          'isShared': shared,
        };
      case 'household_expense_shares':
        final transactionId = row['transactionId'] as int;
        final transactionRows = await db.query(
          'transactions',
          columns: ['householdId'],
          where: 'id = ?',
          whereArgs: [transactionId],
          limit: 1,
        );
        if (transactionRows.isEmpty ||
            transactionRows.first['householdId'] != localHouseholdId) {
          throw StateError('El reparto no pertenece al hogar vinculado.');
        }
        return {
          'clientId': clientId,
          'householdId': cloudHouseholdId,
          'transactionId': await _cloudIdForLocal(
            db,
            'transactions',
            transactionId,
          ),
          'memberId': await _cloudMemberId(
            db,
            localHouseholdId,
            row['memberId'] as String?,
          ),
          'amount': row['amount'],
        };
      case 'household_settlements':
        if (row['householdId'] != localHouseholdId) {
          throw StateError('La liquidación no pertenece al hogar vinculado.');
        }
        final expenseId = row['expenseTransactionId'] as int?;
        final incomeId = row['incomeTransactionId'] as int?;
        return {
          'clientId': clientId,
          'householdId': cloudHouseholdId,
          'fromMemberId': await _cloudMemberId(
            db,
            localHouseholdId,
            row['fromMemberId'] as String?,
          ),
          'toMemberId': await _cloudMemberId(
            db,
            localHouseholdId,
            row['toMemberId'] as String?,
          ),
          'registeredByMemberId': await _cloudMemberId(
            db,
            localHouseholdId,
            row['registeredByMemberId'] as String?,
          ),
          'amount': row['amount'],
          'date': row['date'],
          'note': row['note'],
          'expenseTransactionId': expenseId == null
              ? null
              : await _cloudIdForLocal(db, 'transactions', expenseId),
          'incomeTransactionId': incomeId == null
              ? null
              : await _cloudIdForLocal(db, 'transactions', incomeId),
        };
      case 'card_payment_schedules':
        final accountId = row['accountId'] as int;
        return {
          'clientId': clientId,
          'householdId': await _accountCloudHousehold(
            db,
            accountId,
            cloudHouseholdId,
          ),
          'accountId': await _cloudIdForLocal(db, 'accounts', accountId),
          'billingMonth': row['billingMonth'],
          'statementDate': row['statementDate'],
          'paymentDueDate': row['paymentDueDate'],
          'minimumPaymentAmount': row['minimumPaymentAmount'],
        };
      case 'transaction_methods':
        return {
          'clientId': clientId,
          'name': row['name'],
          'appliesTo': row['appliesTo'],
          'isDefault': row['isDefault'] == 1,
          'isPreferred': row['isPreferred'] == 1,
        };
      default:
        throw StateError('Recurso de sincronización desconocido.');
    }
  }

  static Future<void> _saveCursors(_DownloadBatch batch) async {
    final database = await LocalDbService.db;
    await database.transaction((txn) async {
      for (final entry in batch.cursors.entries) {
        final parts = entry.key.split('|');
        await txn.insert('sync_cursors', {
          'resource': parts[0],
          'scopeKey': parts[1],
          'version': entry.value,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
  }

  static Future<String?> _readCursor(
    DatabaseExecutor db,
    String resource,
    String scopeKey,
  ) async {
    final rows = await db.query(
      'sync_cursors',
      columns: ['version'],
      where: 'resource = ? AND scopeKey = ?',
      whereArgs: [resource, scopeKey],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['version'] as String?;
  }

  static Future<int> _requiredLocalIdForCloud(
    DatabaseExecutor db,
    String table,
    int cloudId,
  ) async {
    final rows = await db.query(
      table,
      columns: ['id'],
      where: 'syncCloudId = ?',
      whereArgs: [cloudId],
      limit: 1,
    );
    if (rows.isEmpty) {
      throw StateError('Falta sincronizar una dependencia de $table.');
    }
    return rows.first['id'] as int;
  }

  static Future<int> _cloudIdForLocal(
    DatabaseExecutor db,
    String table,
    int localId,
  ) async {
    final rows = await db.query(
      table,
      columns: ['syncCloudId'],
      where: 'id = ?',
      whereArgs: [localId],
      limit: 1,
    );
    final cloudId = rows.isEmpty ? null : rows.first['syncCloudId'] as int?;
    if (cloudId == null) {
      throw StateError('Primero sincroniza el registro relacionado en $table.');
    }
    return cloudId;
  }

  static Future<int?> _cloudIdForLocalMaybe(
    DatabaseExecutor db,
    String table,
    int localId,
  ) async {
    final rows = await db.query(
      table,
      columns: ['syncCloudId'],
      where: 'id = ?',
      whereArgs: [localId],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['syncCloudId'] as int?;
  }

  static Future<String?> _cloudMemberId(
    DatabaseExecutor db,
    String householdId,
    String? localMemberId,
  ) async {
    if (localMemberId == null) return null;
    final rows = await db.query(
      'household_members',
      columns: ['cloudClientId'],
      where: 'id = ? AND householdId = ?',
      whereArgs: [localMemberId, householdId],
      limit: 1,
    );
    final cloudId = rows.isEmpty
        ? null
        : rows.first['cloudClientId'] as String?;
    if (cloudId == null) {
      throw StateError('Primero sincroniza los perfiles del hogar.');
    }
    return cloudId;
  }

  static Future<String?> _localMemberId(
    DatabaseExecutor db,
    String householdId,
    String? cloudMemberId,
  ) async {
    if (cloudMemberId == null) return null;
    final rows = await db.query(
      'household_members',
      columns: ['id'],
      where: 'householdId = ? AND cloudClientId = ?',
      whereArgs: [householdId, cloudMemberId],
      limit: 1,
    );
    if (rows.isEmpty) {
      throw StateError('Falta sincronizar un perfil del hogar.');
    }
    return rows.first['id'] as String;
  }

  static Future<int?> _localCategoryId(
    DatabaseExecutor db,
    String? name,
    String type,
  ) async {
    if (name == null || name.isEmpty) return null;
    final rows = await db.query(
      'categories',
      columns: ['id'],
      where: 'LOWER(name) = LOWER(?) AND type = ?',
      whereArgs: [name, type],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['id'] as int?;
  }

  static Future<int?> _localIdForCloudMaybe(
    DatabaseExecutor db,
    String table,
    int cloudId,
  ) async {
    final rows = await db.query(
      table,
      columns: ['id'],
      where: 'syncCloudId = ?',
      whereArgs: [cloudId],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['id'] as int?;
  }

  static Future<int?> _accountCloudHousehold(
    DatabaseExecutor db,
    int localAccountId,
    int cloudHouseholdId,
  ) async {
    final rows = await db.query(
      'accounts',
      columns: ['isShared'],
      where: 'id = ?',
      whereArgs: [localAccountId],
      limit: 1,
    );
    if (rows.isEmpty) throw StateError('No se encontró la cuenta relacionada.');
    return rows.first['isShared'] == 1 ? cloudHouseholdId : null;
  }

  static bool _isHouseholdRecord(String table, Map<String, dynamic> row) {
    return switch (table) {
      'accounts' ||
      'assets' ||
      'subscriptions' ||
      'savings_goals' => row['isShared'] == 1,
      'transactions' => row['isHousehold'] == 1,
      'household_expense_shares' || 'household_settlements' => true,
      'card_payment_schedules' => false,
      _ => false,
    };
  }

  static bool _isSharedRow(String table, Map<String, dynamic> row) {
    return switch (table) {
      'accounts' ||
      'assets' ||
      'subscriptions' ||
      'savings_goals' => row['isShared'] == 1,
      _ => false,
    };
  }

  static String? _localHouseholdIdFor(String table, Map<String, dynamic> row) {
    return switch (table) {
      'transactions' => row['householdId'] as String?,
      'household_expense_shares' ||
      'household_settlements' => row['householdId'] as String?,
      _ => null,
    };
  }

  static String _newerVersion(String? current, String candidate) {
    final right = base64Decode(candidate);
    if (right.length != 8) {
      throw const FormatException('Versión rowversion inválida.');
    }
    if (current == null) return candidate;
    final left = base64Decode(current);
    if (left.length != 8) {
      throw const FormatException('Cursor rowversion inválido.');
    }
    for (var index = 0; index < left.length; index++) {
      if (right[index] > left[index]) return candidate;
      if (right[index] < left[index]) return current;
    }
    return current;
  }

  static const _zeroVersion = 'AAAAAAAAAAA=';
}

class _Resource {
  const _Resource(this.table, this.route, this.collection, this.idProperty);

  final String table;
  final String route;
  final String collection;
  final String idProperty;
}

class _PageResult {
  const _PageResult(this.records, this.cursor);

  final List<Map<String, dynamic>> records;
  final String? cursor;
}

class _DownloadBatch {
  const _DownloadBatch(this.resources, this.cursors);

  final Map<String, List<Map<String, dynamic>>> resources;
  final Map<String, String> cursors;
}

class FinanceSyncReport {
  const FinanceSyncReport({
    required this.downloaded,
    required this.uploaded,
    required this.synchronizedAt,
  });

  final int downloaded;
  final int uploaded;
  final DateTime synchronizedAt;
}
