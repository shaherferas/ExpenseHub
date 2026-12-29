import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:expensehub/backup.dart';
import 'package:expensehub/backup_restore.dart';
import 'package:expensehub/store.dart';

Future<Database> databaseAt(int version) async {
 final db=await databaseFactoryFfi.openDatabase(inMemoryDatabasePath,options:OpenDatabaseOptions(singleInstance:false));
 await db.execute("CREATE TABLE expenses(id TEXT PRIMARY KEY, workspace TEXT NOT NULL, owner_id TEXT NOT NULL DEFAULT 'local', description TEXT NOT NULL, amount_minor INTEGER NOT NULL CHECK(amount_minor > 0), currency TEXT NOT NULL, category TEXT NOT NULL, project TEXT NOT NULL, source TEXT NOT NULL, date TEXT NOT NULL, notes TEXT NOT NULL, updated_at TEXT NOT NULL)");
 await db.execute('CREATE TABLE projects(name TEXT PRIMARY KEY)');
 await SqliteRepository.upgrade(db);
 await SqliteRepository.upgrade3(db);
 await SqliteRepository.upgrade4(db);
 await SqliteRepository.upgrade5(db);
 if(version>=6)await SqliteRepository.upgrade6(db);
 if(version>=7)await SqliteRepository.upgrade7(db);
 if(version>=8)await SqliteRepository.upgrade8(db);
 if(version>=9)await SqliteRepository.upgrade9(db);
 if(version>=10)await SqliteRepository.upgrade10(db);
 if(version>=11)await SqliteRepository.upgrade11(db);
 if(version>=12)await SqliteRepository.upgrade12(db);
 return db;
}

Future<Map<String,Object?>> fixture(int schema)async{
 final db=await databaseAt(schema);
 try{
  await db.insert('projects',{'name':'Trip',if(schema>=9)...{'lifehub_id':'12345678-1234-4234-8234-123456789abc','lifehub_title':'Travel','lifehub_scope':'personal','lifehub_due':'2027-01-31'}});
  await db.insert('wallets',{'id':7,'name':'Cash','currency':'USD','balance_minor':25000,'cover':'file_1'});
  await db.insert('expenses',{'id':'expense-1','workspace':'personal','description':'Hotel','amount_minor':3000,'currency':'USD','category':'Travel','project':'Trip','source':'wallet','date':'2026-12-22','notes':'','updated_at':'2026-12-22','wallet_id':7,'attachments':'["file_0"]'});
  await db.insert('savings',{'id':1,'name':'Travel fund','wallet_id':7,'amount_minor':5000,'date':'2026-12-22',if(schema>=9)'project':'Trip'});
  await db.insert('budgets',{'id':2,'name':'Trip budget','workspace':'personal','currency':'USD','amount_minor':10000,'start_date':'2026-12-01','end_date':'2026-12-31','project':'Trip'});
  if(schema>=6) {
   await db.insert('wallets',{'id':8,'name':'Bank','currency':'USD','balance_minor':2000});
   await db.insert('wallet_transfers',{'id':1,'from_wallet':7,'to_wallet':8,'debit_minor':1000,'credit_minor':1000,'date':'2026-12-22'});
  }
  if(schema>=7)await db.insert('automation_rules',{'name':'Low pocket','kind':'wallet_low','target_id':7});
  if(schema>=8)await db.insert('pocket_money',{'wallet_id':7,'threshold_minor':2000});
  final names=(await db.rawQuery("SELECT name FROM sqlite_master WHERE type='table'")).map((r)=>r['name']).toSet();
  final tables=<String,List<Map<String,Object?>>>{};
  for(final name in backupTables.where(names.contains)){tables[name]=await db.query(name);}
  return {'format':'ExpenseHub.data','schema':schema,'tables':tables,'files':{'file_0':{'name':'receipt.jpg','data':base64Encode([1,2,3])},'file_1':{'name':'cover.jpg','data':base64Encode([4,5,6])}}};
 }finally{await db.close();}
}

void main(){
 TestWidgetsFlutterBinding.ensureInitialized();
 sqfliteFfiInit();
 for(final schema in [5,6,7,8,9,10,11,12]){
  test('restore schema $schema with populated project, savings, budget and files',()async{
   final root=await Directory.systemTemp.createTemp('expensehub_backup_test');
   final db=await databaseAt(12);
   try{
    await db.insert('projects',{'name':'Old workspace'});
    var plain=jsonEncode(await fixture(schema));
    if(schema==8){
     // Exercise the same encrypted export/decrypt path used by the app.
     final encrypted=await encryptBackup({'password':'test-backup-password','payload':plain});
     plain=await decryptBackup({'password':'test-backup-password','bytes':encrypted});
    }
    final result=await restoreExpenseBackup(db,plain,root);
    expect(result.expenses,1);
    expect(result.wallets,schema>=6?2:1);
    expect(result.files,2);
    final project=(await db.query('projects')).single;
    expect(project['name'],'Trip');
    expect(project['lifehub_id'],schema>=9?'12345678-1234-4234-8234-123456789abc':null);
    expect(project['lifehub_status'],0);
    final saving=(await db.query('savings')).single;
    expect(saving['project'],schema>=9?'Trip':'');
    expect(saving['amount_minor'],5000);
    expect((await db.query('budgets')).single['project'],'Trip');
    expect((await db.query('wallets',where:'id=?',whereArgs:[7])).single['balance_minor'],25000);
    final expense=(await db.query('expenses')).single;
    expect(expense['amount_minor'],3000);
    expect(await File((jsonDecode(expense['attachments'] as String) as List).single as String).readAsBytes(),[1,2,3]);
    expect(await File((await db.query('wallets',where:'id=?',whereArgs:[7])).single['cover'] as String).readAsBytes(),[4,5,6]);
    expect(await db.query('wallet_transfers'),hasLength(schema>=6?1:0));
    expect(await db.query('automation_rules'),hasLength(schema>=7?1:0));
    expect(await db.query('pocket_money'),hasLength(schema>=8?1:0));
   }finally{await db.close();await root.delete(recursive:true);}
  });
 }
 test('malformed backup and failed transaction both preserve current financial data',()async{
  final root=await Directory.systemTemp.createTemp('expensehub_backup_rollback');
  final db=await databaseAt(12);
  try{
   await db.insert('wallets',{'id':99,'name':'Existing wallet','currency':'USD','balance_minor':12345});
   final interrupted=await fixture(8);
   final files=interrupted['files'] as Map;
   files.remove('file_0');
   await expectLater(restoreExpenseBackup(db,jsonEncode(interrupted),root),throwsFormatException);
   expect((await db.query('wallets')).single['balance_minor'],12345);
   expect(await root.list().toList(),isEmpty);
   final invalid=await fixture(8);
   final tables=invalid['tables'] as Map<String,List<Map<String,Object?>>>;
   final broken=Map<String,Object?>.from(tables['expenses']!.single)..['amount_minor']=-1;
   tables['expenses']=[broken];
   await expectLater(restoreExpenseBackup(db,jsonEncode(invalid),root),throwsA(isA<DatabaseException>()));
   expect((await db.query('wallets')).single['name'],'Existing wallet');
   expect(await root.list().toList(),isEmpty);
  }finally{await db.close();await root.delete(recursive:true);}
 });
}
