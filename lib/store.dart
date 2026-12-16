import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

abstract interface class ExpenseRepository {
  Future<List<Map<String,Object?>>> list(String workspace);
  Future<void> save(Map<String,Object?> expense);
  Future<void> remove(String id);
  Future<List<String>> projects();
  Future<void> addProject(String name);
}
abstract interface class ErpAdapter {
  Future<void> exportExpense(Map<String,Object?> expense);
}
class SqliteRepository implements ExpenseRepository {
  final Database db;
  SqliteRepository(this.db);
  static Future<SqliteRepository> open() async {
    if (Platform.isWindows || Platform.isLinux) { sqfliteFfiInit(); databaseFactory = databaseFactoryFfi; }
    final db = await openDatabase(p.join(await getDatabasesPath(),'expensehub.db'), version:1,onCreate:(db,v) async {
      await db.execute("CREATE TABLE expenses(id TEXT PRIMARY KEY, workspace TEXT NOT NULL, owner_id TEXT NOT NULL DEFAULT 'local', description TEXT NOT NULL, amount_minor INTEGER NOT NULL CHECK(amount_minor > 0), currency TEXT NOT NULL, category TEXT NOT NULL, project TEXT NOT NULL, source TEXT NOT NULL, date TEXT NOT NULL, notes TEXT NOT NULL, updated_at TEXT NOT NULL)");
      await db.execute('CREATE TABLE projects(name TEXT PRIMARY KEY)');
      await db.execute('CREATE INDEX expense_workspace_date ON expenses(workspace,date)');
    });
    return SqliteRepository(db);
  }
  @override Future<List<Map<String,Object?>>> list(String workspace) => db.query('expenses',where:'workspace = ? AND owner_id = ?',whereArgs:[workspace,'local'],orderBy:'date DESC, updated_at DESC');
  @override Future<void> save(Map<String,Object?> expense) async { await db.insert('expenses',expense,conflictAlgorithm:ConflictAlgorithm.replace); }
  @override Future<void> remove(String id) async { await db.delete('expenses',where:'id = ? AND owner_id = ?',whereArgs:[id,'local']); }
  @override Future<List<String>> projects() async => (await db.query('projects',orderBy:'name')).map((r)=>r['name'] as String).toList();
  @override Future<void> addProject(String name) async { await db.insert('projects',{'name':name},conflictAlgorithm:ConflictAlgorithm.ignore); }
}
