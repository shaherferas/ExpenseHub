import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:expensehub/store.dart';
import 'package:expensehub/wallet_adjustments.dart';
import 'package:expensehub/expense_filters.dart';
import 'package:expensehub/backup_restore.dart';
import 'backup_restore_test.dart' show databaseAt;

void main(){
 TestWidgetsFlutterBinding.ensureInitialized();sqfliteFfiInit();
 test('signed balance parser accepts zero and negative targets',(){
  expect(signedMinor('-10.50'),-1050);
  expect(signedMinor('0'),0);
  expect(signedMinor('1.234'),isNull);
 });
 test('wallet reconciliation is atomic and reversible without accounting for expenses or income',()async{
  final db=await databaseAt(12),repo=SqliteRepository(db);
  try{
    await db.insert('wallets',{'id':1,'name':'Cash','currency':'USD','balance_minor':25000});
    await repo.rebalance(1,25000,20000,'USD','Cash count');
    expect((await db.query('wallets')).single['balance_minor'],20000);
    expect((await db.query('wallet_adjustments')).single['delta_minor'],-5000);
    expect(await db.query('expenses'),isEmpty);expect(await db.query('wallet_funds'),isEmpty);
    await expectLater(repo.rebalance(1,25000,10000,'USD','stale'),throwsStateError);
    await repo.rebalance(1,20000,20000,'USD','unchanged');
    expect(await db.query('wallet_adjustments'),hasLength(1));
    await db.rawUpdate('UPDATE wallets SET balance_minor=balance_minor-1000 WHERE id=1');
    final id=(await db.query('wallet_adjustments')).single['id'] as int;
    await repo.reverseAdjustment(id);
    expect((await db.query('wallets')).single['balance_minor'],24000);
    await expectLater(repo.reverseAdjustment(id),throwsStateError);
    await repo.rebalance(1,24000,-200,'USD','negative count');
    expect((await db.query('wallets')).single['balance_minor'],-200);
  }finally{await db.close();}
 });
 test('schema 11 adjustment and daily limit survive backup restore',()async{
  final db=await databaseAt(12),target=await databaseAt(12),repo=SqliteRepository(db);
  final dir=await Directory.systemTemp.createTemp('expensehub_v11');
  try{
    await db.insert('wallets',{'id':7,'name':'Cash','currency':'USD','balance_minor':2000,'excluded':1,'sort_order':2});
    await repo.rebalance(7,2000,800,'USD','check');
    await db.insert('daily_limits',{'workspace':'work','currency':'USD','day':'2026-12-27','amount_minor':4000});
    final tables={for(final name in backupTables)name:await db.query(name)};
    await restoreExpenseBackup(target,jsonEncode({'format':'ExpenseHub.data','schema':11,'tables':tables,'files':{}}),dir);
    expect((await target.query('wallets')).single['balance_minor'],800);
    expect((await target.query('wallets')).single['excluded'],1);
    expect((await target.query('wallet_adjustments')).single['delta_minor'],-1200);
    expect((await target.query('daily_limits')).single['amount_minor'],4000);
  }finally{await db.close();await target.close();await dir.delete(recursive:true);}
 });
 test('expense filters combine wallet, receipt, keywords and original amounts',(){
  final f=ExpenseFilter(values:{'wallet_id':{'7'},'currency':{'USD'}},keywords:'coffee',exclude:'refund',attachment:'With receipt',minimum:'1.00',maximum:'5.00');
  final row=<String,Object?>{'wallet_id':7,'currency':'USD','amount_minor':450,'description':'Coffee and sandwich','attachments':'["file"]'};
  expect(f.matches(row),isTrue);
  expect(f.matches({...row,'currency':'EUR'}),isFalse);
  expect(f.matches({...row,'description':'Coffee refund'}),isFalse);
  expect(f.matches({...row,'attachments':'[]'}),isFalse);
 });
}
