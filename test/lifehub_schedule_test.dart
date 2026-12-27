import 'package:expensehub/lifehub_schedule.dart';
import 'package:expensehub/planner_service.dart';
import 'package:expensehub/store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'backup_restore_test.dart' show databaseAt;

void main(){
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  test('optional occurrence link survives retries and never edits wallet balance',()async{
    final db=await databaseAt(11),repo=SqliteRepository(db);
    addTearDown(db.close);
    await db.insert('wallets',{'id':1,'name':'Cash','currency':'USD','balance_minor':60000});
    final id=await PlannerService(repo).savePlan({'name':'Shopping','direction':'spend','workspace':'personal','wallet_id':1,'currency':'USD','amount_minor':3000,'category':'Food','due_date':'2026-12-27','anchor_day':27,'recurrence':'daily','reminder_days':1,'notes':'','enabled':1});
    final row=(await db.query('planned_transactions',where:'id=?',whereArgs:[id])).single;
    expect(await db.query('preferences',where:"key LIKE 'lifehub_schedule:%'"),isEmpty);
    final token=await LifeHubSchedule.request(repo,row);
    expect(token.length,36);
    expect(await LifeHubSchedule.request(repo,row),token);
    expect(await LifeHubSchedule.request(repo,{...row,'due_date':'2026-12-28'}),isNot(token));
    expect(await LifeHubSchedule.request(repo,{...row,'id':id.toString(),'date':'2026-12-27'},actual:true),isNot(token));
    final prefs=await db.query('preferences',where:"key LIKE 'lifehub_schedule:%'");
    expect(prefs.length,3);
    expect((await db.query('wallets')).single['balance_minor'],60000);
    expect(await db.query('expenses'),isEmpty);
  });
}
