import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/notion_asset_import_row.dart';
import 'automatic_payment_schedule.dart';
import 'card_debt_settlement_service.dart';
import 'exchange_rate_service.dart';
import 'household_debt_service.dart';

class LocalDbService {
  static Database? _db;
  static bool _isCreditAccount(Map<String, dynamic> account) {
    final type = (account['type'] as String? ?? '').toLowerCase();
    final name = (account['name'] as String? ?? '').toLowerCase();
    return type.contains('crédito') ||
        type.contains('credito') ||
        type.contains('credit') ||
        name.contains('tarjeta') ||
        name.contains('crédito') ||
        name.contains('credito');
  }

  static const _defaultCategories = [
    ('Sueldo', 'INCOME'),
    ('Ventas', 'INCOME'),
    ('Freelance', 'INCOME'),
    ('Inversiones', 'INCOME'),
    ('Otros ingresos', 'INCOME'),
    ('Alimentación', 'EXPENSE'),
    ('Transporte', 'EXPENSE'),
    ('Vivienda', 'EXPENSE'),
    ('Salud', 'EXPENSE'),
    ('Servicios', 'EXPENSE'),
    ('Entretenimiento', 'EXPENSE'),
    ('Educación', 'EXPENSE'),
    ('Compras', 'EXPENSE'),
    ('Otros gastos', 'EXPENSE'),
    ('Muebles y Decoración', 'ASSET'),
    ('Electrodomésticos', 'ASSET'),
    ('Tecnología', 'ASSET'),
    ('Vehículos', 'ASSET'),
    ('Otros bienes', 'ASSET'),
  ];
  static const _defaultAccountTypes = [
    (1, 'Efectivo'),
    (2, 'Tarjeta de Débito'),
    (3, 'Tarjeta de Crédito'),
    (4, 'Cuenta de Ahorros'),
    (5, 'Billetera Digital'),
  ];
  static const _defaultAssetRooms = [
    'Sala',
    'Comedor',
    'Cocina',
    'Dormitorio',
    'Baño',
    'Lavandería',
    'Estudio',
    'Almacén',
    'Garaje',
  ];

  static String _newStableId() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  static Future<Database> get db async {
    if (_db != null) return _db!;
    _db = await _initDb();
    return _db!;
  }

  static Future<String> get databaseFilePath async {
    final dbPath = await getDatabasesPath();
    return join(dbPath, 'finanzas_local.db');
  }

  static Future<File> exportDatabase() async {
    final database = await db;
    await database.rawQuery('PRAGMA wal_checkpoint(FULL)');
    final source = File(await databaseFilePath);
    if (!await source.exists())
      throw StateError('No se encontró la base de datos local.');
    return source;
  }

  static Future<bool> _hasColumn(
    DatabaseExecutor db,
    String table,
    String columnName,
  ) async {
    final columns = await db.rawQuery('PRAGMA table_info($table)');
    return columns.any((column) => column['name'] == columnName);
  }

  static Future<void> importDatabaseBytes(List<int> bytes) async {
    if (bytes.isEmpty)
      throw ArgumentError('El archivo seleccionado está vacío.');
    const sqliteHeader = 'SQLite format 3\u0000';
    final header = String.fromCharCodes(bytes.take(sqliteHeader.length));
    if (header != sqliteHeader) {
      throw ArgumentError(
        'El archivo seleccionado no parece ser una base de datos SQLite válida.',
      );
    }
    final current = _db;
    if (current != null) {
      await current.close();
      _db = null;
    }
    final target = File(await databaseFilePath);
    await target.writeAsBytes(bytes, flush: true);
    await db;
  }

  static Future<Database> _initDb() async {
    final dbPath = await getDatabasesPath();
    final path = join(dbPath, 'finanzas_local.db');

    return await openDatabase(
      path,
      version: 36,
      onCreate: (db, version) async {
        // 1. Cuentas
        await db.execute('''
          CREATE TABLE accounts (
            id INTEGER PRIMARY KEY,
            name TEXT NOT NULL,
            type TEXT NOT NULL,
            balance REAL NOT NULL,
            currency TEXT NOT NULL,
            isShared INTEGER DEFAULT 0,
            ownerMemberId TEXT,
            allowHouseholdPayments INTEGER DEFAULT 0,
            statementDay INTEGER,
            paymentDueDay INTEGER,
            installmentInterestRate REAL DEFAULT 0,
            installmentTea REAL NOT NULL DEFAULT 0,
            minimumPaymentPercentage REAL DEFAULT 0,
            accountTypeId INTEGER,
            multiCurrency INTEGER NOT NULL DEFAULT 0,
            availableForUse INTEGER NOT NULL DEFAULT 1,
            isPreferredForTransactions INTEGER NOT NULL DEFAULT 0,
            is_synced INTEGER DEFAULT 1
          )
        ''');

        // 2. Categorías
        await db.execute('''
          CREATE TABLE categories (
            id INTEGER PRIMARY KEY,
            name TEXT NOT NULL,
            type TEXT NOT NULL,
            color TEXT,
            iconCodePoint INTEGER,
            iconEmoji TEXT,
            is_synced INTEGER DEFAULT 1
          )
        ''');

        await db.execute('''
          CREATE TABLE account_types (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            name TEXT NOT NULL,
            is_synced INTEGER DEFAULT 1
          )
        ''');

        await _createHouseholdTables(db);

        // 3. Transacciones
        await db.execute('''
          CREATE TABLE transactions (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            cloudId INTEGER,
            accountId INTEGER NOT NULL,
            categoryId INTEGER,
            category TEXT,
            account TEXT,
            amount REAL NOT NULL,
            type TEXT NOT NULL,
            date TEXT NOT NULL,
            description TEXT,
            storeName TEXT,
            locationAddress TEXT,
            latitude REAL,
            longitude REAL,
            paidBy TEXT,
            householdId TEXT,
            memberId TEXT,
            currency TEXT DEFAULT 'PEN',
            isHousehold INTEGER DEFAULT 0,
            isHouseholdShared INTEGER NOT NULL DEFAULT 0,
            itemsJson TEXT,
            installmentPlanId TEXT,
            installmentTotal INTEGER,
            installmentPaid INTEGER DEFAULT 0,
            installmentAmount REAL,
            installmentOriginalAmount REAL,
            installmentCurrency TEXT,
            installmentStartDate TEXT,
            installmentTea REAL,
            installmentPrincipalRemaining REAL,
            transactionMethod TEXT,
            transferId TEXT,
            transferAccountId INTEGER,
            accountAmount REAL,
            exchangeRate REAL,
            exchangeRateSource TEXT,
            exchangeRateProvider TEXT,
            exchangeRateDate TEXT,
            subscriptionId INTEGER,
            subscriptionDueDate TEXT,
            reimbursementDebtId INTEGER,
            is_synced INTEGER DEFAULT 0
          )
        ''');

        // 4. Ubicaciones del patrimonio
        await _createAssetLocationTables(db);

        // 5. Bienes / Patrimonio
        await db.execute('''
          CREATE TABLE assets (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            cloudId INTEGER,
            name TEXT NOT NULL,
            category TEXT NOT NULL,
            purchasePrice REAL NOT NULL,
            currentEstimatedValue REAL NOT NULL,
            roomLocation TEXT,
            locationId INTEGER,
            locationStatus TEXT NOT NULL DEFAULT 'AT_LOCATION',
            responsiblePerson TEXT,
            categoriesJson TEXT,
            customCategory TEXT,
            origin TEXT,
            purchaseDate TEXT,
            warrantyExpirationDate TEXT,
            isShared INTEGER DEFAULT 0,
            is_synced INTEGER DEFAULT 0
          )
        ''');
        final defaultLocationId = await _ensureDefaultAssetLocation(db);
        await _seedDefaultAssetRooms(db, defaultLocationId);

        // 6. Suscripciones / Pagos Fijos
        await db.execute('''
          CREATE TABLE subscriptions (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            cloudId INTEGER,
            name TEXT NOT NULL,
            amount REAL NOT NULL,
            amountType TEXT NOT NULL DEFAULT 'FIXED',
            currency TEXT DEFAULT 'PEN',
            dueDay INTEGER NOT NULL,
            accountId INTEGER NOT NULL,
            accountName TEXT,
            autoPayment INTEGER NOT NULL DEFAULT 0,
            categoryId INTEGER,
            categoryName TEXT,
            nextAutomaticDate TEXT,
            reminderEnabled INTEGER NOT NULL DEFAULT 1,
            reminderDaysBefore INTEGER NOT NULL DEFAULT 5,
            isShared INTEGER DEFAULT 0,
            is_synced INTEGER DEFAULT 0
          )
        ''');

        // 6. Metas de Ahorro
        await db.execute('''
          CREATE TABLE savings_goals (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            cloudId INTEGER,
            name TEXT NOT NULL,
            targetAmount REAL NOT NULL,
            currentSavedAmount REAL NOT NULL,
            currency TEXT DEFAULT 'PEN',
            accountIds TEXT,
            isShared INTEGER DEFAULT 0,
            is_synced INTEGER DEFAULT 0
          )
        ''');

        await _createHouseholdDebtTables(db);
        await _createExtendedFinanceTables(db);
        await _createAttachmentTable(db);

        await _insertDefaultCategories(db);
        await _insertDefaultAccountTypes(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await _insertDefaultCategories(db);
        }
        if (oldVersion < 3) {
          await db.execute('''
            CREATE TABLE account_types (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              name TEXT NOT NULL,
              is_synced INTEGER DEFAULT 1
            )
          ''');
          await _insertDefaultAccountTypes(db);
        }
        if (oldVersion < 4) {
          await _createHouseholdTables(db);
          await db.execute(
            'ALTER TABLE transactions ADD COLUMN householdId TEXT',
          );
          await db.execute('ALTER TABLE transactions ADD COLUMN memberId TEXT');
        }
        if (oldVersion < 5) {
          await db.execute(
            'ALTER TABLE subscriptions ADD COLUMN autoPayment INTEGER NOT NULL DEFAULT 0',
          );
          await db.execute(
            'ALTER TABLE subscriptions ADD COLUMN categoryId INTEGER',
          );
          await db.execute(
            'ALTER TABLE subscriptions ADD COLUMN categoryName TEXT',
          );
          await db.execute(
            'ALTER TABLE subscriptions ADD COLUMN nextAutomaticDate TEXT',
          );
        }
        if (oldVersion < 6) {
          await _createHouseholdDebtTables(db);
        }
        if (oldVersion >= 6 && oldVersion < 7) {
          await db.execute(
            'ALTER TABLE household_settlements ADD COLUMN registeredByMemberId TEXT',
          );
          await db.execute(
            'ALTER TABLE household_settlements ADD COLUMN expenseTransactionId INTEGER',
          );
          await db.execute(
            'ALTER TABLE household_settlements ADD COLUMN incomeTransactionId INTEGER',
          );
        }
        if (oldVersion < 8) {
          await db.execute(
            'ALTER TABLE accounts ADD COLUMN ownerMemberId TEXT',
          );
        }
        if (oldVersion < 9) {
          await db.execute(
            'ALTER TABLE accounts ADD COLUMN allowHouseholdPayments INTEGER DEFAULT 0',
          );
          await db.execute(
            'UPDATE accounts SET allowHouseholdPayments = 1 WHERE isShared = 1',
          );
        }
        if (oldVersion < 10) {
          await db.execute(
            'ALTER TABLE transactions ADD COLUMN installmentPlanId TEXT',
          );
          await db.execute(
            'ALTER TABLE transactions ADD COLUMN installmentTotal INTEGER',
          );
          await db.execute(
            'ALTER TABLE transactions ADD COLUMN installmentPaid INTEGER DEFAULT 0',
          );
          await db.execute(
            'ALTER TABLE transactions ADD COLUMN installmentAmount REAL',
          );
          await db.execute(
            'ALTER TABLE transactions ADD COLUMN installmentStartDate TEXT',
          );
        }
        if (oldVersion < 11) {
          await db.execute(
            'ALTER TABLE accounts ADD COLUMN statementDay INTEGER',
          );
          await db.execute(
            'ALTER TABLE accounts ADD COLUMN paymentDueDay INTEGER',
          );
        }
        if (oldVersion < 12) {
          await db.execute(
            'ALTER TABLE transactions ADD COLUMN transactionMethod TEXT',
          );
          await db.execute(
            'ALTER TABLE transactions ADD COLUMN transferId TEXT',
          );
          await db.execute(
            'ALTER TABLE transactions ADD COLUMN transferAccountId INTEGER',
          );
        }
        if (oldVersion < 13) {
          await db.execute(
            'ALTER TABLE accounts ADD COLUMN installmentInterestRate REAL DEFAULT 0',
          );
        }
        if (oldVersion < 14) {
          await _createExtendedFinanceTables(db);
        }
        if (oldVersion < 15) {
          await db.execute('ALTER TABLE transactions ADD COLUMN latitude REAL');
          await db.execute(
            'ALTER TABLE transactions ADD COLUMN longitude REAL',
          );
        }
        if (oldVersion < 16) {
          await db.execute(
            'ALTER TABLE subscriptions ADD COLUMN reminderEnabled INTEGER NOT NULL DEFAULT 1',
          );
          await db.execute(
            'ALTER TABLE subscriptions ADD COLUMN reminderDaysBefore INTEGER NOT NULL DEFAULT 5',
          );
        }
        if (oldVersion < 17) {
          await db.execute(
            "ALTER TABLE subscriptions ADD COLUMN amountType TEXT NOT NULL DEFAULT 'FIXED'",
          );
        }
        if (oldVersion < 18) {
          await _createAttachmentTable(db);
        }
        if (oldVersion < 19) {
          await db.execute(
            'ALTER TABLE accounts ADD COLUMN multiCurrency INTEGER NOT NULL DEFAULT 0',
          );
          await db.execute(
            'ALTER TABLE accounts ADD COLUMN availableForUse INTEGER NOT NULL DEFAULT 1',
          );
          await db.execute(
            'ALTER TABLE transactions ADD COLUMN accountAmount REAL',
          );
          await db.execute(
            'ALTER TABLE transactions ADD COLUMN exchangeRate REAL',
          );
          await db.execute(
            'ALTER TABLE transactions ADD COLUMN exchangeRateSource TEXT',
          );
          await db.execute('ALTER TABLE assets ADD COLUMN categoriesJson TEXT');
          await db.execute('ALTER TABLE assets ADD COLUMN customCategory TEXT');
          await db.execute(
            'ALTER TABLE savings_goals ADD COLUMN accountIds TEXT',
          );
          await _insertDefaultAccountTypes(db);
          await db.execute(
            'UPDATE transactions SET accountAmount = amount WHERE accountAmount IS NULL',
          );
        }
        if (oldVersion < 20) {
          await db.execute(
            'ALTER TABLE transactions ADD COLUMN installmentOriginalAmount REAL',
          );
          await db.execute(
            'ALTER TABLE transactions ADD COLUMN installmentCurrency TEXT',
          );
        }
        if (oldVersion < 21) {
          await db.execute(
            'ALTER TABLE transactions ADD COLUMN exchangeRateProvider TEXT',
          );
          await db.execute(
            'ALTER TABLE transactions ADD COLUMN exchangeRateDate TEXT',
          );
        }
        if (oldVersion < 22) {
          await db.execute('''
            CREATE TABLE IF NOT EXISTS card_payment_schedules (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              accountId INTEGER NOT NULL,
              billingMonth TEXT NOT NULL,
              statementDate TEXT NOT NULL,
              paymentDueDate TEXT,
              is_synced INTEGER NOT NULL DEFAULT 0,
              UNIQUE(accountId, billingMonth)
            )
          ''');
        }
        if (oldVersion < 23) {
          await db.execute(
            'ALTER TABLE accounts ADD COLUMN minimumPaymentPercentage REAL DEFAULT 0',
          );
          await db.execute(
            'ALTER TABLE card_payment_schedules ADD COLUMN minimumPaymentAmount REAL',
          );
        }
        if (oldVersion < 24) {
          await db.execute(
            'ALTER TABLE accounts ADD COLUMN installmentTea REAL NOT NULL DEFAULT 0',
          );
        }
        if (oldVersion < 25) {
          await db.execute(
            'ALTER TABLE transactions ADD COLUMN subscriptionId INTEGER',
          );
          await db.execute(
            'ALTER TABLE transactions ADD COLUMN subscriptionDueDate TEXT',
          );
        }
        if (oldVersion < 26) {
          await db.execute(
            'ALTER TABLE transactions ADD COLUMN reimbursementDebtId INTEGER',
          );
          await db.execute(
            'ALTER TABLE personal_debts ADD COLUMN expenseTransactionId INTEGER',
          );
        }
        if (oldVersion < 27) {
          await db.execute(
            'ALTER TABLE transactions ADD COLUMN isHouseholdShared INTEGER NOT NULL DEFAULT 0',
          );
        }
        if (oldVersion < 28) {
          if (!await _hasColumn(db, 'transactions', 'installmentTea')) {
            await db.execute(
              'ALTER TABLE transactions ADD COLUMN installmentTea REAL',
            );
          }
          if (!await _hasColumn(
            db,
            'transactions',
            'installmentPrincipalRemaining',
          )) {
            await db.execute(
              'ALTER TABLE transactions ADD COLUMN installmentPrincipalRemaining REAL',
            );
          }
        }
        if (oldVersion < 29) {
          if (!await _hasColumn(db, 'accounts', 'isPreferredForTransactions')) {
            await db.execute(
              'ALTER TABLE accounts ADD COLUMN isPreferredForTransactions INTEGER NOT NULL DEFAULT 0',
            );
          }
          if (!await _hasColumn(db, 'categories', 'iconCodePoint')) {
            await db.execute(
              'ALTER TABLE categories ADD COLUMN iconCodePoint INTEGER',
            );
          }
          if (oldVersion >= 14 &&
              !await _hasColumn(db, 'transaction_methods', 'isPreferred')) {
            await db.execute(
              'ALTER TABLE transaction_methods ADD COLUMN isPreferred INTEGER NOT NULL DEFAULT 0',
            );
          }
          await db.execute(
            'UPDATE accounts SET isPreferredForTransactions = 1 '
            'WHERE id = (SELECT id FROM accounts WHERE availableForUse = 1 ORDER BY id LIMIT 1) '
            'AND NOT EXISTS (SELECT 1 FROM accounts WHERE isPreferredForTransactions = 1)',
          );
          await db.execute(
            "UPDATE transaction_methods SET isPreferred = CASE WHEN name = 'Efectivo' THEN 1 ELSE 0 END "
            'WHERE NOT EXISTS (SELECT 1 FROM transaction_methods WHERE isPreferred = 1)',
          );
        }
        if (oldVersion < 30 &&
            !await _hasColumn(db, 'categories', 'iconEmoji')) {
          await db.execute('ALTER TABLE categories ADD COLUMN iconEmoji TEXT');
        }
        if (oldVersion < 31) {
          await db.execute(
            'UPDATE transactions SET isHouseholdShared = 0 '
            'WHERE isHousehold = 1 AND type = ? AND isHouseholdShared = 1 '
            'AND NOT EXISTS ('
            'SELECT 1 FROM household_expense_shares '
            'WHERE household_expense_shares.transactionId = transactions.id'
            ')',
            ['EXPENSE'],
          );
        }
        if (oldVersion < 32) {
          await db.rawInsert(
            "INSERT OR IGNORE INTO transaction_methods (name, appliesTo, isPreferred) "
            "VALUES (?, ?, 0)",
            ['Pago de tarjeta', 'BOTH'],
          );
          await db.execute(
            "UPDATE transactions SET category = 'Pago de tarjeta', "
            "transactionMethod = 'Pago de tarjeta' "
            "WHERE category = 'Abono de tarjeta'",
          );
          await db.execute(
            "UPDATE transactions SET category = 'Pago de tarjeta', "
            "transactionMethod = 'Pago de tarjeta' "
            "WHERE category = 'Transferencias' "
            "AND transactionMethod = 'Transferencia entre mis cuentas' "
            "AND EXISTS ("
            "SELECT 1 FROM transactions linked "
            "WHERE linked.transferId = transactions.transferId "
            "AND linked.category = 'Pago de tarjeta'"
            ")",
          );
        }
        if (oldVersion < 33) {
          if (!await _hasColumn(db, 'assets', 'origin')) {
            await db.execute('ALTER TABLE assets ADD COLUMN origin TEXT');
          }
          if (!await _hasColumn(db, 'assets', 'notionCreatedAt')) {
            await db.execute(
              'ALTER TABLE assets ADD COLUMN notionCreatedAt TEXT',
            );
          }
        }
        if (oldVersion < 34) {
          if (!await _hasColumn(db, 'assets', 'purchaseDate')) {
            await db.execute('ALTER TABLE assets ADD COLUMN purchaseDate TEXT');
          }
          if (await _hasColumn(db, 'assets', 'notionCreatedAt')) {
            await db.execute('UPDATE assets SET notionCreatedAt = NULL');
          }
        }
        if (oldVersion < 35) {
          await _createAssetLocationTables(db);
          if (!await _hasColumn(db, 'assets', 'locationId')) {
            await db.execute(
              'ALTER TABLE assets ADD COLUMN locationId INTEGER',
            );
          }
          if (!await _hasColumn(db, 'assets', 'locationStatus')) {
            await db.execute(
              "ALTER TABLE assets ADD COLUMN locationStatus TEXT NOT NULL DEFAULT 'AT_LOCATION'",
            );
          }
          if (!await _hasColumn(db, 'assets', 'responsiblePerson')) {
            await db.execute(
              'ALTER TABLE assets ADD COLUMN responsiblePerson TEXT',
            );
          }
          await _ensureDefaultAssetLocation(db);
        }
        if (oldVersion < 36) {
          await _createAssetLocationTables(db);
          await _ensureDefaultAssetLocation(db);
          await _migrateAssetCategoriesToCatalog(db);
          await _migrateExistingAssetRooms(db);
        }
      },
    );
  }

  static Future<void> _createAssetLocationTables(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS asset_locations (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL COLLATE NOCASE UNIQUE,
        type TEXT NOT NULL DEFAULT 'RESIDENCE',
        isActive INTEGER NOT NULL DEFAULT 1
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS asset_movements (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        assetId INTEGER NOT NULL,
        fromLocationId INTEGER,
        toLocationId INTEGER,
        fromRoomLocation TEXT,
        toRoomLocation TEXT,
        fromStatus TEXT,
        toStatus TEXT,
        fromResponsiblePerson TEXT,
        toResponsiblePerson TEXT,
        movedAt TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS asset_rooms (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        locationId INTEGER NOT NULL,
        name TEXT NOT NULL COLLATE NOCASE,
        UNIQUE(locationId, name)
      )
    ''');
  }

  static Future<int> _ensureDefaultAssetLocation(DatabaseExecutor db) async {
    await db.insert('asset_locations', {
      'name': 'Casa',
      'type': 'RESIDENCE',
      'isActive': 1,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
    final rows = await db.query(
      'asset_locations',
      columns: ['id'],
      where: 'name = ?',
      whereArgs: ['Casa'],
      limit: 1,
    );
    final locationId = rows.single['id'] as int;
    await db.update('assets', {
      'locationId': locationId,
    }, where: 'locationId IS NULL');
    return locationId;
  }

  static Future<void> _seedDefaultAssetRooms(
    DatabaseExecutor db,
    int locationId,
  ) async {
    final batch = db.batch();
    for (final name in _defaultAssetRooms) {
      batch.insert('asset_rooms', {
        'locationId': locationId,
        'name': name,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
    await batch.commit(noResult: true);
  }

  static Future<void> _syncAssetCategoriesToCatalog(
    DatabaseExecutor db,
    Iterable<String> names,
  ) async {
    final existing = await db.query(
      'categories',
      columns: ['name'],
      where: 'type = ?',
      whereArgs: ['ASSET'],
    );
    final existingNames = existing
        .map((category) => (category['name'] as String).trim().toLowerCase())
        .toSet();
    final batch = db.batch();
    var pending = false;
    for (final rawName in names) {
      final name = rawName.trim();
      if (name.isEmpty || !existingNames.add(name.toLowerCase())) continue;
      batch.insert('categories', {
        'name': name,
        'type': 'ASSET',
        'color': '#6BA292',
        'is_synced': 0,
      });
      pending = true;
    }
    if (pending) await batch.commit(noResult: true);
  }

  static Future<void> _migrateAssetCategoriesToCatalog(
    DatabaseExecutor db,
  ) async {
    final assets = await db.query(
      'assets',
      columns: ['category', 'categoriesJson', 'customCategory'],
    );
    final names = <String>[];
    for (final asset in assets) {
      final rawCategories = asset['categoriesJson'] as String?;
      if (rawCategories?.isNotEmpty == true) {
        final decoded = jsonDecode(rawCategories!);
        if (decoded is List) names.addAll(decoded.whereType<String>());
      } else if (asset['category'] is String) {
        names.add(asset['category'] as String);
      }
      final customCategory = asset['customCategory'] as String?;
      if (customCategory != null) names.add(customCategory);
    }
    await _syncAssetCategoriesToCatalog(db, names);
  }

  static Future<void> _migrateExistingAssetRooms(DatabaseExecutor db) async {
    final locations = await db.query(
      'asset_locations',
      columns: ['id'],
      where: 'isActive = 1',
    );
    for (final location in locations) {
      await _seedDefaultAssetRooms(db, location['id'] as int);
    }

    final assets = await db.query(
      'assets',
      columns: ['id', 'locationId', 'roomLocation'],
    );
    for (final asset in assets) {
      final rawRoom = asset['roomLocation'] as String?;
      final room = rawRoom?.trim().replaceAll(RegExp(r'\s+'), ' ');
      final locationId =
          asset['locationId'] as int? ?? await _ensureDefaultAssetLocation(db);
      if (room == null || room.isEmpty) {
        if (rawRoom?.isNotEmpty == true || asset['locationId'] == null) {
          await db.update(
            'assets',
            {'roomLocation': null, 'locationId': locationId},
            where: 'id = ?',
            whereArgs: [asset['id']],
          );
        }
        continue;
      }
      final matchingRooms = await db.query(
        'asset_rooms',
        columns: ['name'],
        where: 'locationId = ? AND name = ?',
        whereArgs: [locationId, room],
        limit: 1,
      );
      final canonicalRoom = matchingRooms.isNotEmpty
          ? matchingRooms.single['name'] as String
          : room;
      if (matchingRooms.isEmpty) {
        await db.insert('asset_rooms', {
          'locationId': locationId,
          'name': room,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      if (rawRoom != canonicalRoom || asset['locationId'] == null) {
        await db.update(
          'assets',
          {'roomLocation': canonicalRoom, 'locationId': locationId},
          where: 'id = ?',
          whereArgs: [asset['id']],
        );
      }
    }
  }

  static Future<void> _createHouseholdTables(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS local_households (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        source TEXT NOT NULL DEFAULT 'LOCAL',
        createdAt TEXT NOT NULL,
        updatedAt TEXT NOT NULL,
        is_synced INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS household_members (
        id TEXT PRIMARY KEY,
        householdId TEXT NOT NULL,
        name TEXT NOT NULL,
        role TEXT NOT NULL DEFAULT 'MEMBER',
        isOwner INTEGER NOT NULL DEFAULT 0,
        isActive INTEGER NOT NULL DEFAULT 1,
        createdAt TEXT NOT NULL,
        updatedAt TEXT NOT NULL,
        is_synced INTEGER NOT NULL DEFAULT 0,
        FOREIGN KEY (householdId) REFERENCES local_households(id)
      )
    ''');
  }

  static Future<void> _createHouseholdDebtTables(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS household_expense_shares (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        transactionId INTEGER NOT NULL,
        householdId TEXT NOT NULL,
        memberId TEXT NOT NULL,
        amount REAL NOT NULL,
        is_synced INTEGER NOT NULL DEFAULT 0,
        FOREIGN KEY (transactionId) REFERENCES transactions(id)
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS household_settlements (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        householdId TEXT NOT NULL,
        fromMemberId TEXT NOT NULL,
        toMemberId TEXT NOT NULL,
        registeredByMemberId TEXT,
        amount REAL NOT NULL,
        date TEXT NOT NULL,
        note TEXT,
        expenseTransactionId INTEGER,
        incomeTransactionId INTEGER,
        is_synced INTEGER NOT NULL DEFAULT 0
      )
    ''');
  }

  static Future<void> _createExtendedFinanceTables(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS card_payment_schedules (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        accountId INTEGER NOT NULL,
        billingMonth TEXT NOT NULL,
        statementDate TEXT NOT NULL,
        paymentDueDate TEXT,
        minimumPaymentAmount REAL,
        is_synced INTEGER NOT NULL DEFAULT 0,
        UNIQUE(accountId, billingMonth)
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS transaction_methods (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        appliesTo TEXT NOT NULL DEFAULT 'BOTH',
        isDefault INTEGER NOT NULL DEFAULT 0,
        isPreferred INTEGER NOT NULL DEFAULT 0,
        is_synced INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS personal_debts (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        title TEXT NOT NULL,
        direction TEXT NOT NULL,
        creditorName TEXT,
        accountId INTEGER,
        expenseTransactionId INTEGER,
        amount REAL NOT NULL,
        paidAmount REAL NOT NULL DEFAULT 0,
        currency TEXT NOT NULL DEFAULT 'PEN',
        dueDate TEXT,
        note TEXT,
        status TEXT NOT NULL DEFAULT 'OPEN',
        is_synced INTEGER NOT NULL DEFAULT 0
      )
    ''');
    const methods = [
      ('Transferencia a terceros', 'EXPENSE'),
      ('POS / tarjeta', 'EXPENSE'),
      ('Efectivo', 'BOTH'),
      ('Retiro', 'EXPENSE'),
      ('Transferencia entre mis cuentas', 'BOTH'),
      ('Pago de tarjeta', 'BOTH'),
      ('Yape / Plin', 'BOTH'),
      ('Depósito', 'INCOME'),
      ('Transferencia recibida', 'INCOME'),
    ];
    for (final method in methods) {
      await db.insert('transaction_methods', {
        'name': method.$1,
        'appliesTo': method.$2,
        'isDefault': 1,
        'isPreferred': method.$1 == 'Efectivo' ? 1 : 0,
        'is_synced': 1,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
  }

  static Future<void> _createAttachmentTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS attachments (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        entityType TEXT NOT NULL,
        entityId INTEGER NOT NULL,
        filePath TEXT NOT NULL,
        fileName TEXT NOT NULL,
        mimeType TEXT,
        createdAt TEXT NOT NULL,
        is_synced INTEGER NOT NULL DEFAULT 0
      )
    ''');
  }

  static Future<List<Map<String, dynamic>>> getLocalAttachments({
    required String entityType,
    required int entityId,
  }) async {
    final client = await db;
    return client.query(
      'attachments',
      where: 'entityType = ? AND entityId = ?',
      whereArgs: [entityType, entityId],
      orderBy: 'createdAt DESC',
    );
  }

  static Future<int> insertLocalAttachment({
    required String entityType,
    required int entityId,
    required String filePath,
    required String fileName,
    String? mimeType,
  }) async {
    final client = await db;
    return client.insert('attachments', {
      'entityType': entityType,
      'entityId': entityId,
      'filePath': filePath,
      'fileName': fileName,
      'mimeType': mimeType,
      'createdAt': DateTime.now().toIso8601String(),
      'is_synced': 0,
    });
  }

  static Future<void> deleteLocalAttachment(int id) async {
    final client = await db;
    await client.delete('attachments', where: 'id = ?', whereArgs: [id]);
  }

  static Future<void> _insertDefaultCategories(DatabaseExecutor db) async {
    final existing = await db.query('categories', columns: ['name', 'type']);
    final existingKeys = existing
        .map((category) => '${category['name']}|${category['type']}')
        .toSet();
    final batch = db.batch();
    for (final (name, type) in _defaultCategories) {
      if (existingKeys.contains('$name|$type')) continue;
      batch.insert('categories', {
        'name': name,
        'type': type,
        'color': '#6BA292',
        'is_synced': 1,
      });
    }
    await batch.commit(noResult: true);
  }

  static Future<void> _insertDefaultAccountTypes(DatabaseExecutor db) async {
    for (final (id, name) in _defaultAccountTypes) {
      await db.insert('account_types', {
        'id': id,
        'name': name,
        'is_synced': 1,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
  }

  // =========================================================================
  // OPERACIONES LOCALES (OFFLINE / INSTANTÁNEAS)
  // =========================================================================

  // Guardar Gasto/Ingreso Local
  static Future<int> insertLocalTransaction({
    required int accountId,
    required int? categoryId,
    required String accountName,
    required String categoryName,
    required double amount,
    required String type,
    required String date,
    required String description,
    required bool isHouseholdExpense,
    required String householdId,
    required String memberId,
    required String paidBy,
    bool isHouseholdShared = false,
    String? storeName,
    String? locationAddress,
    double? latitude,
    double? longitude,
    String currency = 'PEN',
    List<Map<String, dynamic>>? items,
    List<Map<String, dynamic>>? householdShares,
    String? installmentPlanId,
    int? installmentTotal,
    int installmentPaid = 0,
    double? installmentAmount,
    double? installmentOriginalAmount,
    String? installmentCurrency,
    String? installmentStartDate,
    double? installmentTea,
    double? installmentPrincipalRemaining,
    String? transactionMethod,
    String? transferId,
    int? transferAccountId,
    double? accountAmount,
    double? exchangeRate,
    String? exchangeRateSource,
    String? exchangeRateProvider,
    String? exchangeRateDate,
    int? subscriptionId,
    String? subscriptionDueDate,
    String? reimbursementPerson,
    double? reimbursementAmount,
    String? reimbursementCurrency,
  }) async {
    final client = await db;
    final balanceAmount = accountAmount ?? amount;
    if (reimbursementPerson != null &&
        (type != 'EXPENSE' ||
            isHouseholdExpense ||
            reimbursementPerson.trim().isEmpty ||
            reimbursementAmount == null ||
            !reimbursementAmount.isFinite ||
            reimbursementAmount <= 0 ||
            reimbursementAmount > balanceAmount ||
            reimbursementCurrency == null)) {
      throw ArgumentError('Los datos del reembolso no son válidos.');
    }
    return client.transaction((txn) async {
      if (type == 'EXPENSE') {
        final accounts = await txn.query(
          'accounts',
          where: 'id = ?',
          whereArgs: [accountId],
          limit: 1,
        );
        if (accounts.isEmpty) {
          throw StateError('No existe la cuenta local $accountId.');
        }
        final account = accounts.first;
        final balance = (account['balance'] as num? ?? 0).toDouble();
        if (!_isCreditAccount(account) && balance - balanceAmount < -0.005) {
          throw ArgumentError(
            'Saldo insuficiente. La cuenta tiene ${balance.toStringAsFixed(2)} y el gasto requiere ${balanceAmount.toStringAsFixed(2)}.',
          );
        }
      }
      final id = await txn.insert('transactions', {
        'accountId': accountId,
        'categoryId': categoryId,
        'account': accountName,
        'category': categoryName,
        'amount': amount,
        'type': type,
        'date': date,
        'description': description,
        'storeName': storeName,
        'locationAddress': locationAddress,
        'latitude': latitude,
        'longitude': longitude,
        'paidBy': paidBy,
        'householdId': isHouseholdExpense ? householdId : null,
        'memberId': memberId,
        'currency': currency,
        'isHousehold': isHouseholdExpense ? 1 : 0,
        'isHouseholdShared':
            isHouseholdExpense && type == 'EXPENSE' && isHouseholdShared
            ? 1
            : 0,
        'itemsJson': items != null ? jsonEncode(items) : null,
        'installmentPlanId': installmentPlanId,
        'installmentTotal': installmentTotal,
        'installmentPaid': installmentPaid,
        'installmentAmount': installmentAmount,
        'installmentOriginalAmount': installmentOriginalAmount,
        'installmentCurrency': installmentCurrency,
        'installmentStartDate': installmentStartDate,
        'installmentTea': installmentTea,
        'installmentPrincipalRemaining': installmentPrincipalRemaining,
        'transactionMethod': transactionMethod,
        'transferId': transferId,
        'transferAccountId': transferAccountId,
        'accountAmount': balanceAmount,
        'exchangeRate': exchangeRate,
        'exchangeRateSource': exchangeRateSource,
        'exchangeRateProvider': exchangeRateProvider,
        'exchangeRateDate': exchangeRateDate,
        'subscriptionId': subscriptionId,
        'subscriptionDueDate': subscriptionDueDate,
        'is_synced': 0,
      });

      if (isHouseholdExpense &&
          isHouseholdShared &&
          type == 'EXPENSE' &&
          householdShares != null) {
        for (final share in householdShares) {
          await txn.insert('household_expense_shares', {
            'transactionId': id,
            'householdId': householdId,
            'memberId': share['memberId'],
            'amount': share['amount'],
            'is_synced': 0,
          });
        }
      }

      if (reimbursementPerson != null) {
        await txn.insert('personal_debts', {
          'title': description.trim().isEmpty
              ? categoryName
              : description.trim(),
          'direction': 'FROM_THIRD_PARTY',
          'creditorName': reimbursementPerson.trim(),
          'accountId': accountId,
          'expenseTransactionId': id,
          'amount': reimbursementAmount,
          'paidAmount': 0,
          'currency': reimbursementCurrency,
          'status': 'OPEN',
          'is_synced': 0,
        });
      }

      final modifier = (type == 'INCOME' || type == 'REIMBURSEMENT')
          ? balanceAmount
          : -balanceAmount;
      final updatedAccounts = await txn.rawUpdate(
        'UPDATE accounts SET balance = balance + ? WHERE id = ?',
        [modifier, accountId],
      );
      if (updatedAccounts == 0) {
        throw StateError('No existe la cuenta local $accountId.');
      }

      if (type == 'EXPENSE' &&
          subscriptionId != null &&
          subscriptionDueDate != null) {
        await _advanceSubscriptionSchedule(
          txn,
          subscriptionId,
          subscriptionDueDate,
        );
      }

      return id;
    });
  }

  static Future<int> updateLocalTransaction({
    required int id,
    required int accountId,
    required String accountName,
    required int? categoryId,
    required String categoryName,
    required String type,
    required String date,
    required String description,
    required bool isHouseholdExpense,
    required bool isHouseholdShared,
    required String householdId,
    required String memberId,
    required String paidBy,
    required String currency,
    required double accountAmount,
    required double? exchangeRate,
    required String exchangeRateSource,
    String? exchangeRateProvider,
    String? exchangeRateDate,
    required List<Map<String, dynamic>>? householdShares,
    required List<Map<String, dynamic>>? items,
    String? storeName,
    String? locationAddress,
    double? latitude,
    double? longitude,
    String? transactionMethod,
    int? subscriptionId,
    String? subscriptionDueDate,
    String? reimbursementPerson,
    double? reimbursementAmount,
    String? reimbursementCurrency,
  }) async {
    final client = await db;
    return client.transaction((txn) async {
      final matches = await txn.query(
        'transactions',
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (matches.isEmpty) throw StateError('No existe el movimiento $id.');
      final old = matches.first;
      if (old['transferId'] != null) {
        throw StateError(
          'Edita las transferencias desde el flujo de transferencias.',
        );
      }
      if (old['type'] == 'REIMBURSEMENT') {
        throw StateError('Los reembolsos se editan desde la deuda asociada.');
      }

      final linkedDebts = await txn.query(
        'personal_debts',
        where: 'expenseTransactionId = ?',
        whereArgs: [id],
        limit: 1,
      );
      final linkedDebt = linkedDebts.isEmpty ? null : linkedDebts.first;
      if (reimbursementPerson != null &&
          (type != 'EXPENSE' ||
              isHouseholdExpense ||
              reimbursementPerson.trim().isEmpty ||
              reimbursementAmount == null ||
              !reimbursementAmount.isFinite ||
              reimbursementAmount <= 0 ||
              reimbursementAmount > accountAmount ||
              reimbursementCurrency == null)) {
        throw ArgumentError('Los datos del reembolso no son válidos.');
      }
      if (linkedDebt != null &&
          reimbursementPerson == null &&
          ((linkedDebt['paidAmount'] as num?) ?? 0) > 0) {
        throw StateError(
          'No se puede quitar el reembolso porque ya tiene pagos registrados.',
        );
      }
      if (linkedDebt != null &&
          reimbursementAmount != null &&
          reimbursementAmount < ((linkedDebt['paidAmount'] as num?) ?? 0)) {
        throw StateError(
          'El monto del reembolso no puede ser menor que lo ya recibido.',
        );
      }

      final oldAmount = (old['accountAmount'] as num? ?? old['amount'] as num)
          .toDouble();
      final oldModifier = old['type'] == 'INCOME' ? -oldAmount : oldAmount;
      await txn.rawUpdate(
        'UPDATE accounts SET balance = balance + ? WHERE id = ?',
        [oldModifier, old['accountId']],
      );

      final newAccount = await txn.query(
        'accounts',
        where: 'id = ?',
        whereArgs: [accountId],
        limit: 1,
      );
      if (newAccount.isEmpty)
        throw StateError('No existe la cuenta $accountId.');
      if (type == 'EXPENSE') {
        final balance = (newAccount.first['balance'] as num? ?? 0).toDouble();
        if (!_isCreditAccount(newAccount.first) &&
            balance - accountAmount < -0.005) {
          throw ArgumentError(
            'Saldo insuficiente. La cuenta tiene ${balance.toStringAsFixed(2)} y el gasto requiere ${accountAmount.toStringAsFixed(2)}.',
          );
        }
      }

      final updated = await txn.update(
        'transactions',
        {
          'accountId': accountId,
          'account': accountName,
          'categoryId': categoryId,
          'category': categoryName,
          'type': type,
          'date': date,
          'description': description,
          'storeName': storeName,
          'locationAddress': locationAddress,
          'latitude': latitude,
          'longitude': longitude,
          'paidBy': paidBy,
          'householdId': isHouseholdExpense ? householdId : null,
          'memberId': memberId,
          'currency': currency,
          'isHousehold': isHouseholdExpense ? 1 : 0,
          'isHouseholdShared':
              isHouseholdExpense && type == 'EXPENSE' && isHouseholdShared
              ? 1
              : 0,
          'accountAmount': accountAmount,
          'exchangeRate': exchangeRate,
          'exchangeRateSource': exchangeRateSource,
          'exchangeRateProvider': exchangeRateProvider,
          'exchangeRateDate': exchangeRateDate,
          'transactionMethod': transactionMethod,
          'itemsJson': items == null ? null : jsonEncode(items),
          'subscriptionId': subscriptionId,
          'subscriptionDueDate': subscriptionDueDate,
          'is_synced': 0,
        },
        where: 'id = ?',
        whereArgs: [id],
      );

      await txn.rawUpdate(
        'UPDATE accounts SET balance = balance + ? WHERE id = ?',
        [type == 'INCOME' ? accountAmount : -accountAmount, accountId],
      );
      await txn.delete(
        'household_expense_shares',
        where: 'transactionId = ?',
        whereArgs: [id],
      );
      if (isHouseholdExpense &&
          isHouseholdShared &&
          type == 'EXPENSE' &&
          householdShares != null) {
        for (final share in householdShares) {
          await txn.insert('household_expense_shares', {
            'transactionId': id,
            'householdId': householdId,
            'memberId': share['memberId'],
            'amount': share['amount'],
            'is_synced': 0,
          });
        }
      }
      if (linkedDebt != null) {
        if (reimbursementPerson == null) {
          await txn.delete(
            'personal_debts',
            where: 'id = ?',
            whereArgs: [linkedDebt['id']],
          );
        } else {
          await txn.update(
            'personal_debts',
            {
              'title': description.trim().isEmpty
                  ? categoryName
                  : description.trim(),
              'creditorName': reimbursementPerson.trim(),
              'accountId': accountId,
              'amount': reimbursementAmount,
              'currency': reimbursementCurrency,
              'status':
                  reimbursementAmount ==
                      ((linkedDebt['paidAmount'] as num?) ?? 0)
                  ? 'PAID'
                  : 'OPEN',
              'is_synced': 0,
            },
            where: 'id = ?',
            whereArgs: [linkedDebt['id']],
          );
        }
      } else if (reimbursementPerson != null) {
        await txn.insert('personal_debts', {
          'title': description.trim().isEmpty
              ? categoryName
              : description.trim(),
          'direction': 'FROM_THIRD_PARTY',
          'creditorName': reimbursementPerson.trim(),
          'accountId': accountId,
          'expenseTransactionId': id,
          'amount': reimbursementAmount,
          'paidAmount': 0,
          'currency': reimbursementCurrency,
          'status': 'OPEN',
          'is_synced': 0,
        });
      }
      return updated;
    });
  }

  static Future<Map<String, dynamic>?> getLocalPersonalDebtForTransaction(
    int transactionId,
  ) async {
    final client = await db;
    final debts = await client.query(
      'personal_debts',
      where: 'expenseTransactionId = ?',
      whereArgs: [transactionId],
      limit: 1,
    );
    return debts.isEmpty ? null : debts.first;
  }

  static Future<int> recordPersonalDebtPayment({
    required int debtId,
    required int accountId,
    required String accountName,
    required double amount,
    required String date,
    required String memberId,
    required String paidBy,
  }) async {
    if (!amount.isFinite || amount <= 0) {
      throw ArgumentError('El monto del pago debe ser mayor que cero.');
    }
    final client = await db;
    return client.transaction((txn) async {
      final debts = await txn.query(
        'personal_debts',
        where: 'id = ?',
        whereArgs: [debtId],
        limit: 1,
      );
      if (debts.isEmpty) throw StateError('No existe la deuda $debtId.');
      final debt = debts.first;
      if (debt['direction'] != 'FROM_THIRD_PARTY') {
        throw StateError('La deuda no corresponde a un reembolso recibido.');
      }
      final total = (debt['amount'] as num).toDouble();
      final paid = (debt['paidAmount'] as num? ?? 0).toDouble();
      if (amount > total - paid + 0.005) {
        throw ArgumentError('El pago supera el saldo pendiente.');
      }
      final currency = debt['currency'] as String? ?? 'PEN';
      final accountRows = await txn.query(
        'accounts',
        where: 'id = ?',
        whereArgs: [accountId],
        limit: 1,
      );
      if (accountRows.isEmpty)
        throw StateError('No existe la cuenta $accountId.');
      if ((accountRows.first['currency'] as String? ?? 'PEN') != currency) {
        throw ArgumentError('La cuenta debe usar la moneda de la deuda.');
      }

      final transactionId = await txn.insert('transactions', {
        'accountId': accountId,
        'category': 'Reembolso',
        'account': accountName,
        'amount': amount,
        'type': 'REIMBURSEMENT',
        'date': date,
        'description':
            'Reembolso de ${debt['title']} • ${debt['creditorName']}',
        'paidBy': paidBy,
        'memberId': memberId,
        'currency': currency,
        'isHousehold': 0,
        'accountAmount': amount,
        'reimbursementDebtId': debtId,
        'is_synced': 0,
      });
      final updatedBalance = await txn.rawUpdate(
        'UPDATE accounts SET balance = balance + ? WHERE id = ?',
        [amount, accountId],
      );
      if (updatedBalance == 0) {
        throw StateError('No existe la cuenta local $accountId.');
      }
      final newPaid = (paid + amount).clamp(0, total).toDouble();
      await txn.update(
        'personal_debts',
        {
          'paidAmount': newPaid,
          'status': newPaid >= total - 0.005 ? 'PAID' : 'OPEN',
          'is_synced': 0,
        },
        where: 'id = ?',
        whereArgs: [debtId],
      );
      return transactionId;
    });
  }

  static Future<int> recordPersonalDebtRepayment({
    required int debtId,
    required int accountId,
    required double amount,
    required String date,
    String? memberId,
    String? paidBy,
  }) async {
    if (!amount.isFinite || amount <= 0) {
      throw ArgumentError('El monto del abono debe ser mayor que cero.');
    }

    final client = await db;
    return client.transaction((txn) async {
      final debts = await txn.query(
        'personal_debts',
        where: 'id = ?',
        whereArgs: [debtId],
        limit: 1,
      );
      if (debts.isEmpty) throw StateError('No existe la deuda $debtId.');
      final debt = debts.first;
      if (debt['direction'] != 'TO_THIRD_PARTY') {
        throw StateError('La deuda no corresponde a un pago a terceros.');
      }

      final total = (debt['amount'] as num).toDouble();
      final paid = (debt['paidAmount'] as num? ?? 0).toDouble();
      if (amount > total - paid + 0.005) {
        throw ArgumentError('El abono supera el saldo pendiente.');
      }

      final currency = debt['currency'] as String? ?? 'PEN';
      final accountRows = await txn.query(
        'accounts',
        where: 'id = ?',
        whereArgs: [accountId],
        limit: 1,
      );
      if (accountRows.isEmpty) {
        throw StateError('No existe la cuenta de salida seleccionada.');
      }
      final account = accountRows.first;
      if ((account['currency'] as String? ?? 'PEN') != currency) {
        throw ArgumentError('La cuenta debe usar la moneda de la deuda.');
      }
      final balance = (account['balance'] as num? ?? 0).toDouble();
      if (!_isCreditAccount(account) && balance - amount < -0.005) {
        throw ArgumentError(
          'Saldo insuficiente. La cuenta tiene ${balance.toStringAsFixed(2)}.',
        );
      }

      final transactionId = await txn.insert('transactions', {
        'accountId': accountId,
        'category': 'Pago de deuda personal',
        'account': account['name'],
        'amount': amount,
        'type': 'EXPENSE',
        'date': date,
        'description':
            'Abono a ${debt['creditorName'] ?? 'tercero'} - ${debt['title']}',
        'paidBy': paidBy,
        'memberId': memberId,
        'currency': currency,
        'isHousehold': 0,
        'transactionMethod': 'Pago de deuda personal',
        'accountAmount': amount,
        'reimbursementDebtId': debtId,
        'is_synced': 0,
      });
      final updatedBalance = await txn.rawUpdate(
        'UPDATE accounts SET balance = balance - ? WHERE id = ?',
        [amount, accountId],
      );
      if (updatedBalance == 0) {
        throw StateError('No existe la cuenta de salida seleccionada.');
      }

      final newPaid = (paid + amount).clamp(0, total).toDouble();
      await txn.update(
        'personal_debts',
        {
          'paidAmount': newPaid,
          'status': newPaid >= total - 0.005 ? 'PAID' : 'OPEN',
          'is_synced': 0,
        },
        where: 'id = ?',
        whereArgs: [debtId],
      );
      return transactionId;
    });
  }

  static Future<int> recordSelfDebtPayment({
    required int debtId,
    required int destinationAccountId,
    required int? sourceAccountId,
    required double amount,
    required String date,
    required String memberId,
    required String paidBy,
  }) async {
    if (!amount.isFinite || amount <= 0) {
      throw ArgumentError('El monto del abono debe ser mayor que cero.');
    }
    if (sourceAccountId == destinationAccountId) {
      throw ArgumentError(
        'La cuenta de origen y la cuenta a reponer deben ser distintas.',
      );
    }

    final client = await db;
    final transferId = sourceAccountId == null ? null : _newStableId();
    return client.transaction((txn) async {
      final debtRows = await txn.query(
        'personal_debts',
        where: 'id = ?',
        whereArgs: [debtId],
        limit: 1,
      );
      if (debtRows.isEmpty) throw StateError('No existe la deuda $debtId.');
      final debt = debtRows.first;
      if (debt['direction'] != 'TO_SELF') {
        throw StateError(
          'La deuda no corresponde a reponer una cuenta propia.',
        );
      }
      if (debt['accountId'] != destinationAccountId) {
        throw StateError('La cuenta destino no corresponde a esta deuda.');
      }

      final total = (debt['amount'] as num).toDouble();
      final paid = (debt['paidAmount'] as num? ?? 0).toDouble();
      if (amount > total - paid + 0.005) {
        throw ArgumentError('El abono supera el saldo pendiente.');
      }

      final currency = debt['currency'] as String? ?? 'PEN';
      final destinationRows = await txn.query(
        'accounts',
        where: 'id = ?',
        whereArgs: [destinationAccountId],
        limit: 1,
      );
      if (destinationRows.isEmpty) {
        throw StateError('No existe la cuenta a reponer.');
      }
      final destination = destinationRows.first;
      final destinationCurrency = destination['currency'] as String? ?? 'PEN';
      if (destinationCurrency != currency) {
        throw ArgumentError(
          'La cuenta a reponer debe usar la moneda de la deuda.',
        );
      }

      if (sourceAccountId == null) {
        await txn.insert('transactions', {
          'accountId': destinationAccountId,
          'category': 'Reposición de cuenta',
          'account': destination['name'],
          'amount': amount,
          'type': 'INCOME',
          'date': date,
          'description': 'Depósito - ${debt['title']}',
          'paidBy': paidBy,
          'memberId': memberId,
          'currency': currency,
          'isHousehold': 0,
          'transactionMethod': 'Depósito',
          'accountAmount': amount,
          'reimbursementDebtId': debtId,
          'is_synced': 0,
        });
        await txn.rawUpdate(
          'UPDATE accounts SET balance = balance + ? WHERE id = ?',
          [amount, destinationAccountId],
        );
      } else {
        final sourceRows = await txn.query(
          'accounts',
          where: 'id = ?',
          whereArgs: [sourceAccountId],
          limit: 1,
        );
        if (sourceRows.isEmpty) {
          throw StateError('No existe la cuenta de origen.');
        }
        final source = sourceRows.first;
        final sourceCurrency = source['currency'] as String? ?? 'PEN';
        if (sourceCurrency != currency) {
          throw ArgumentError(
            'La cuenta de origen debe usar la moneda de la deuda.',
          );
        }
        final sourceBalance = (source['balance'] as num? ?? 0).toDouble();
        if (!_isCreditAccount(source) && sourceBalance - amount < -0.005) {
          throw ArgumentError(
            'Saldo insuficiente. La cuenta tiene ${sourceBalance.toStringAsFixed(2)}.',
          );
        }

        await txn.insert('transactions', {
          'accountId': sourceAccountId,
          'account': source['name'],
          'category': 'Transferencias',
          'amount': amount,
          'type': 'EXPENSE',
          'date': date,
          'description': 'Abono a mi cuenta - ${debt['title']}',
          'paidBy': paidBy,
          'memberId': memberId,
          'currency': currency,
          'transactionMethod': 'Transferencia entre mis cuentas',
          'transferId': transferId,
          'transferAccountId': destinationAccountId,
          'accountAmount': amount,
          'exchangeRateSource': 'SAME_CURRENCY',
          'reimbursementDebtId': debtId,
          'is_synced': 0,
        });
        await txn.insert('transactions', {
          'accountId': destinationAccountId,
          'account': destination['name'],
          'category': 'Transferencias',
          'amount': amount,
          'type': 'INCOME',
          'date': date,
          'description': 'Abono a mi cuenta - ${debt['title']}',
          'paidBy': paidBy,
          'memberId': memberId,
          'currency': currency,
          'transactionMethod': 'Transferencia entre mis cuentas',
          'transferId': transferId,
          'transferAccountId': sourceAccountId,
          'accountAmount': amount,
          'exchangeRateSource': 'SAME_CURRENCY',
          'reimbursementDebtId': debtId,
          'is_synced': 0,
        });
        await txn.rawUpdate(
          'UPDATE accounts SET balance = balance - ? WHERE id = ?',
          [amount, sourceAccountId],
        );
        await txn.rawUpdate(
          'UPDATE accounts SET balance = balance + ? WHERE id = ?',
          [amount, destinationAccountId],
        );
      }

      final newPaid = (paid + amount).clamp(0, total).toDouble();
      await txn.update(
        'personal_debts',
        {
          'paidAmount': newPaid,
          'status': newPaid >= total - 0.005 ? 'PAID' : 'OPEN',
          'is_synced': 0,
        },
        where: 'id = ?',
        whereArgs: [debtId],
      );
      return debtId;
    });
  }

  static Future<int> linkExistingExpenseToSubscription({
    required int transactionId,
    required int subscriptionId,
    required String dueDate,
  }) async {
    final client = await db;
    return client.transaction((txn) async {
      final transactions = await txn.query(
        'transactions',
        columns: ['type', 'subscriptionId', 'transferId'],
        where: 'id = ?',
        whereArgs: [transactionId],
        limit: 1,
      );
      if (transactions.isEmpty) {
        throw StateError('No existe el gasto local $transactionId.');
      }

      final transaction = transactions.first;
      if (transaction['type'] != 'EXPENSE' ||
          transaction['transferId'] != null) {
        throw StateError(
          'Solo se pueden vincular gastos que no sean transferencias.',
        );
      }
      if (transaction['subscriptionId'] != null) {
        throw StateError('Este gasto ya está vinculado a una suscripción.');
      }
      if (await _hasSubscriptionPayment(txn, subscriptionId, dueDate)) {
        throw StateError('Este vencimiento ya tiene un pago vinculado.');
      }

      final updated = await txn.update(
        'transactions',
        {
          'subscriptionId': subscriptionId,
          'subscriptionDueDate': dueDate,
          'is_synced': 0,
        },
        where: 'id = ? AND subscriptionId IS NULL',
        whereArgs: [transactionId],
      );
      if (updated == 0) {
        throw StateError('El gasto ya no está disponible para vincular.');
      }

      await _advanceSubscriptionSchedule(txn, subscriptionId, dueDate);
      return updated;
    });
  }

  static Future<int> deleteLocalTransaction(int id) async {
    final client = await db;
    return client.transaction((txn) async {
      final selected = await txn.query(
        'transactions',
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (selected.isEmpty) return 0;
      final transaction = selected.first;
      final linkedDebtId = transaction['reimbursementDebtId'] as int?;
      if (linkedDebtId != null) {
        final debts = await txn.query(
          'personal_debts',
          where: 'id = ?',
          whereArgs: [linkedDebtId],
          limit: 1,
        );
        final isSelfDebtPayment =
            debts.isNotEmpty && debts.first['direction'] == 'TO_SELF';
        final isPersonalDebtPayment =
            debts.isNotEmpty &&
            debts.first['direction'] == 'TO_THIRD_PARTY' &&
            transaction['type'] == 'EXPENSE';
        if (isSelfDebtPayment || isPersonalDebtPayment) {
          final debt = debts.first;
          final paid = (debt['paidAmount'] as num? ?? 0).toDouble();
          final amount =
              (transaction['accountAmount'] as num? ??
                      transaction['amount'] as num)
                  .toDouble();
          final newPaid = (paid - amount).clamp(0, double.infinity);
          await txn.update(
            'personal_debts',
            {
              'paidAmount': newPaid,
              'status': newPaid >= (debt['amount'] as num).toDouble()
                  ? 'PAID'
                  : 'OPEN',
              'is_synced': 0,
            },
            where: 'id = ?',
            whereArgs: [linkedDebtId],
          );
        }
      }
      if (transaction['type'] == 'REIMBURSEMENT') {
        final debtId = transaction['reimbursementDebtId'] as int?;
        if (debtId != null) {
          final debts = await txn.query(
            'personal_debts',
            where: 'id = ?',
            whereArgs: [debtId],
            limit: 1,
          );
          if (debts.isNotEmpty) {
            final debt = debts.first;
            final paid = (debt['paidAmount'] as num? ?? 0).toDouble();
            final amount =
                (transaction['accountAmount'] as num? ??
                        transaction['amount'] as num)
                    .toDouble();
            final newPaid = (paid - amount).clamp(0, double.infinity);
            await txn.update(
              'personal_debts',
              {
                'paidAmount': newPaid,
                'status': newPaid >= (debt['amount'] as num).toDouble()
                    ? 'PAID'
                    : 'OPEN',
                'is_synced': 0,
              },
              where: 'id = ?',
              whereArgs: [debtId],
            );
          }
        }
      }
      final expenseDebt = await txn.query(
        'personal_debts',
        where: 'expenseTransactionId = ?',
        whereArgs: [id],
      );
      for (final debt in expenseDebt) {
        if (((debt['paidAmount'] as num?) ?? 0) <= 0) {
          await txn.delete(
            'personal_debts',
            where: 'id = ?',
            whereArgs: [debt['id']],
          );
        } else {
          await txn.update(
            'personal_debts',
            {'expenseTransactionId': null, 'is_synced': 0},
            where: 'id = ?',
            whereArgs: [debt['id']],
          );
        }
      }
      final subscriptionId = transaction['subscriptionId'] as int?;
      final subscriptionDueDate = transaction['subscriptionDueDate'] as String?;
      if (transaction['type'] == 'EXPENSE' &&
          subscriptionId != null &&
          subscriptionDueDate != null) {
        final linkedSubscription = await txn.query(
          'subscriptions',
          columns: ['nextAutomaticDate'],
          where: 'id = ?',
          whereArgs: [subscriptionId],
          limit: 1,
        );
        if (linkedSubscription.isNotEmpty) {
          final nextAutomaticDate =
              linkedSubscription.first['nextAutomaticDate'] as String?;
          if (nextAutomaticDate == null ||
              nextAutomaticDate.compareTo(subscriptionDueDate) > 0) {
            await txn.update(
              'subscriptions',
              {'nextAutomaticDate': subscriptionDueDate, 'is_synced': 0},
              where: 'id = ?',
              whereArgs: [subscriptionId],
            );
          }
        }
      }
      final ids = <int>{id};
      final transferId = transaction['transferId'] as String?;
      if (transferId != null) {
        final transferRows = await txn.query(
          'transactions',
          columns: ['id'],
          where: 'transferId = ?',
          whereArgs: [transferId],
        );
        ids.addAll(transferRows.map((row) => row['id'] as int));
      }
      final installmentPlanId = transaction['installmentPlanId'] as String?;
      if (transaction['type'] == 'EXPENSE' && installmentPlanId != null) {
        final installmentRows = await txn.query(
          'transactions',
          columns: ['id'],
          where: 'installmentPlanId = ?',
          whereArgs: [installmentPlanId],
        );
        ids.addAll(installmentRows.map((row) => row['id'] as int));
      }
      final settlements = await txn.query(
        'household_settlements',
        where: 'expenseTransactionId = ? OR incomeTransactionId = ?',
        whereArgs: [id, id],
      );
      for (final settlement in settlements) {
        for (final key in ['expenseTransactionId', 'incomeTransactionId']) {
          final linkedId = settlement[key] as int?;
          if (linkedId != null) ids.add(linkedId);
        }
        await txn.delete(
          'household_settlements',
          where: 'id = ?',
          whereArgs: [settlement['id']],
        );
      }
      final rows = <Map<String, dynamic>>[];
      for (final transactionId in ids) {
        final linked = await txn.query(
          'transactions',
          where: 'id = ?',
          whereArgs: [transactionId],
          limit: 1,
        );
        if (linked.isNotEmpty) rows.add(linked.first);
      }
      for (final row in rows) {
        final amount = (row['accountAmount'] as num? ?? row['amount'] as num)
            .toDouble();
        final reversal =
            row['type'] == 'INCOME' || row['type'] == 'REIMBURSEMENT'
            ? -amount
            : amount;
        await txn.rawUpdate(
          'UPDATE accounts SET balance = balance + ? WHERE id = ?',
          [reversal, row['accountId']],
        );
        await txn.delete(
          'household_expense_shares',
          where: 'transactionId = ?',
          whereArgs: [row['id']],
        );
        await txn.delete(
          'attachments',
          where: 'entityType = ? AND entityId = ?',
          whereArgs: ['TRANSACTION', row['id']],
        );
      }
      for (final transactionId in ids) {
        await txn.delete(
          'transactions',
          where: 'id = ?',
          whereArgs: [transactionId],
        );
      }
      return rows.length;
    });
  }

  static Future<List<Map<String, dynamic>>> getLocalTransactionMethods({
    String? type,
  }) async {
    final client = await db;
    if (type == null)
      return client.query(
        'transaction_methods',
        orderBy: 'isPreferred DESC, isDefault DESC, name COLLATE NOCASE',
      );
    return client.query(
      'transaction_methods',
      where: 'appliesTo = ? OR appliesTo = ?',
      whereArgs: [type, 'BOTH'],
      orderBy: 'isPreferred DESC, isDefault DESC, name COLLATE NOCASE',
    );
  }

  static Future<int> setLocalTransactionMethodPreferred(int id) async {
    final client = await db;
    return client.transaction((txn) async {
      final method = await txn.query(
        'transaction_methods',
        columns: ['id'],
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (method.isEmpty) {
        throw StateError('No existe el medio de pago seleccionado.');
      }
      await txn.update('transaction_methods', {'isPreferred': 0});
      return txn.update(
        'transaction_methods',
        {'isPreferred': 1},
        where: 'id = ?',
        whereArgs: [id],
      );
    });
  }

  static Future<int> insertLocalTransactionMethod({
    required String name,
    required String appliesTo,
  }) async {
    final client = await db;
    final normalizedName = name.trim();
    final existing = await client.query(
      'transaction_methods',
      where: 'LOWER(name) = LOWER(?)',
      whereArgs: [normalizedName],
      limit: 1,
    );
    if (existing.isNotEmpty) {
      throw StateError('Ya existe un tipo de transacción con ese nombre.');
    }
    return client.insert('transaction_methods', {
      'name': normalizedName,
      'appliesTo': appliesTo,
      'isDefault': 0,
      'isPreferred': 0,
      'is_synced': 0,
    });
  }

  static Future<int> deleteLocalTransactionMethod(int id) async {
    final client = await db;
    return client.transaction((txn) async {
      final methods = await txn.query(
        'transaction_methods',
        columns: ['isDefault', 'isPreferred'],
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (methods.isEmpty || methods.first['isDefault'] == 1) return 0;
      final wasPreferred = methods.first['isPreferred'] == 1;
      final deleted = await txn.delete(
        'transaction_methods',
        where: 'id = ?',
        whereArgs: [id],
      );
      if (wasPreferred && deleted > 0) {
        final fallback = await txn.query(
          'transaction_methods',
          columns: ['id'],
          orderBy: 'isDefault DESC, name COLLATE NOCASE',
          limit: 1,
        );
        if (fallback.isNotEmpty) {
          await txn.update(
            'transaction_methods',
            {'isPreferred': 1},
            where: 'id = ?',
            whereArgs: [fallback.first['id']],
          );
        }
      }
      return deleted;
    });
  }

  static Future<int> insertLocalTransfer({
    required int fromAccountId,
    required int toAccountId,
    required double amount,
    required double fromAccountAmount,
    required double toAccountAmount,
    required String date,
    required String description,
    required String householdId,
    required String memberId,
    required String paidBy,
    String currency = 'PEN',
    String exchangeRateSource = 'MANUAL',
    String? exchangeRateProvider,
    String? exchangeRateDate,
  }) async {
    if (fromAccountId == toAccountId) {
      throw ArgumentError(
        'Las cuentas de origen y destino deben ser distintas.',
      );
    }
    if (!amount.isFinite ||
        amount <= 0 ||
        !fromAccountAmount.isFinite ||
        fromAccountAmount <= 0 ||
        !toAccountAmount.isFinite ||
        toAccountAmount <= 0) {
      throw ArgumentError('Los montos de la transferencia deben ser válidos.');
    }
    final client = await db;
    final transferId = _newStableId();
    return client.transaction((txn) async {
      final accounts = await txn.query(
        'accounts',
        where: 'id IN (?, ?)',
        whereArgs: [fromAccountId, toAccountId],
      );
      if (accounts.length != 2)
        throw StateError('No se encontraron ambas cuentas.');
      final from = accounts.firstWhere((a) => a['id'] == fromAccountId);
      final to = accounts.firstWhere((a) => a['id'] == toAccountId);
      final sourceBalance = (from['balance'] as num? ?? 0).toDouble();
      if (!_isCreditAccount(from) &&
          sourceBalance - fromAccountAmount < -0.005) {
        throw ArgumentError(
          'Saldo insuficiente. La cuenta tiene ${sourceBalance.toStringAsFixed(2)} y la transferencia requiere ${fromAccountAmount.toStringAsFixed(2)}.',
        );
      }
      final fromCurrency = from['currency'] as String? ?? 'PEN';
      final toCurrency = to['currency'] as String? ?? 'PEN';
      final sourceSupportsCurrency =
          ExchangeRateService.accountSupportsCurrency(
            accountCurrency: fromCurrency,
            transactionCurrency: currency,
            multiCurrency:
                from['multiCurrency'] == 1 || from['multiCurrency'] == true,
          );
      final destinationSupportsCurrency =
          ExchangeRateService.accountSupportsCurrency(
            accountCurrency: toCurrency,
            transactionCurrency: currency,
            multiCurrency:
                to['multiCurrency'] == 1 || to['multiCurrency'] == true,
          );
      if (!sourceSupportsCurrency ||
          (!destinationSupportsCurrency &&
              !ExchangeRateService.supportsConversion(
                from: currency,
                to: toCurrency,
              ))) {
        throw StateError(
          'Una de las cuentas no admite movimientos en $currency.',
        );
      }
      final fromExchangeRate = fromCurrency == currency
          ? null
          : fromAccountAmount / amount;
      final toExchangeRate = toCurrency == currency
          ? null
          : toAccountAmount / amount;
      final expenseId = await txn.insert('transactions', {
        'accountId': fromAccountId,
        'account': from['name'],
        'category': 'Transferencias',
        'amount': amount,
        'type': 'EXPENSE',
        'date': date,
        'description': description,
        'paidBy': paidBy,
        'memberId': memberId,
        'householdId': householdId,
        'currency': currency,
        'transactionMethod': 'Transferencia entre mis cuentas',
        'transferId': transferId,
        'transferAccountId': toAccountId,
        'accountAmount': fromAccountAmount,
        'exchangeRate': fromExchangeRate,
        'exchangeRateSource': fromCurrency == currency
            ? 'SAME_CURRENCY'
            : exchangeRateSource,
        'exchangeRateProvider': fromCurrency == currency
            ? null
            : exchangeRateProvider,
        'exchangeRateDate': fromCurrency == currency ? null : exchangeRateDate,
        'is_synced': 0,
      });
      await txn.insert('transactions', {
        'accountId': toAccountId,
        'account': to['name'],
        'category': 'Transferencias',
        'amount': amount,
        'type': 'INCOME',
        'date': date,
        'description': description,
        'paidBy': paidBy,
        'memberId': memberId,
        'householdId': householdId,
        'currency': currency,
        'transactionMethod': 'Transferencia entre mis cuentas',
        'transferId': transferId,
        'transferAccountId': fromAccountId,
        'accountAmount': toAccountAmount,
        'exchangeRate': toExchangeRate,
        'exchangeRateSource': toCurrency == currency
            ? 'SAME_CURRENCY'
            : exchangeRateSource,
        'exchangeRateProvider': toCurrency == currency
            ? null
            : exchangeRateProvider,
        'exchangeRateDate': toCurrency == currency ? null : exchangeRateDate,
        'is_synced': 0,
      });
      await txn.rawUpdate(
        'UPDATE accounts SET balance = balance - ? WHERE id = ?',
        [fromAccountAmount, fromAccountId],
      );
      await txn.rawUpdate(
        'UPDATE accounts SET balance = balance + ? WHERE id = ?',
        [toAccountAmount, toAccountId],
      );
      return expenseId;
    });
  }

  static Future<List<Map<String, dynamic>>> getLocalPersonalDebts() async {
    final client = await db;
    return client.query(
      'personal_debts',
      orderBy: 'status ASC, dueDate ASC, id DESC',
    );
  }

  static Future<int> insertLocalPersonalDebt({
    required String title,
    required String direction,
    String? creditorName,
    int? accountId,
    required double amount,
    required String currency,
    String? dueDate,
    String? note,
  }) async {
    final client = await db;
    return client.insert('personal_debts', {
      'title': title.trim(),
      'direction': direction,
      'creditorName': creditorName?.trim(),
      'accountId': accountId,
      'amount': amount,
      'currency': currency,
      'dueDate': dueDate,
      'note': note?.trim(),
      'is_synced': 0,
    });
  }

  static Future<int> updatePersonalDebtPayment({
    required int id,
    required double paidAmount,
  }) async {
    final client = await db;
    final debt = await client.query(
      'personal_debts',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (debt.isEmpty) return 0;
    final total = (debt.first['amount'] as num).toDouble();
    return client.update(
      'personal_debts',
      {
        'paidAmount': paidAmount.clamp(0, total),
        'status': paidAmount >= total ? 'PAID' : 'OPEN',
        'is_synced': 0,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  static Future<void> updateLocalInstallmentPlan({
    required String planId,
    required int total,
    required int paid,
    required double accountAmount,
    required double originalAmount,
    required String currency,
    required double annualTeaPercent,
    required double? principalRemaining,
  }) async {
    final client = await db;
    await client.update(
      'transactions',
      {
        'installmentTotal': total,
        'installmentPaid': paid,
        'installmentAmount': accountAmount,
        'installmentOriginalAmount': originalAmount,
        'installmentCurrency': currency,
        'installmentTea': annualTeaPercent,
        'installmentPrincipalRemaining': principalRemaining,
        'is_synced': 0,
      },
      where: 'installmentPlanId = ? AND type = ?',
      whereArgs: [planId, 'EXPENSE'],
    );
  }

  /// Records an optional debt adjustment, an optional card payment (from a
  /// chosen source account or card-only), and settles selected installment
  /// plans atomically in a single local database transaction.
  static Future<void> recordCardDebtPayment({
    required int cardAccountId,
    int? sourceAccountId,
    required String paymentCurrency,
    required double paymentAmount,
    required double cardPaymentAccountAmount,
    double? sourcePaymentAccountAmount,
    double debtAdjustmentAmount = 0,
    double? cardAdjustmentAccountAmount,
    String? settlementInstallmentPlanId,
    double? installmentPrincipalBalanceAfterPayment,
    required String date,
    required String description,
    String? adjustmentDescription,
    required String householdId,
    required String memberId,
    required String paidBy,
    double? cardExchangeRate,
    double? sourceExchangeRate,
    String exchangeRateSource = 'SAME_CURRENCY',
    String? exchangeRateProvider,
    String? exchangeRateDate,
    List<String> settledPlanIds = const [],
  }) async {
    if (sourceAccountId != null && sourceAccountId == cardAccountId) {
      throw ArgumentError(
        'La cuenta de origen debe ser distinta a la tarjeta.',
      );
    }
    if (!paymentAmount.isFinite ||
        paymentAmount < 0 ||
        !cardPaymentAccountAmount.isFinite ||
        cardPaymentAccountAmount < 0 ||
        !debtAdjustmentAmount.isFinite ||
        (installmentPrincipalBalanceAfterPayment != null &&
            (!installmentPrincipalBalanceAfterPayment.isFinite ||
                installmentPrincipalBalanceAfterPayment < 0))) {
      throw ArgumentError('Los montos del pago de tarjeta no son válidos.');
    }
    final hasPayment = paymentAmount > 0.005;
    final hasAdjustment = debtAdjustmentAmount.abs() > 0.005;
    if (!hasPayment && !hasAdjustment && settledPlanIds.isEmpty) {
      throw ArgumentError(
        'Debes indicar un pago, un ajuste de deuda o cuotas a liquidar.',
      );
    }

    final client = await db;
    await client.transaction((txn) async {
      final cardRows = await txn.query(
        'accounts',
        where: 'id = ?',
        whereArgs: [cardAccountId],
        limit: 1,
      );
      if (cardRows.isEmpty) {
        throw StateError('No existe la tarjeta seleccionada.');
      }
      final card = cardRows.first;
      final cardCurrency = card['currency'] as String? ?? 'PEN';
      final cardSupportsCurrency = ExchangeRateService.accountSupportsCurrency(
        accountCurrency: cardCurrency,
        transactionCurrency: paymentCurrency,
        multiCurrency:
            card['multiCurrency'] == 1 || card['multiCurrency'] == true,
      );
      if (!cardSupportsCurrency) {
        throw StateError(
          'La tarjeta no admite movimientos en $paymentCurrency.',
        );
      }

      if (hasAdjustment) {
        final isCharge = debtAdjustmentAmount > 0;
        final absOriginal = double.parse(
          debtAdjustmentAmount.abs().toStringAsFixed(2),
        );
        final absAccount = double.parse(
          (cardAdjustmentAccountAmount ?? absOriginal).abs().toStringAsFixed(2),
        );
        final sameCurrency =
            cardCurrency.toUpperCase() == paymentCurrency.toUpperCase();
        await txn.insert('transactions', {
          'accountId': cardAccountId,
          'account': card['name'],
          'category': isCharge ? 'Otros gastos' : 'Ajuste de deuda',
          'amount': absOriginal,
          'type': isCharge ? 'EXPENSE' : 'REIMBURSEMENT',
          'date': date,
          'description':
              adjustmentDescription ??
              (isCharge
                  ? 'Ajuste de deuda / intereses de tarjeta'
                  : 'Ajuste / descuento de deuda de tarjeta'),
          'paidBy': paidBy,
          'memberId': memberId,
          'householdId': null,
          'currency': paymentCurrency,
          'isHousehold': 0,
          'isHouseholdShared': 0,
          'accountAmount': absAccount,
          'exchangeRate': sameCurrency ? null : cardExchangeRate,
          'exchangeRateSource': sameCurrency
              ? 'SAME_CURRENCY'
              : exchangeRateSource,
          'exchangeRateProvider': sameCurrency ? null : exchangeRateProvider,
          'exchangeRateDate': sameCurrency ? null : exchangeRateDate,
          'installmentPlanId': settlementInstallmentPlanId,
          'is_synced': 0,
        });
        final adjustmentModifier = isCharge ? -absAccount : absAccount;
        await txn.rawUpdate(
          'UPDATE accounts SET balance = balance + ? WHERE id = ?',
          [adjustmentModifier, cardAccountId],
        );
      }

      if (hasPayment) {
        final roundedPayment = double.parse(paymentAmount.toStringAsFixed(2));
        final roundedCardAccountAmount = double.parse(
          cardPaymentAccountAmount.toStringAsFixed(2),
        );
        final sameCardCurrency =
            cardCurrency.toUpperCase() == paymentCurrency.toUpperCase();

        if (sourceAccountId != null) {
          final sourceRows = await txn.query(
            'accounts',
            where: 'id = ?',
            whereArgs: [sourceAccountId],
            limit: 1,
          );
          if (sourceRows.isEmpty) {
            throw StateError('No existe la cuenta de origen seleccionada.');
          }
          final source = sourceRows.first;
          final sourceCurrency = source['currency'] as String? ?? 'PEN';
          final sourceSupportsCurrency =
              ExchangeRateService.accountSupportsCurrency(
                accountCurrency: sourceCurrency,
                transactionCurrency: paymentCurrency,
                multiCurrency:
                    source['multiCurrency'] == 1 ||
                    source['multiCurrency'] == true,
              );
          if (!sourceSupportsCurrency &&
              !ExchangeRateService.supportsConversion(
                from: paymentCurrency,
                to: sourceCurrency,
              )) {
            throw StateError(
              'La cuenta de origen no admite pagos en $paymentCurrency.',
            );
          }
          final roundedSourceAccountAmount = double.parse(
            (sourcePaymentAccountAmount ?? roundedPayment).toStringAsFixed(2),
          );
          final sameSourceCurrency =
              sourceCurrency.toUpperCase() == paymentCurrency.toUpperCase();
          final transferId = _newStableId();

          await txn.insert('transactions', {
            'accountId': sourceAccountId,
            'account': source['name'],
            'category': 'Pago de tarjeta',
            'amount': roundedPayment,
            'type': 'EXPENSE',
            'date': date,
            'description': '$description (${card['name']})',
            'paidBy': paidBy,
            'memberId': memberId,
            'householdId': householdId,
            'currency': paymentCurrency,
            'transactionMethod': 'Pago de tarjeta',
            'transferId': transferId,
            'transferAccountId': cardAccountId,
            'accountAmount': roundedSourceAccountAmount,
            'exchangeRate': sameSourceCurrency
                ? null
                : (sourceExchangeRate ??
                      roundedSourceAccountAmount / roundedPayment),
            'exchangeRateSource': sameSourceCurrency
                ? 'SAME_CURRENCY'
                : exchangeRateSource,
            'exchangeRateProvider': sameSourceCurrency
                ? null
                : exchangeRateProvider,
            'exchangeRateDate': sameSourceCurrency ? null : exchangeRateDate,
            'is_synced': 0,
          });

          await txn.insert('transactions', {
            'accountId': cardAccountId,
            'account': card['name'],
            'category': 'Pago de tarjeta',
            'amount': roundedPayment,
            'type': 'INCOME',
            'date': date,
            'description': '$description (desde ${source['name']})',
            'paidBy': paidBy,
            'memberId': memberId,
            'householdId': householdId,
            'currency': paymentCurrency,
            'transactionMethod': 'Pago de tarjeta',
            'transferId': transferId,
            'transferAccountId': sourceAccountId,
            'accountAmount': roundedCardAccountAmount,
            'exchangeRate': sameCardCurrency ? null : cardExchangeRate,
            'exchangeRateSource': sameCardCurrency
                ? 'SAME_CURRENCY'
                : exchangeRateSource,
            'exchangeRateProvider': sameCardCurrency
                ? null
                : exchangeRateProvider,
            'exchangeRateDate': sameCardCurrency ? null : exchangeRateDate,
            'installmentPlanId': settlementInstallmentPlanId,
            'is_synced': 0,
          });

          await txn.rawUpdate(
            'UPDATE accounts SET balance = balance - ? WHERE id = ?',
            [roundedSourceAccountAmount, sourceAccountId],
          );
          await txn.rawUpdate(
            'UPDATE accounts SET balance = balance + ? WHERE id = ?',
            [roundedCardAccountAmount, cardAccountId],
          );
        } else {
          await txn.insert('transactions', {
            'accountId': cardAccountId,
            'account': card['name'],
            'category': 'Pago de tarjeta',
            'amount': roundedPayment,
            'type': 'INCOME',
            'date': date,
            'description': description,
            'paidBy': paidBy,
            'memberId': memberId,
            'householdId': null,
            'currency': paymentCurrency,
            'transactionMethod': 'Pago de tarjeta',
            'isHousehold': 0,
            'isHouseholdShared': 0,
            'accountAmount': roundedCardAccountAmount,
            'exchangeRate': sameCardCurrency ? null : cardExchangeRate,
            'exchangeRateSource': sameCardCurrency
                ? 'SAME_CURRENCY'
                : exchangeRateSource,
            'exchangeRateProvider': sameCardCurrency
                ? null
                : exchangeRateProvider,
            'exchangeRateDate': sameCardCurrency ? null : exchangeRateDate,
            'installmentPlanId': settlementInstallmentPlanId,
            'is_synced': 0,
          });
          await txn.rawUpdate(
            'UPDATE accounts SET balance = balance + ? WHERE id = ?',
            [roundedCardAccountAmount, cardAccountId],
          );
        }
      }

      for (final planId in settledPlanIds.toSet()) {
        final planRows = await txn.query(
          'transactions',
          where: 'installmentPlanId = ? AND type = ?',
          whereArgs: [planId, 'EXPENSE'],
          limit: 1,
        );
        if (planRows.isEmpty) continue;
        final planTransactions = await txn.query(
          'transactions',
          where: 'installmentPlanId = ?',
          whereArgs: [planId],
        );
        final settledPaid = CardDebtSettlementService.settledBasePaidValue(
          plan: planRows.first,
          transactions: planTransactions,
        );
        await txn.update(
          'transactions',
          {
            'installmentPaid': settledPaid,
            'installmentPrincipalRemaining':
                planId == settlementInstallmentPlanId
                ? (installmentPrincipalBalanceAfterPayment ?? 0)
                : 0,
            'is_synced': 0,
          },
          where: 'installmentPlanId = ? AND type = ?',
          whereArgs: [planId, 'EXPENSE'],
        );
      }
      if (settlementInstallmentPlanId != null &&
          installmentPrincipalBalanceAfterPayment != null &&
          !settledPlanIds.contains(settlementInstallmentPlanId)) {
        await txn.update(
          'transactions',
          {
            'installmentPrincipalRemaining':
                installmentPrincipalBalanceAfterPayment,
            'is_synced': 0,
          },
          where: 'installmentPlanId = ? AND type = ?',
          whereArgs: [settlementInstallmentPlanId, 'EXPENSE'],
        );
      }
    });
  }

  static Future<Map<String, dynamic>> getLocalHouseholdSettlement({
    required Map<String, dynamic> householdProfile,
    DateTime? now,
  }) async {
    final client = await db;
    final householdId = householdProfile['id'] as String;
    final members = (householdProfile['members'] as List<dynamic>)
        .cast<Map<String, dynamic>>();
    final month = (now ?? DateTime.now()).toIso8601String().substring(0, 7);
    final transactions = await client.query(
      'transactions',
      where:
          'householdId = ? AND isHousehold = 1 AND isHouseholdShared = 1 AND type = ? AND date LIKE ?',
      whereArgs: [householdId, 'EXPENSE', '$month%'],
    );
    final undividedTransactions = await client.query(
      'transactions',
      where:
          'householdId = ? AND isHousehold = 1 AND isHouseholdShared = 0 AND type = ? AND date LIKE ?',
      whereArgs: [householdId, 'EXPENSE', '$month%'],
    );
    final transactionIds = transactions.map((t) => t['id']).toList();
    final shares = transactionIds.isEmpty
        ? <Map<String, dynamic>>[]
        : await client.query(
            'household_expense_shares',
            where:
                'householdId = ? AND transactionId IN (${List.filled(transactionIds.length, '?').join(',')})',
            whereArgs: [householdId, ...transactionIds],
          );
    final sharesByTransaction = <dynamic, List<Map<String, dynamic>>>{};
    for (final share in shares) {
      (sharesByTransaction[share['transactionId']] ??= []).add(share);
    }

    final paid = <String, double>{
      for (final member in members) member['id'] as String: 0,
    };
    final owed = <String, double>{
      for (final member in members) member['id'] as String: 0,
    };
    var total = 0.0;
    final undividedTotal = undividedTransactions.fold<double>(
      0,
      (sum, transaction) =>
          sum +
          (((transaction['accountAmount'] as num?) ??
                  (transaction['amount'] as num))
              .toDouble()),
    );
    for (final transaction in transactions) {
      final amount =
          ((transaction['accountAmount'] as num?) ??
                  (transaction['amount'] as num))
              .toDouble();
      total += amount;
      final payer = transaction['memberId'] as String?;
      if (payer != null) paid[payer] = (paid[payer] ?? 0) + amount;
      final transactionShares = sharesByTransaction[transaction['id']];
      if (transactionShares == null || transactionShares.isEmpty) {
        final fallback = members.isEmpty ? 0 : amount / members.length;
        for (final member in members) {
          final id = member['id'] as String;
          owed[id] = (owed[id] ?? 0) + fallback;
        }
      } else {
        for (final share in transactionShares) {
          final id = share['memberId'] as String;
          owed[id] = (owed[id] ?? 0) + (share['amount'] as num).toDouble();
        }
      }
    }

    final settlementRows = await client.query(
      'household_settlements',
      where: 'householdId = ? AND date LIKE ?',
      whereArgs: [householdId, '$month%'],
    );
    for (final row in settlementRows) {
      final from = row['fromMemberId'] as String;
      final to = row['toMemberId'] as String;
      final amount = (row['amount'] as num).toDouble();
      paid[from] = (paid[from] ?? 0) + amount;
      paid[to] = (paid[to] ?? 0) - amount;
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
    final debts = <Map<String, dynamic>>[];
    var creditorIndex = 0;
    var debtorIndex = 0;
    while (creditorIndex < creditors.length && debtorIndex < debtors.length) {
      final amount = creditors[creditorIndex].value < debtors[debtorIndex].value
          ? creditors[creditorIndex].value
          : debtors[debtorIndex].value;
      debts.add({
        'fromMemberId': debtors[debtorIndex].key,
        'toMemberId': creditors[creditorIndex].key,
        'amount': amount,
      });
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

    String memberName(String id) =>
        members.firstWhere(
              (member) => member['id'] == id,
              orElse: () => {'name': 'Miembro'},
            )['name']
            as String;
    return {
      'totalHouseholdExpense': total,
      'totalHouseholdUndividedExpense': undividedTotal,
      'fairSharePerPerson': members.isEmpty ? 0.0 : total / members.length,
      'breakdown': members
          .map(
            (member) => {
              'id': member['id'],
              'name': member['name'],
              'paid': paid[member['id']] ?? 0,
              'owed': owed[member['id']] ?? 0,
              'balance': balances[member['id']] ?? 0,
            },
          )
          .toList(),
      'debts': debts
          .map(
            (debt) => {
              ...debt,
              'fromName': memberName(debt['fromMemberId'] as String),
              'toName': memberName(debt['toMemberId'] as String),
            },
          )
          .toList(),
    };
  }

  static Future<List<Map<String, dynamic>>> getLocalHouseholdDebts({
    required Map<String, dynamic> householdProfile,
  }) async {
    final client = await db;
    final householdId = householdProfile['id'] as String;
    final members = (householdProfile['members'] as List<dynamic>)
        .cast<Map<String, dynamic>>();
    final expenses = await client.query(
      'transactions',
      where:
          'householdId = ? AND isHousehold = 1 AND isHouseholdShared = 1 AND type = ?',
      whereArgs: [householdId, 'EXPENSE'],
      orderBy: 'date ASC, id ASC',
    );
    final shares = await client.query(
      'household_expense_shares',
      where: 'householdId = ?',
      whereArgs: [householdId],
    );
    final settlements = await client.query(
      'household_settlements',
      where: 'householdId = ?',
      whereArgs: [householdId],
      orderBy: 'date ASC, id ASC',
    );
    return HouseholdDebtService.calculateOpenDebts(
      members: members,
      expenses: expenses,
      shares: shares,
      settlements: settlements,
    );
  }

  static Future<int> insertLocalHouseholdSettlement({
    required String householdId,
    required String fromMemberId,
    required String toMemberId,
    required String registeredByMemberId,
    required double amount,
    required String date,
    required int payerAccountId,
    required int? payerCategoryId,
    required String payerAccountName,
    required String payerCategoryName,
    required int receiverAccountId,
    required int? receiverCategoryId,
    required String receiverAccountName,
    required String receiverCategoryName,
    required String fromName,
    required String toName,
    String currency = 'PEN',
    String? note,
  }) async {
    if (amount <= 0) throw ArgumentError('El monto debe ser mayor que cero.');
    if (fromMemberId == toMemberId) {
      throw ArgumentError('El deudor y el acreedor deben ser distintos.');
    }
    final client = await db;
    return client.transaction((txn) async {
      final expenseTransactionId = await txn.insert('transactions', {
        'accountId': payerAccountId,
        'categoryId': payerCategoryId,
        'account': payerAccountName,
        'category': payerCategoryName,
        'amount': amount,
        'type': 'EXPENSE',
        'date': date,
        'description': 'Pago de deuda a $toName',
        'paidBy': fromName,
        'memberId': fromMemberId,
        'currency': currency,
        'isHousehold': 0,
        'is_synced': 0,
      });
      final updatedPayer = await txn.rawUpdate(
        'UPDATE accounts SET balance = balance - ? WHERE id = ?',
        [amount, payerAccountId],
      );
      if (updatedPayer == 0) {
        throw StateError('No existe la cuenta de salida seleccionada.');
      }

      final incomeTransactionId = await txn.insert('transactions', {
        'accountId': receiverAccountId,
        'categoryId': receiverCategoryId,
        'account': receiverAccountName,
        'category': receiverCategoryName,
        'amount': amount,
        'type': 'INCOME',
        'date': date,
        'description': 'Cobro de deuda de $fromName',
        'paidBy': toName,
        'memberId': toMemberId,
        'currency': currency,
        'isHousehold': 0,
        'is_synced': 0,
      });
      final updatedReceiver = await txn.rawUpdate(
        'UPDATE accounts SET balance = balance + ? WHERE id = ?',
        [amount, receiverAccountId],
      );
      if (updatedReceiver == 0) {
        throw StateError('No existe la cuenta de ingreso seleccionada.');
      }

      return txn.insert('household_settlements', {
        'householdId': householdId,
        'fromMemberId': fromMemberId,
        'toMemberId': toMemberId,
        'registeredByMemberId': registeredByMemberId,
        'amount': amount,
        'date': date,
        'note': note,
        'expenseTransactionId': expenseTransactionId,
        'incomeTransactionId': incomeTransactionId,
        'is_synced': 0,
      });
    });
  }

  static Future<int> insertLocalExternalPaymentIncome({
    required String householdId,
    required String fromMemberId,
    required String toMemberId,
    required String registeredByMemberId,
    required int accountId,
    required int? categoryId,
    required String accountName,
    required String categoryName,
    required double amount,
    required String date,
    required String payerName,
    required String receiverName,
    required String memberId,
    String currency = 'PEN',
    String? note,
  }) async {
    if (amount <= 0) throw ArgumentError('El monto debe ser mayor que cero.');
    final client = await db;
    return client.transaction((txn) async {
      final id = await txn.insert('transactions', {
        'accountId': accountId,
        'categoryId': categoryId,
        'account': accountName,
        'category': categoryName,
        'amount': amount,
        'type': 'INCOME',
        'date': date,
        'description': note?.trim().isNotEmpty == true
            ? note!.trim()
            : 'Pago recibido de $payerName',
        'paidBy': receiverName,
        'memberId': memberId,
        'currency': currency,
        'isHousehold': 0,
        'is_synced': 0,
      });
      final updated = await txn.rawUpdate(
        'UPDATE accounts SET balance = balance + ? WHERE id = ?',
        [amount, accountId],
      );
      if (updated == 0) {
        throw StateError('No existe la cuenta de ingreso seleccionada.');
      }
      await txn.insert('household_settlements', {
        'householdId': householdId,
        'fromMemberId': fromMemberId,
        'toMemberId': toMemberId,
        'registeredByMemberId': registeredByMemberId,
        'amount': amount,
        'date': date,
        'note': note,
        'incomeTransactionId': id,
        'is_synced': 0,
      });
      return id;
    });
  }

  static Future<void> _advanceSubscriptionSchedule(
    DatabaseExecutor executor,
    int subscriptionId,
    String dueDate,
  ) async {
    final subscriptions = await executor.query(
      'subscriptions',
      columns: ['dueDay', 'nextAutomaticDate'],
      where: 'id = ?',
      whereArgs: [subscriptionId],
      limit: 1,
    );
    if (subscriptions.isEmpty) {
      throw StateError('No existe la suscripción local $subscriptionId.');
    }

    final subscription = subscriptions.first;
    final nextAutomaticDate = subscription['nextAutomaticDate'] as String?;
    if (nextAutomaticDate != null && nextAutomaticDate.compareTo(dueDate) > 0) {
      return;
    }

    final nextDueDate = AutomaticPaymentSchedule.nextDueDate(
      AutomaticPaymentSchedule.parseDate(dueDate),
      (subscription['dueDay'] as num).toInt(),
    );
    await executor.update(
      'subscriptions',
      {
        'nextAutomaticDate': AutomaticPaymentSchedule.formatDate(nextDueDate),
        'is_synced': 0,
      },
      where: 'id = ?',
      whereArgs: [subscriptionId],
    );
  }

  static Future<bool> _hasSubscriptionPayment(
    DatabaseExecutor executor,
    int subscriptionId,
    String dueDate,
  ) async {
    final rows = await executor.query(
      'transactions',
      columns: ['id'],
      where: 'subscriptionId = ? AND subscriptionDueDate = ? AND type = ?',
      whereArgs: [subscriptionId, dueDate, 'EXPENSE'],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  static Future<int> processDueAutomaticPayments({
    required Map<String, dynamic> householdProfile,
    DateTime? now,
  }) async {
    final client = await db;
    final currentDate = now ?? DateTime.now();
    final today = DateTime(
      currentDate.year,
      currentDate.month,
      currentDate.day,
    );
    final todayString = AutomaticPaymentSchedule.formatDate(today);
    final householdId = householdProfile['id'] as String?;
    final memberId = householdProfile['ownerId'] as String?;
    final paidBy =
        householdProfile['ownerName'] as String? ?? 'Pago automático';

    final pendingSubscriptions = await client.query(
      'subscriptions',
      where:
          'autoPayment = 1 AND nextAutomaticDate IS NOT NULL AND nextAutomaticDate <= ?',
      whereArgs: [todayString],
      orderBy: 'nextAutomaticDate ASC, id ASC',
    );
    final dailyQuotesByDate = <String, ExchangeRateQuote>{};
    for (final subscription in pendingSubscriptions) {
      final accountId = subscription['accountId'] as int;
      final accountRows = await client.query(
        'accounts',
        where: 'id = ?',
        whereArgs: [accountId],
        limit: 1,
      );
      if (accountRows.isEmpty) {
        throw StateError(
          'No existe la cuenta asociada al pago "${subscription['name']}".',
        );
      }
      final account = accountRows.first;
      final accountCurrency = account['currency'] as String? ?? 'PEN';
      final paymentCurrency = subscription['currency'] as String? ?? 'PEN';
      final multiCurrency =
          account['multiCurrency'] == 1 || account['multiCurrency'] == true;
      if (!ExchangeRateService.accountSupportsCurrency(
        accountCurrency: accountCurrency,
        transactionCurrency: paymentCurrency,
        multiCurrency: multiCurrency,
      )) {
        throw StateError(
          'La cuenta de "${subscription['name']}" no admite movimientos en $paymentCurrency.',
        );
      }

      if (accountCurrency.toUpperCase() == paymentCurrency.toUpperCase()) {
        continue;
      }
      var dueDate = AutomaticPaymentSchedule.parseDate(
        subscription['nextAutomaticDate'] as String,
      );
      while (!dueDate.isAfter(today)) {
        final dateString = AutomaticPaymentSchedule.formatDate(dueDate);
        final alreadyPaid = await _hasSubscriptionPayment(
          client,
          subscription['id'] as int,
          dateString,
        );
        if (!alreadyPaid && !dailyQuotesByDate.containsKey(dateString)) {
          dailyQuotesByDate[dateString] =
              await ExchangeRateService.getUsdToPenQuote(date: dueDate);
        }
        dueDate = AutomaticPaymentSchedule.nextDueDate(
          dueDate,
          subscription['dueDay'] as int,
        );
      }
    }

    return client.transaction((txn) async {
      final dueSubscriptions = await txn.query(
        'subscriptions',
        where:
            'autoPayment = 1 AND nextAutomaticDate IS NOT NULL AND nextAutomaticDate <= ?',
        whereArgs: [todayString],
        orderBy: 'nextAutomaticDate ASC, id ASC',
      );
      var generatedCount = 0;

      for (final subscription in dueSubscriptions) {
        final accountId = subscription['accountId'] as int;
        final categoryId = subscription['categoryId'] as int?;
        if (categoryId == null) {
          throw StateError(
            'El pago automático "${subscription['name']}" no tiene categoría.',
          );
        }
        if (householdId == null || memberId == null) {
          throw StateError('No se pudo identificar al miembro responsable.');
        }

        final accounts = await txn.query(
          'accounts',
          where: 'id = ?',
          whereArgs: [accountId],
          limit: 1,
        );
        if (accounts.isEmpty) {
          throw StateError(
            'No existe la cuenta asociada al pago "${subscription['name']}".',
          );
        }
        final accountCurrency = accounts.first['currency'] as String? ?? 'PEN';
        final paymentCurrency = subscription['currency'] as String? ?? 'PEN';
        final multiCurrency =
            accounts.first['multiCurrency'] == 1 ||
            accounts.first['multiCurrency'] == true;
        if (!ExchangeRateService.accountSupportsCurrency(
          accountCurrency: accountCurrency,
          transactionCurrency: paymentCurrency,
          multiCurrency: multiCurrency,
        )) {
          throw StateError(
            'La cuenta de "${subscription['name']}" ya no admite movimientos en $paymentCurrency.',
          );
        }
        final categories = await txn.query(
          'categories',
          where: 'id = ? AND type = ?',
          whereArgs: [categoryId, 'EXPENSE'],
          limit: 1,
        );
        if (categories.isEmpty) {
          throw StateError(
            'La categoría del pago "${subscription['name']}" ya no existe.',
          );
        }

        final amount = (subscription['amount'] as num).toDouble();
        final isShared = (subscription['isShared'] as int? ?? 0) == 1;
        final subscriptionId = subscription['id'] as int;
        var dueDate = AutomaticPaymentSchedule.parseDate(
          subscription['nextAutomaticDate'] as String,
        );
        while (!dueDate.isAfter(today)) {
          final dueDateString = AutomaticPaymentSchedule.formatDate(dueDate);
          if (await _hasSubscriptionPayment(
            txn,
            subscriptionId,
            dueDateString,
          )) {
            dueDate = AutomaticPaymentSchedule.nextDueDate(
              dueDate,
              subscription['dueDay'] as int,
            );
            continue;
          }
          var accountAmount = amount;
          double? exchangeRate;
          var exchangeRateSource = 'SAME_CURRENCY';
          ExchangeRateQuote? exchangeRateQuote;
          if (accountCurrency.toUpperCase() != paymentCurrency.toUpperCase()) {
            exchangeRateQuote = dailyQuotesByDate[dueDateString];
            if (exchangeRateQuote == null) {
              throw StateError(
                'No se encontró el tipo de cambio diario para $dueDateString.',
              );
            }
            accountAmount = ExchangeRateService.convert(
              amount: amount,
              from: paymentCurrency,
              to: accountCurrency,
              usdToPen: exchangeRateQuote.usdToPen,
            );
            exchangeRate = accountAmount / amount;
            exchangeRateSource = 'DAILY';
          }
          await txn.insert('transactions', {
            'accountId': accountId,
            'categoryId': categoryId,
            'account': accounts.first['name'],
            'category': categories.first['name'],
            'amount': amount,
            'accountAmount': accountAmount,
            'exchangeRate': exchangeRate,
            'exchangeRateSource': exchangeRateSource,
            'exchangeRateProvider': exchangeRateQuote?.provider,
            'exchangeRateDate': exchangeRateQuote?.date
                .toIso8601String()
                .split('T')
                .first,
            'type': 'EXPENSE',
            'date': dueDateString,
            'description': 'Pago automático: ${subscription['name']}',
            'storeName': subscription['name'],
            'paidBy': paidBy,
            'householdId': isShared ? householdId : null,
            'memberId': memberId,
            'currency': paymentCurrency,
            'isHousehold': isShared ? 1 : 0,
            'subscriptionId': subscriptionId,
            'subscriptionDueDate': dueDateString,
            'is_synced': 0,
          });
          final updatedAccounts = await txn.rawUpdate(
            'UPDATE accounts SET balance = balance - ? WHERE id = ?',
            [accountAmount, accountId],
          );
          if (updatedAccounts == 0) {
            throw StateError('No existe la cuenta local $accountId.');
          }

          generatedCount++;
          dueDate = AutomaticPaymentSchedule.nextDueDate(
            dueDate,
            subscription['dueDay'] as int,
          );
        }

        await txn.update(
          'subscriptions',
          {'nextAutomaticDate': AutomaticPaymentSchedule.formatDate(dueDate)},
          where: 'id = ?',
          whereArgs: [subscription['id']],
        );
      }

      return generatedCount;
    });
  }

  // Obtener Transacciones Locales con Filtros
  static Future<List<Map<String, dynamic>>> getLocalTransactions({
    String scope = 'ALL',
    String? search,
    String? type,
    int? accountId,
    int? categoryId,
  }) async {
    final client = await db;
    final conditions = <String>[];
    final args = <dynamic>[];

    if (scope == 'HOUSEHOLD') {
      conditions.add('isHousehold = 1');
    } else if (scope == 'PERSONAL') {
      conditions.add('isHousehold = 0');
    }

    if (type == 'CARD_PAYMENT') {
      conditions.add(
        "(transactionMethod = 'Pago de tarjeta' OR category = 'Pago de tarjeta' OR category = 'Abono de tarjeta')",
      );
    } else if (type == 'TRANSFER') {
      conditions.add("(transferId IS NOT NULL OR type = 'TRANSFER')");
      conditions.add(
        "(transactionMethod != 'Pago de tarjeta' AND category != 'Pago de tarjeta' AND category != 'Abono de tarjeta')",
      );
    } else if (type != null && type.isNotEmpty) {
      conditions.add('type = ?');
      args.add(type);
      conditions.add('transferId IS NULL');
      conditions.add(
        "(transactionMethod != 'Pago de tarjeta' AND category != 'Pago de tarjeta' AND category != 'Abono de tarjeta')",
      );
    }
    if (accountId != null) {
      conditions.add('accountId = ?');
      args.add(accountId);
    }
    if (categoryId != null) {
      conditions.add('categoryId = ?');
      args.add(categoryId);
    }

    if (search != null && search.trim().isNotEmpty) {
      final s = '%${search.trim()}%';
      conditions.add(
        '(description LIKE ? OR storeName LIKE ? OR category LIKE ? OR account LIKE ?)',
      );
      args.addAll([s, s, s, s]);
    }

    return await client.query(
      'transactions',
      where: conditions.isEmpty ? null : conditions.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: 'date DESC, id DESC',
    );
  }

  // Obtener Cuentas Locales
  static Future<List<Map<String, dynamic>>> getLocalAccounts() async {
    final client = await db;
    return await client.query('accounts');
  }

  static Future<List<Map<String, dynamic>>> getLocalAccountsForMember(
    String memberId,
  ) async {
    final client = await db;
    return client.query(
      'accounts',
      where: 'isShared = 1 OR ownerMemberId = ?',
      whereArgs: [memberId],
    );
  }

  static Future<List<Map<String, dynamic>>>
  getLocalAccountsForHouseholdPayments() async {
    final client = await db;
    return client.query(
      'accounts',
      where: 'isShared = 1 OR allowHouseholdPayments = 1',
    );
  }

  static Future<String> getActiveHouseholdMemberId(
    Map<String, dynamic> profile,
  ) async {
    final members = (profile['members'] as List<dynamic>)
        .cast<Map<String, dynamic>>();
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString('active_household_member_id');
    if (saved != null && members.any((member) => member['id'] == saved)) {
      return saved;
    }
    return profile['ownerId'] as String;
  }

  static Future<void> setActiveHouseholdMemberId(String memberId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('active_household_member_id', memberId);
  }

  // Obtener Categorías Locales
  static Future<List<Map<String, dynamic>>> getLocalCategories() async {
    final client = await db;
    return await client.query('categories');
  }

  /// Indica si hay información financiera creada localmente.
  /// Esta consulta nunca contacta al backend.
  static Future<bool> hasLocalFinancialData() async {
    final client = await db;
    final result = await client.rawQuery('''
      SELECT
        (SELECT COUNT(1) FROM accounts) +
        (SELECT COUNT(1) FROM transactions) +
        (SELECT COUNT(1) FROM assets) +
        (SELECT COUNT(1) FROM subscriptions) +
        (SELECT COUNT(1) FROM savings_goals) AS total
    ''');
    return (result.first['total'] as int? ?? 0) > 0;
  }

  static Future<Map<String, dynamic>> getLocalHouseholdProfile() async {
    final client = await db;
    return client.transaction((txn) async {
      var households = await txn.query(
        'local_households',
        where: 'source = ?',
        whereArgs: ['LOCAL'],
        limit: 1,
      );
      if (households.isEmpty) {
        final now = DateTime.now().toUtc().toIso8601String();
        final householdId = _newStableId();
        await txn.insert('local_households', {
          'id': householdId,
          'name': 'Mi hogar',
          'source': 'LOCAL',
          'createdAt': now,
          'updatedAt': now,
          'is_synced': 0,
        });
        households = await txn.query(
          'local_households',
          where: 'id = ?',
          whereArgs: [householdId],
          limit: 1,
        );
      }

      final household = households.first;
      final householdId = household['id'] as String;
      var members = await txn.query(
        'household_members',
        where: 'householdId = ?',
        whereArgs: [householdId],
        orderBy: 'isOwner DESC, createdAt ASC',
      );
      if (!members.any((member) => member['isOwner'] == 1)) {
        final now = DateTime.now().toUtc().toIso8601String();
        await txn.insert('household_members', {
          'id': _newStableId(),
          'householdId': householdId,
          'name': 'Mi perfil',
          'role': 'OWNER',
          'isOwner': 1,
          'isActive': 1,
          'createdAt': now,
          'updatedAt': now,
          'is_synced': 0,
        });
        members = await txn.query(
          'household_members',
          where: 'householdId = ?',
          whereArgs: [householdId],
          orderBy: 'isOwner DESC, createdAt ASC',
        );
      }

      final owner = members.firstWhere((member) => member['isOwner'] == 1);
      await txn.rawUpdate(
        'UPDATE accounts SET ownerMemberId = ? WHERE ownerMemberId IS NULL AND isShared = 0',
        [owner['id']],
      );
      await txn.rawUpdate(
        "UPDATE transactions SET memberId = ? WHERE memberId IS NULL AND (paidBy IS NULL OR paidBy = 'Yo (Local)' OR paidBy = ?)",
        [owner['id'], owner['name']],
      );
      await txn.rawUpdate(
        'UPDATE transactions SET householdId = ? WHERE isHousehold = 1 AND householdId IS NULL AND is_synced = 0',
        [householdId],
      );

      return {
        ...household,
        'ownerId': owner['id'],
        'ownerName': owner['name'],
        'members': members.where((member) => member['isActive'] == 1).toList(),
      };
    });
  }

  static Future<void> updateLocalHouseholdProfile({
    required String householdId,
    required String ownerId,
    required String householdName,
    required String ownerName,
  }) async {
    final client = await db;
    final now = DateTime.now().toUtc().toIso8601String();
    await client.transaction((txn) async {
      await txn.update(
        'local_households',
        {'name': householdName.trim(), 'updatedAt': now, 'is_synced': 0},
        where: 'id = ?',
        whereArgs: [householdId],
      );
      await txn.update(
        'household_members',
        {'name': ownerName.trim(), 'updatedAt': now, 'is_synced': 0},
        where: 'id = ? AND householdId = ? AND isOwner = 1',
        whereArgs: [ownerId, householdId],
      );
    });
  }

  static Future<String> insertLocalHouseholdMember({
    required String householdId,
    required String name,
  }) async {
    final client = await db;
    final now = DateTime.now().toUtc().toIso8601String();
    final memberId = _newStableId();
    await client.insert('household_members', {
      'id': memberId,
      'householdId': householdId,
      'name': name.trim(),
      'role': 'MEMBER',
      'isOwner': 0,
      'isActive': 1,
      'createdAt': now,
      'updatedAt': now,
      'is_synced': 0,
    });
    return memberId;
  }

  static Future<bool> deactivateLocalHouseholdMember(String memberId) async {
    final client = await db;
    final member = await client.query(
      'household_members',
      columns: ['isOwner', 'isActive'],
      where: 'id = ?',
      whereArgs: [memberId],
      limit: 1,
    );
    if (member.isEmpty || member.first['isOwner'] == 1) return false;
    await client.update(
      'household_members',
      {
        'isActive': 0,
        'updatedAt': DateTime.now().toUtc().toIso8601String(),
        'is_synced': 0,
      },
      where: 'id = ?',
      whereArgs: [memberId],
    );
    return true;
  }

  static Future<List<Map<String, dynamic>>> getLocalAccountTypes() async {
    final client = await db;
    return client.query('account_types', orderBy: 'name COLLATE NOCASE');
  }

  static Future<void> saveCloudAccountTypesToLocal(
    List<dynamic> accountTypes,
  ) async {
    final client = await db;
    final batch = client.batch();
    for (final type in accountTypes) {
      if (type is! Map || type['name'] is! String) continue;
      batch.insert('account_types', {
        if (type['id'] is int) 'id': type['id'],
        'name': type['name'],
        'is_synced': 1,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
    await batch.commit(noResult: true);
  }

  // Obtener Bienes Locales
  static Future<List<Map<String, dynamic>>> getLocalAssets() async {
    final client = await db;
    return await client.query('assets', orderBy: 'currentEstimatedValue DESC');
  }

  static Future<List<Map<String, dynamic>>> getLocalAssetLocations({
    bool includeInactive = false,
  }) async {
    final client = await db;
    return client.query(
      'asset_locations',
      where: includeInactive ? null : 'isActive = 1',
      orderBy: 'name COLLATE NOCASE',
    );
  }

  static Future<int> saveLocalAssetLocation({
    int? id,
    required String name,
    required String type,
  }) async {
    final client = await db;
    final normalizedName = name.trim();
    if (normalizedName.isEmpty) {
      throw ArgumentError('El nombre de la ubicación es obligatorio.');
    }
    final values = {'name': normalizedName, 'type': type, 'isActive': 1};
    if (id == null) {
      return client.transaction((transaction) async {
        final locationId = await transaction.insert(
          'asset_locations',
          values,
          conflictAlgorithm: ConflictAlgorithm.abort,
        );
        await _seedDefaultAssetRooms(transaction, locationId);
        return locationId;
      });
    }
    await client.update(
      'asset_locations',
      values,
      where: 'id = ?',
      whereArgs: [id],
    );
    return id;
  }

  static Future<List<Map<String, dynamic>>> getLocalAssetRooms({
    int? locationId,
  }) async {
    final client = await db;
    return client.query(
      'asset_rooms',
      where: locationId == null ? null : 'locationId = ?',
      whereArgs: locationId == null ? null : [locationId],
      orderBy: 'name COLLATE NOCASE',
    );
  }

  static Future<int> saveLocalAssetRoom({
    int? id,
    required int locationId,
    required String name,
  }) async {
    final client = await db;
    final normalizedName = name.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (normalizedName.isEmpty) {
      throw ArgumentError('El nombre del ambiente es obligatorio.');
    }
    return client.transaction((transaction) async {
      final previousRows = id == null
          ? <Map<String, Object?>>[]
          : await transaction.query(
              'asset_rooms',
              where: 'id = ? AND locationId = ?',
              whereArgs: [id, locationId],
              limit: 1,
            );
      final duplicateRows = await transaction.query(
        'asset_rooms',
        where: id == null
            ? 'locationId = ? AND name = ?'
            : 'locationId = ? AND name = ? AND id != ?',
        whereArgs: id == null
            ? [locationId, normalizedName]
            : [locationId, normalizedName, id],
        limit: 1,
      );
      if (duplicateRows.isNotEmpty) {
        if (previousRows.isEmpty) {
          throw StateError('Ese ambiente ya existe en esta ubicación.');
        }
        final previousName = previousRows.single['name'] as String;
        final canonical = duplicateRows.single;
        await transaction.update(
          'assets',
          {'roomLocation': canonical['name']},
          where: 'locationId = ? AND roomLocation = ?',
          whereArgs: [locationId, previousName],
        );
        await transaction.delete(
          'asset_rooms',
          where: 'id = ?',
          whereArgs: [id],
        );
        return canonical['id'] as int;
      }

      if (previousRows.isEmpty) {
        return transaction.insert('asset_rooms', {
          'locationId': locationId,
          'name': normalizedName,
        });
      }
      final previousName = previousRows.single['name'] as String;
      await transaction.update(
        'asset_rooms',
        {'name': normalizedName},
        where: 'id = ?',
        whereArgs: [id],
      );
      await transaction.update(
        'assets',
        {'roomLocation': normalizedName},
        where: 'locationId = ? AND roomLocation = ?',
        whereArgs: [locationId, previousName],
      );
      return id!;
    });
  }

  static Future<bool> deleteLocalAssetRoom({
    required int id,
    required int locationId,
  }) async {
    final client = await db;
    return client.transaction((transaction) async {
      final roomRows = await transaction.query(
        'asset_rooms',
        columns: ['name'],
        where: 'id = ? AND locationId = ?',
        whereArgs: [id, locationId],
        limit: 1,
      );
      if (roomRows.isEmpty) return false;
      final assignments = await transaction.query(
        'assets',
        columns: ['id'],
        where: 'locationId = ? AND roomLocation = ?',
        whereArgs: [locationId, roomRows.single['name']],
        limit: 1,
      );
      if (assignments.isNotEmpty) return false;
      return await transaction.delete(
            'asset_rooms',
            where: 'id = ?',
            whereArgs: [id],
          ) >
          0;
    });
  }

  static Future<bool> deleteLocalAssetLocation(int id) async {
    final client = await db;
    return client.transaction((transaction) async {
      final assetReferences = await transaction.query(
        'assets',
        columns: ['id'],
        where: 'locationId = ?',
        whereArgs: [id],
        limit: 1,
      );
      final movementReferences = await transaction.query(
        'asset_movements',
        columns: ['id'],
        where: 'fromLocationId = ? OR toLocationId = ?',
        whereArgs: [id, id],
        limit: 1,
      );
      if (assetReferences.isNotEmpty || movementReferences.isNotEmpty) {
        return false;
      }
      await transaction.delete(
        'asset_rooms',
        where: 'locationId = ?',
        whereArgs: [id],
      );
      return await transaction.delete(
            'asset_locations',
            where: 'id = ?',
            whereArgs: [id],
          ) >
          0;
    });
  }

  static Future<List<Map<String, dynamic>>> getLocalAssetMovements(
    int assetId,
  ) async {
    final client = await db;
    return client.rawQuery(
      '''
      SELECT movements.*,
        source.name AS fromLocationName,
        destination.name AS toLocationName
      FROM asset_movements AS movements
      LEFT JOIN asset_locations AS source
        ON source.id = movements.fromLocationId
      LEFT JOIN asset_locations AS destination
        ON destination.id = movements.toLocationId
      WHERE movements.assetId = ?
      ORDER BY movements.movedAt DESC, movements.id DESC
      ''',
      [assetId],
    );
  }

  // Obtener Suscripciones Locales
  static Future<List<Map<String, dynamic>>> getLocalSubscriptions() async {
    final client = await db;
    return await client.query('subscriptions', orderBy: 'dueDay ASC');
  }

  // Obtener Metas de Ahorro Locales
  static Future<List<Map<String, dynamic>>> getLocalSavingsGoals() async {
    final client = await db;
    return await client.query('savings_goals');
  }

  // Contar registros pendientes de sincronizar
  static Future<int> getPendingSyncCount() async {
    final client = await db;
    final result = await client.rawQuery('''
      SELECT
        (SELECT COUNT(1) FROM transactions WHERE is_synced = 0) +
        (SELECT COUNT(1) FROM accounts WHERE is_synced = 0) +
        (SELECT COUNT(1) FROM categories WHERE is_synced = 0) +
        (SELECT COUNT(1) FROM assets WHERE is_synced = 0) +
        (SELECT COUNT(1) FROM subscriptions WHERE is_synced = 0) +
        (SELECT COUNT(1) FROM savings_goals WHERE is_synced = 0) AS count
    ''');
    return result.first['count'] as int;
  }

  // =========================================================================
  // GUARDAR DATOS BAJADOS DE LA NUBE (OVERWRITE / REFRESH)
  // =========================================================================
  static Future<void> saveCloudDataToLocal({
    required List<dynamic> accounts,
    required List<dynamic> categories,
    required List<dynamic> transactions,
    required List<dynamic> assets,
    required List<dynamic> subscriptions,
    required List<dynamic> savingsGoals,
  }) async {
    final client = await db;
    final preferredAccountRows = await client.query(
      'accounts',
      columns: ['id'],
      where: 'isPreferredForTransactions = 1',
      limit: 1,
    );
    final preferredAccountId = preferredAccountRows.isEmpty
        ? null
        : preferredAccountRows.first['id'];
    final savedCategoryIcons = await client.query(
      'categories',
      columns: ['name', 'type', 'iconCodePoint', 'iconEmoji'],
      where: 'iconCodePoint IS NOT NULL OR iconEmoji IS NOT NULL',
    );
    final categoryIcons = {
      for (final category in savedCategoryIcons)
        '${category['name']}|${category['type']}': {
          'iconCodePoint': category['iconCodePoint'],
          'iconEmoji': category['iconEmoji'],
        },
    };
    final existingSubscriptions = await client.query(
      'subscriptions',
      where: 'is_synced = 1',
    );
    final defaultAssetLocationId = await _ensureDefaultAssetLocation(client);
    final retainedSubscriptionIds = <int>{};
    final batch = client.batch();

    // Guardar Cuentas
    batch.delete('accounts', where: 'is_synced = 1');
    for (var a in accounts) {
      batch.insert('accounts', {
        'id': a['id'],
        'name': a['name'],
        'type': a['type'],
        'balance': a['balance'],
        'currency': a['currency'],
        'isShared': a['isShared'] == true ? 1 : 0,
        'statementDay': a['statementDay'],
        'paymentDueDay': a['paymentDueDay'],
        'installmentTea': a['installmentTea'] ?? 0,
        'accountTypeId': a['accountTypeId'] ?? 1,
        'isPreferredForTransactions': a['id'] == preferredAccountId ? 1 : 0,
        'is_synced': 1,
      });
    }

    // Guardar Categorías
    batch.delete('categories', where: 'is_synced = 1');
    for (var c in categories) {
      batch.insert('categories', {
        'id': c['id'],
        'name': c['name'],
        'type': c['type'],
        'color': c['color'] ?? '#6BA292',
        'iconCodePoint':
            c['iconCodePoint'] ??
            categoryIcons['${c['name']}|${c['type']}']?['iconCodePoint'],
        'iconEmoji':
            c['iconEmoji'] ??
            categoryIcons['${c['name']}|${c['type']}']?['iconEmoji'],
        'is_synced': 1,
      });
    }

    // Guardar Transacciones
    batch.delete('transactions', where: 'is_synced = 1');
    final accountIds = {
      for (final account in accounts)
        if (account['name'] != null) account['name']: account['id'],
    };
    final categoryIds = {
      for (final category in categories)
        if (category['name'] != null) category['name']: category['id'],
    };
    for (var t in transactions) {
      batch.insert('transactions', {
        'cloudId': t['id'],
        'accountId': accountIds[t['account']] ?? 0,
        'categoryId': categoryIds[t['category']],
        'category': t['category'],
        'account': t['account'],
        'amount': t['amount'],
        'type': t['type'],
        'date': t['date'],
        'description': t['description'],
        'storeName': t['storeName'],
        'locationAddress': t['locationAddress'],
        'latitude': t['latitude'],
        'longitude': t['longitude'],
        'paidBy': t['paidBy'],
        'currency': t['currency'] ?? 'PEN',
        'isHousehold': t['isHousehold'] == true ? 1 : 0,
        'isHouseholdShared': t['isHouseholdShared'] == true ? 1 : 0,
        'is_synced': 1,
      });
    }

    // Guardar Bienes
    batch.delete('assets', where: 'is_synced = 1');
    for (var ast in assets) {
      final rawCategoriesJson = ast['categoriesJson'];
      final rawCategories = ast['categories'];
      final categoriesJson = rawCategoriesJson is String
          ? rawCategoriesJson
          : rawCategories is List
          ? jsonEncode(rawCategories)
          : jsonEncode([
              rawCategories is String ? rawCategories : ast['category'],
            ]);
      batch.insert('assets', {
        'cloudId': ast['id'],
        'name': ast['name'],
        'category': ast['category'],
        'purchasePrice': ast['purchasePrice'],
        'currentEstimatedValue': ast['currentEstimatedValue'],
        'roomLocation': ast['roomLocation'],
        'locationId': ast['locationId'] ?? defaultAssetLocationId,
        'locationStatus': ast['locationStatus'] ?? 'AT_LOCATION',
        'responsiblePerson': ast['responsiblePerson'],
        'categoriesJson': categoriesJson,
        'origin': ast['origin'],
        'purchaseDate': ast['purchaseDate'],
        'warrantyExpirationDate': ast['warrantyExpirationDate'],
        'isShared': ast['isShared'] == true ? 1 : 0,
        'is_synced': 1,
      });
    }

    // Guardar Suscripciones
    batch.delete('subscriptions', where: 'is_synced = 1');
    for (var s in subscriptions) {
      Map<String, dynamic>? existingSubscription;
      for (final candidate in existingSubscriptions) {
        if (retainedSubscriptionIds.contains(candidate['id'])) continue;
        if (candidate['name'] == s['name'] &&
            (candidate['amount'] as num).toDouble() ==
                (s['amount'] as num).toDouble() &&
            (candidate['currency'] ?? 'PEN') == (s['currency'] ?? 'PEN') &&
            candidate['dueDay'] == s['dueDay'] &&
            candidate['accountId'] == s['accountId']) {
          existingSubscription = candidate;
          retainedSubscriptionIds.add(candidate['id'] as int);
          break;
        }
      }
      final categoryName = existingSubscription?['categoryName'] as String?;
      final retainedCategoryId = existingSubscription == null
          ? null
          : existingSubscription['categoryId'];
      final categoryId = categoryName == null
          ? retainedCategoryId
          : categoryIds[categoryName] ?? retainedCategoryId;
      batch.insert('subscriptions', {
        if (existingSubscription != null) 'id': existingSubscription['id'],
        'cloudId': s['id'],
        'name': s['name'],
        'amount': s['amount'],
        'amountType':
            existingSubscription?['amountType'] ?? s['amountType'] ?? 'FIXED',
        'currency': s['currency'] ?? 'PEN',
        'dueDay': s['dueDay'],
        'accountId': s['accountId'],
        'accountName': s['accountName'],
        'autoPayment': existingSubscription?['autoPayment'] ?? 0,
        'categoryId': categoryId,
        'categoryName': categoryName,
        'nextAutomaticDate': existingSubscription?['nextAutomaticDate'],
        'reminderEnabled': existingSubscription?['reminderEnabled'] ?? 1,
        'reminderDaysBefore': existingSubscription?['reminderDaysBefore'] ?? 5,
        'isShared': s['isShared'] == true ? 1 : 0,
        'is_synced': 1,
      });
    }

    // Guardar Metas
    batch.delete('savings_goals', where: 'is_synced = 1');
    for (var g in savingsGoals) {
      batch.insert('savings_goals', {
        'cloudId': g['id'],
        'name': g['name'],
        'targetAmount': g['targetAmount'],
        'currentSavedAmount': g['currentSavedAmount'],
        'currency': g['currency'] ?? 'PEN',
        'isShared': g['isShared'] == true ? 1 : 0,
        'is_synced': 1,
      });
    }

    await batch.commit(noResult: true);
    final preferredAccount = await client.query(
      'accounts',
      columns: ['id'],
      where: 'isPreferredForTransactions = 1',
      limit: 1,
    );
    if (preferredAccount.isEmpty) {
      final fallbackAccount = await client.query(
        'accounts',
        columns: ['id'],
        where: 'availableForUse = 1',
        orderBy: 'id',
        limit: 1,
      );
      if (fallbackAccount.isNotEmpty) {
        await client.update(
          'accounts',
          {'isPreferredForTransactions': 1},
          where: 'id = ?',
          whereArgs: [fallbackAccount.first['id']],
        );
      }
    }
  }

  // CREAR CUENTA EN SQLITE LOCAL
  static Future<int> insertLocalAccount({
    required String name,
    required int accountTypeId,
    required String typeName,
    required double initialBalance,
    required String currency,
    required bool isShared,
    required String ownerMemberId,
    required bool allowHouseholdPayments,
    bool multiCurrency = false,
    bool availableForUse = true,
    int? statementDay,
    int? paymentDueDay,
    double installmentTea = 0,
    double minimumPaymentPercentage = 0,
    bool isPreferredForTransactions = false,
  }) async {
    final client = await db;
    return client.transaction((txn) async {
      final existingPreferred = await txn.query(
        'accounts',
        columns: ['id'],
        where: 'isPreferredForTransactions = 1',
        limit: 1,
      );
      final makePreferred =
          isPreferredForTransactions || existingPreferred.isEmpty;
      if (makePreferred) {
        await txn.update('accounts', {'isPreferredForTransactions': 0});
      }
      return txn.insert('accounts', {
        'name': name,
        'accountTypeId': accountTypeId,
        'type': typeName,
        'balance': initialBalance,
        'currency': currency,
        'isShared': isShared ? 1 : 0,
        'ownerMemberId': isShared ? null : ownerMemberId,
        'allowHouseholdPayments': isShared || allowHouseholdPayments ? 1 : 0,
        'multiCurrency': multiCurrency ? 1 : 0,
        'availableForUse': availableForUse ? 1 : 0,
        'isPreferredForTransactions': makePreferred ? 1 : 0,
        'statementDay': statementDay,
        'paymentDueDay': paymentDueDay,
        'installmentTea': installmentTea,
        'minimumPaymentPercentage': minimumPaymentPercentage,
        'is_synced': 0,
      });
    });
  }

  // EDITAR CUENTA EN SQLITE LOCAL
  static Future<int> updateLocalAccount({
    required int id,
    required String name,
    required int accountTypeId,
    required String typeName,
    required String currency,
    required bool isShared,
    required String ownerMemberId,
    required bool allowHouseholdPayments,
    bool multiCurrency = false,
    bool availableForUse = true,
    int? statementDay,
    int? paymentDueDay,
    double installmentTea = 0,
    double minimumPaymentPercentage = 0,
    bool? isPreferredForTransactions,
  }) async {
    final client = await db;
    return client.transaction((txn) async {
      if (isPreferredForTransactions == true) {
        await txn.update(
          'accounts',
          {'isPreferredForTransactions': 0},
          where: 'id != ?',
          whereArgs: [id],
        );
      }
      final values = <String, Object?>{
        'name': name,
        'accountTypeId': accountTypeId,
        'type': typeName,
        'currency': currency,
        'isShared': isShared ? 1 : 0,
        'ownerMemberId': isShared ? null : ownerMemberId,
        'allowHouseholdPayments': isShared || allowHouseholdPayments ? 1 : 0,
        'multiCurrency': multiCurrency ? 1 : 0,
        'availableForUse': availableForUse ? 1 : 0,
        'statementDay': statementDay,
        'paymentDueDay': paymentDueDay,
        'installmentTea': installmentTea,
        'minimumPaymentPercentage': minimumPaymentPercentage,
        'is_synced': 0,
      };
      if (isPreferredForTransactions != null) {
        values['isPreferredForTransactions'] = isPreferredForTransactions
            ? 1
            : 0;
      }
      final updated = await txn.update(
        'accounts',
        values,
        where: 'id = ?',
        whereArgs: [id],
      );
      if (updated > 0 && isPreferredForTransactions == false) {
        final preferred = await txn.query(
          'accounts',
          columns: ['id'],
          where: 'isPreferredForTransactions = 1',
          limit: 1,
        );
        if (preferred.isEmpty) {
          final fallback = await txn.query(
            'accounts',
            columns: ['id'],
            where: 'id != ? AND availableForUse = 1',
            whereArgs: [id],
            orderBy: 'id',
            limit: 1,
          );
          await txn.update(
            'accounts',
            {'isPreferredForTransactions': 1},
            where: 'id = ?',
            whereArgs: [fallback.isEmpty ? id : fallback.first['id']],
          );
        }
      }
      return updated;
    });
  }

  static Future<List<Map<String, dynamic>>> getCardPaymentSchedules(
    int accountId,
  ) async {
    final client = await db;
    return client.query(
      'card_payment_schedules',
      where: 'accountId = ?',
      whereArgs: [accountId],
      orderBy: 'billingMonth ASC',
    );
  }

  static Future<int> upsertCardPaymentSchedule({
    required int accountId,
    required String billingMonth,
    required DateTime statementDate,
    DateTime? paymentDueDate,
    double? minimumPaymentAmount,
  }) async {
    final client = await db;
    final values = {
      'accountId': accountId,
      'billingMonth': billingMonth,
      'statementDate':
          '${statementDate.year.toString().padLeft(4, '0')}-'
          '${statementDate.month.toString().padLeft(2, '0')}-'
          '${statementDate.day.toString().padLeft(2, '0')}',
      'paymentDueDate': paymentDueDate == null
          ? null
          : '${paymentDueDate.year.toString().padLeft(4, '0')}-'
                '${paymentDueDate.month.toString().padLeft(2, '0')}-'
                '${paymentDueDate.day.toString().padLeft(2, '0')}',
      'minimumPaymentAmount': minimumPaymentAmount,
      'is_synced': 0,
    };
    return client.insert(
      'card_payment_schedules',
      values,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  static Future<int> deleteCardPaymentSchedule(int id) async {
    final client = await db;
    return client.delete(
      'card_payment_schedules',
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  // ELIMINAR CUENTA EN SQLITE LOCAL
  static Future<int> deleteLocalAccount(int id) async {
    final client = await db;
    return client.transaction((txn) async {
      final deleted = await txn.delete(
        'accounts',
        where: 'id = ?',
        whereArgs: [id],
      );
      if (deleted == 0) return 0;
      final preferred = await txn.query(
        'accounts',
        columns: ['id'],
        where: 'isPreferredForTransactions = 1',
        limit: 1,
      );
      if (preferred.isEmpty) {
        final fallback = await txn.query(
          'accounts',
          columns: ['id'],
          where: 'availableForUse = 1',
          orderBy: 'id',
          limit: 1,
        );
        if (fallback.isNotEmpty) {
          await txn.update(
            'accounts',
            {'isPreferredForTransactions': 1},
            where: 'id = ?',
            whereArgs: [fallback.first['id']],
          );
        }
      }
      return deleted;
    });
  }

  static Future<int> insertLocalCategory({
    required String name,
    required String type,
    int? iconCodePoint,
    String? iconEmoji,
  }) async {
    final client = await db;
    final existing = await client.query(
      'categories',
      where: 'LOWER(name) = LOWER(?) AND type = ?',
      whereArgs: [name.trim(), type],
      limit: 1,
    );
    if (existing.isNotEmpty) {
      throw StateError('Ya existe una categoría con ese nombre y tipo.');
    }
    return client.insert('categories', {
      'name': name,
      'type': type,
      'color': '#6BA292',
      'iconCodePoint': iconCodePoint,
      'iconEmoji': iconEmoji,
      'is_synced': 0,
    });
  }

  static Future<int> updateLocalCategoryEmoji({
    required int id,
    required String iconEmoji,
  }) async {
    final client = await db;
    return client.update(
      'categories',
      {
        'iconEmoji': iconEmoji.trim().isEmpty ? null : iconEmoji.trim(),
        'iconCodePoint': null,
        'is_synced': 0,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  static Future<int> deleteLocalCategory(int id) async {
    final client = await db;
    return client.delete('categories', where: 'id = ?', whereArgs: [id]);
  }

  static Future<int> insertLocalAccountType(String name) async {
    final client = await db;
    final normalizedName = name.trim();
    final existing = await client.query(
      'account_types',
      where: 'LOWER(name) = LOWER(?)',
      whereArgs: [normalizedName],
      limit: 1,
    );
    if (existing.isNotEmpty) {
      throw StateError('Ya existe un tipo de cuenta con ese nombre.');
    }
    return client.insert('account_types', {
      'name': normalizedName,
      'is_synced': 0,
    });
  }

  static Future<bool> deleteLocalAccountType(int id) async {
    final client = await db;
    final accountsUsingType = await client.query(
      'accounts',
      columns: ['id'],
      where: 'accountTypeId = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (accountsUsingType.isNotEmpty) return false;
    final deleted = await client.delete(
      'account_types',
      where: 'id = ?',
      whereArgs: [id],
    );
    return deleted > 0;
  }

  static Future<int> insertLocalAsset({
    required String name,
    required String category,
    required double purchasePrice,
    required double currentEstimatedValue,
    String? roomLocation,
    String? warrantyExpirationDate,
    List<String> categories = const [],
    String? customCategory,
    String? origin,
    String? purchaseDate,
    int? locationId,
    String locationStatus = 'AT_LOCATION',
    String? responsiblePerson,
    required bool isShared,
  }) async {
    final client = await db;
    return client.transaction((transaction) async {
      final defaultLocationId =
          locationId ?? await _ensureDefaultAssetLocation(transaction);
      final normalizedResponsible = responsiblePerson?.trim();
      final id = await transaction.insert('assets', {
        'name': name,
        'category': category,
        'purchasePrice': purchasePrice,
        'currentEstimatedValue': currentEstimatedValue,
        'roomLocation': roomLocation,
        'locationId': defaultLocationId,
        'locationStatus': locationStatus,
        'responsiblePerson': normalizedResponsible?.isEmpty == true
            ? null
            : normalizedResponsible,
        'categoriesJson': jsonEncode(categories),
        'customCategory': customCategory?.trim().isEmpty == true
            ? null
            : customCategory?.trim(),
        'origin': origin?.trim().isEmpty == true ? null : origin?.trim(),
        'purchaseDate': purchaseDate,
        'warrantyExpirationDate': warrantyExpirationDate,
        'isShared': isShared ? 1 : 0,
        'is_synced': 0,
      });
      await transaction.insert('asset_movements', {
        'assetId': id,
        'toLocationId': defaultLocationId,
        'toRoomLocation': roomLocation?.trim().isEmpty == true
            ? null
            : roomLocation?.trim(),
        'toStatus': locationStatus,
        'toResponsiblePerson': normalizedResponsible?.isEmpty == true
            ? null
            : normalizedResponsible,
        'movedAt': DateTime.now().toIso8601String(),
      });
      return id;
    });
  }

  static String _notionAssetImportKey({
    required String name,
    required double purchasePrice,
    required List<String> categories,
    required String? origin,
    required String? purchaseDate,
  }) {
    final normalizedCategories =
        categories.map((category) => category.trim().toLowerCase()).toList()
          ..sort();
    return jsonEncode([
      name.trim().toLowerCase(),
      purchasePrice.toStringAsFixed(2),
      normalizedCategories,
      origin?.trim().toLowerCase() ?? '',
      purchaseDate?.trim() ?? '',
    ]);
  }

  static Future<({int imported, int skipped})> importNotionAssets(
    List<NotionAssetImportRow> rows,
  ) async {
    final client = await db;
    return client.transaction((transaction) async {
      await _syncAssetCategoriesToCatalog(
        transaction,
        rows.expand((row) => row.categories),
      );
      final existing = await transaction.query(
        'assets',
        columns: [
          'name',
          'purchasePrice',
          'category',
          'categoriesJson',
          'origin',
          'purchaseDate',
        ],
      );
      final existingCounts = <String, int>{};
      for (final asset in existing) {
        final rawCategories = asset['categoriesJson'] as String?;
        final decodedCategories = rawCategories == null
            ? null
            : jsonDecode(rawCategories);
        final categories = decodedCategories is List
            ? decodedCategories.whereType<String>().toList()
            : [asset['category'] as String? ?? ''];
        final key = _notionAssetImportKey(
          name: asset['name'] as String? ?? '',
          purchasePrice: (asset['purchasePrice'] as num?)?.toDouble() ?? 0,
          categories: categories,
          origin: asset['origin'] as String?,
          purchaseDate: asset['purchaseDate'] as String?,
        );
        existingCounts.update(key, (count) => count + 1, ifAbsent: () => 1);
      }

      var imported = 0;
      var skipped = 0;
      for (final row in rows) {
        final key = _notionAssetImportKey(
          name: row.name,
          purchasePrice: row.purchasePrice,
          categories: row.categories,
          origin: row.origin,
          purchaseDate: null,
        );
        final existingCount = existingCounts[key] ?? 0;
        if (existingCount > 0) {
          existingCounts[key] = existingCount - 1;
          skipped++;
          continue;
        }
        await transaction.insert('assets', {
          'name': row.name,
          'category': row.categories.first,
          'purchasePrice': row.purchasePrice,
          'currentEstimatedValue': row.purchasePrice,
          'categoriesJson': jsonEncode(row.categories),
          'locationId': await _ensureDefaultAssetLocation(transaction),
          'locationStatus': 'AT_LOCATION',
          'origin': row.origin,
          'purchaseDate': null,
          'isShared': 0,
          'is_synced': 0,
        });
        imported++;
      }
      return (imported: imported, skipped: skipped);
    });
  }

  static Future<int> updateLocalAsset({
    required int id,
    required String name,
    required String category,
    required double purchasePrice,
    required double currentEstimatedValue,
    required List<String> categories,
    String? customCategory,
    String? roomLocation,
    String? origin,
    String? purchaseDate,
    String? warrantyExpirationDate,
    int? locationId,
    String locationStatus = 'AT_LOCATION',
    String? responsiblePerson,
    required bool isShared,
  }) async {
    final client = await db;
    return client.transaction((transaction) async {
      final previousRows = await transaction.query(
        'assets',
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (previousRows.isEmpty) return 0;
      final previous = previousRows.single;
      final targetLocationId =
          locationId ??
          previous['locationId'] as int? ??
          await _ensureDefaultAssetLocation(transaction);
      final normalizedRoom = roomLocation?.trim();
      final normalizedResponsible = responsiblePerson?.trim();
      final normalizedRoomValue = normalizedRoom?.isEmpty == true
          ? null
          : normalizedRoom;
      final normalizedResponsibleValue = normalizedResponsible?.isEmpty == true
          ? null
          : normalizedResponsible;
      final values = {
        'name': name.trim(),
        'category': category,
        'purchasePrice': purchasePrice,
        'currentEstimatedValue': currentEstimatedValue,
        'categoriesJson': jsonEncode(categories),
        'customCategory': customCategory?.trim().isEmpty == true
            ? null
            : customCategory?.trim(),
        'roomLocation': normalizedRoomValue,
        'locationId': targetLocationId,
        'locationStatus': locationStatus,
        'responsiblePerson': normalizedResponsibleValue,
        'origin': origin?.trim().isEmpty == true ? null : origin?.trim(),
        'purchaseDate': purchaseDate,
        'warrantyExpirationDate': warrantyExpirationDate,
        'isShared': isShared ? 1 : 0,
        'is_synced': 0,
      };
      final updated = await transaction.update(
        'assets',
        values,
        where: 'id = ?',
        whereArgs: [id],
      );
      final previousLocationId = previous['locationId'] as int?;
      final previousRoom = previous['roomLocation'] as String?;
      final previousStatus =
          previous['locationStatus'] as String? ?? 'AT_LOCATION';
      final previousResponsible = previous['responsiblePerson'] as String?;
      if (previousLocationId != targetLocationId ||
          previousRoom != normalizedRoomValue ||
          previousStatus != locationStatus ||
          previousResponsible != normalizedResponsibleValue) {
        await transaction.insert('asset_movements', {
          'assetId': id,
          'fromLocationId': previousLocationId,
          'toLocationId': targetLocationId,
          'fromRoomLocation': previousRoom,
          'toRoomLocation': normalizedRoomValue,
          'fromStatus': previousStatus,
          'toStatus': locationStatus,
          'fromResponsiblePerson': previousResponsible,
          'toResponsiblePerson': normalizedResponsibleValue,
          'movedAt': DateTime.now().toIso8601String(),
        });
      }
      return updated;
    });
  }

  static Future<({bool deleted, List<String> attachmentPaths})>
  deleteLocalAsset(int id) async {
    final client = await db;
    return client.transaction((transaction) async {
      final deleted = await transaction.delete(
        'assets',
        where: 'id = ?',
        whereArgs: [id],
      );
      if (deleted == 0) {
        return (deleted: false, attachmentPaths: <String>[]);
      }

      await transaction.delete(
        'asset_movements',
        where: 'assetId = ?',
        whereArgs: [id],
      );
      final attachmentRows = await transaction.query(
        'attachments',
        columns: ['filePath'],
        where: 'entityType = ? AND entityId = ?',
        whereArgs: ['ASSET', id],
      );
      await transaction.delete(
        'attachments',
        where: 'entityType = ? AND entityId = ?',
        whereArgs: ['ASSET', id],
      );
      return (
        deleted: true,
        attachmentPaths: attachmentRows
            .map((attachment) => attachment['filePath'])
            .whereType<String>()
            .toList(),
      );
    });
  }

  static Future<int> insertLocalSubscription({
    required String name,
    required double amount,
    String amountType = 'FIXED',
    required String currency,
    required int dueDay,
    required int accountId,
    required String accountName,
    required bool isShared,
    required bool autoPayment,
    int? categoryId,
    String? categoryName,
    String? nextAutomaticDate,
    bool reminderEnabled = true,
    int reminderDaysBefore = 5,
  }) async {
    if (autoPayment &&
        (categoryId == null ||
            categoryName == null ||
            nextAutomaticDate == null)) {
      throw ArgumentError(
        'Los pagos automáticos requieren categoría y próximo vencimiento.',
      );
    }
    final client = await db;
    return client.insert('subscriptions', {
      'name': name,
      'amount': amount,
      'amountType': amountType,
      'currency': currency,
      'dueDay': dueDay,
      'accountId': accountId,
      'accountName': accountName,
      'autoPayment': autoPayment ? 1 : 0,
      'categoryId': categoryId,
      'categoryName': categoryName,
      'nextAutomaticDate': nextAutomaticDate,
      'reminderEnabled': reminderEnabled ? 1 : 0,
      'reminderDaysBefore': reminderDaysBefore.clamp(0, 30),
      'isShared': isShared ? 1 : 0,
      'is_synced': 0,
    });
  }

  static Future<int> updateLocalSubscriptionAutomation({
    required int id,
    required bool autoPayment,
    String amountType = 'FIXED',
    int? categoryId,
    String? categoryName,
    String? nextAutomaticDate,
    bool reminderEnabled = true,
    int reminderDaysBefore = 5,
  }) async {
    if (autoPayment &&
        (categoryId == null ||
            categoryName == null ||
            nextAutomaticDate == null)) {
      throw ArgumentError(
        'Los pagos automáticos requieren categoría y próximo vencimiento.',
      );
    }
    final client = await db;
    return client.update(
      'subscriptions',
      {
        'autoPayment': autoPayment ? 1 : 0,
        'amountType': amountType,
        'categoryId': categoryId,
        'categoryName': categoryName,
        'nextAutomaticDate': nextAutomaticDate,
        'reminderEnabled': reminderEnabled ? 1 : 0,
        'reminderDaysBefore': reminderDaysBefore.clamp(0, 30),
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  static Future<int> updateLocalSubscription({
    required int id,
    required String name,
    required double amount,
    required String amountType,
    required String currency,
    required int dueDay,
    required int accountId,
    required String accountName,
    required bool isShared,
    required bool autoPayment,
    required int? categoryId,
    required String? categoryName,
    required String? nextAutomaticDate,
    required bool reminderEnabled,
    required int reminderDaysBefore,
  }) async {
    if (autoPayment &&
        (categoryId == null ||
            categoryName == null ||
            nextAutomaticDate == null)) {
      throw ArgumentError(
        'Los pagos automáticos requieren categoría y próximo vencimiento.',
      );
    }
    final client = await db;
    return client.update(
      'subscriptions',
      {
        'name': name.trim(),
        'amount': amount,
        'amountType': amountType,
        'currency': currency,
        'dueDay': dueDay,
        'accountId': accountId,
        'accountName': accountName,
        'isShared': isShared ? 1 : 0,
        'autoPayment': autoPayment ? 1 : 0,
        'categoryId': categoryId,
        'categoryName': categoryName,
        'nextAutomaticDate': nextAutomaticDate,
        'reminderEnabled': reminderEnabled ? 1 : 0,
        'reminderDaysBefore': reminderDaysBefore.clamp(0, 30),
        'is_synced': 0,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  static Future<int> insertLocalSavingsGoal({
    required String name,
    required double targetAmount,
    required double currentSavedAmount,
    required String currency,
    required bool isShared,
    List<int> accountIds = const [],
  }) async {
    final client = await db;
    return client.insert('savings_goals', {
      'name': name,
      'targetAmount': targetAmount,
      'currentSavedAmount': currentSavedAmount,
      'currency': currency,
      'accountIds': jsonEncode(accountIds),
      'isShared': isShared ? 1 : 0,
      'is_synced': 0,
    });
  }
}
