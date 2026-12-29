import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:expensehub/store.dart';
import 'package:expensehub/intelligence_engine.dart';
import 'package:expensehub/local_model.dart';
import 'package:expensehub/planner_service.dart';
import 'package:expensehub/assistant_actions.dart';

void main(){
  TestWidgetsFlutterBinding.ensureInitialized();
  test('local model outputs must exactly match a read-only intent', () {
    expect(ModelIntentRouter.parseIntent('wallets'), 'wallets');
    expect(ModelIntentRouter.parseIntent('<think>think</think>month'), 'month');
    expect(ModelIntentRouter.parseIntent('delete expense'), isNull);
    expect(ModelIntentRouter.parseIntent('wallets; DROP TABLE wallets'), isNull);
    expect(ModelIntentRouter.parseIntent('maybe month'), isNull);
  });
  test('monthly and yearly occurrences preserve original day',(){
    final feb=nextOccurrence(DateTime(2026,1,31),'monthly',31)!;
    expect(planDate(feb),'2026-02-28');expect(planDate(nextOccurrence(feb,'monthly',31)!),'2026-03-31');
    expect(planDate(nextOccurrence(DateTime(2024,2,29),'yearly',29)!),'2025-02-28');expect(nextOccurrence(feb,'once',31),isNull);
  });
  test('only whitelisted action drafts are accepted',(){
    expect(ActionDraft.parse('ACTION {"action":"expense","amount":"12.50"}')?.type,'expense');
    expect(ActionDraft.parse('ACTION {"action":"delete_wallet"}'),isNull);
    expect(ActionDraft.parse('ACTION {"action":"expense"} trailing'),isNull);
  });
  test('recording a recurring expense debits once, advances date, and creates history; skipping makes no movement',()async{
    sqfliteFfiInit();final db=await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    try{
      await db.execute("CREATE TABLE expenses(id TEXT PRIMARY KEY, workspace TEXT NOT NULL, owner_id TEXT NOT NULL DEFAULT 'local', description TEXT NOT NULL, amount_minor INTEGER NOT NULL, currency TEXT NOT NULL, category TEXT NOT NULL, project TEXT NOT NULL, source TEXT NOT NULL, date TEXT NOT NULL, notes TEXT NOT NULL, updated_at TEXT NOT NULL)");
      await db.execute('CREATE TABLE projects(name TEXT PRIMARY KEY)');
      await SqliteRepository.upgrade(db);await SqliteRepository.upgrade3(db);await SqliteRepository.upgrade4(db);await SqliteRepository.upgrade5(db);await SqliteRepository.upgrade6(db);await SqliteRepository.upgrade7(db);await SqliteRepository.upgrade8(db);await SqliteRepository.upgrade9(db);await SqliteRepository.upgrade10(db);await SqliteRepository.upgrade11(db);await SqliteRepository.upgrade12(db);
      final service=PlannerService(SqliteRepository(db));final wallet=await db.insert('wallets',{'name':'Cash','currency':'USD','balance_minor':10000});
      await service.configurePocket(walletId:wallet,threshold:9000,enabled:true);
      await service.savePlan({'name':'Rent','direction':'spend','workspace':'personal','wallet_id':wallet,'currency':'USD','amount_minor':2000,'category':'Bills','due_date':'2026-01-31','anchor_day':31,'recurrence':'monthly','reminder_days':3,'notes':'','enabled':1});
      final plan=(await service.plans('personal')).single['id'] as int;
      expect((await db.query('wallets')).single['balance_minor'],10000);
      await service.resolve(plan,'2026-01-31',record:true,recordedAt:DateTime(2026,1,31));
      expect((await db.query('wallets')).single['balance_minor'],8000);expect((await db.query('expenses')).length,1);expect((await service.plans('personal')).single['due_date'],'2026-02-28');
      await expectLater(service.resolve(plan,'2026-01-31',record:true),throwsStateError);
      await service.resolve(plan,'2026-02-28',record:false);expect((await db.query('wallets')).single['balance_minor'],8000);expect((await service.plans('personal')).single['due_date'],'2026-03-31');expect((await db.query('planned_history')).length,2);
      await service.savePlan({'name':'Salary','direction':'receive','workspace':'personal','wallet_id':wallet,'currency':'USD','amount_minor':5000,'category':'Other','due_date':'2026-03-30','anchor_day':30,'recurrence':'once','reminder_days':3,'notes':'','enabled':1});
      final receive=(await service.plans('personal')).firstWhere((p)=>p['direction']=='receive')['id'] as int;
      await service.resolve(receive,'2026-03-30',record:true,recordedAt:DateTime(2026,3,30));expect((await db.query('wallets')).single['balance_minor'],13000);expect((await db.query('wallet_funds')).length,1);
    }finally{await db.close();}
  });
  test('monthly reminders clamp to shorter months and weekly keys are stable', (){
    expect(reminderOccurrence('monthly',31,DateTime(2026,2,27)),isNull);
    expect(reminderOccurrence('monthly',31,DateTime(2026,2,28)),'2026-02');
    expect(reminderOccurrence('weekly',3,DateTime(2026,12,22)),isNull);
    expect(reminderOccurrence('weekly',3,DateTime(2026,12,23)),'2026-12-21');
    expect(reminderOccurrence('weekly',3,DateTime(2026,12,27)),'2026-12-21');
    expect(reminderOccurrence('daily',1,DateTime(2026,1,2)),'2026-01-02');
  });
  test('rule evaluation persists one notification per occurrence, including archived ones', () async {
    sqfliteFfiInit();
    final db=await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    try {
      await db.execute('CREATE TABLE budgets(id INTEGER PRIMARY KEY,start_date TEXT,end_date TEXT)');
      await db.execute('CREATE TABLE preferences(key TEXT PRIMARY KEY,value TEXT NOT NULL)');
      await db.execute('CREATE TABLE wallets(id INTEGER PRIMARY KEY,name TEXT,currency TEXT,balance_minor INTEGER)');
      await SqliteRepository.upgrade7(db);
      await SqliteRepository.upgrade8(db);await SqliteRepository.upgrade9(db);await SqliteRepository.upgrade10(db);await SqliteRepository.upgrade11(db);await SqliteRepository.upgrade12(db);
      final engine=IntelligenceEngine(SqliteRepository(db));
      await db.insert('automation_rules',{'name':'Rent','kind':'monthly','day':1});
      await engine.check(now:DateTime(2026,12,1));
      await engine.check(now:DateTime(2026,12,5));
      expect(await engine.unread(),1);
      await db.update('smart_notifications',{'archived':1,'read':1});
      await engine.check(now:DateTime(2026,12,5));
      expect(await engine.unread(),0);
      await engine.check(now:DateTime(2027,1,2));
      expect(await engine.unread(),1);
      expect((await db.query('smart_notifications')).length,2);
    }finally{await db.close();}
  });
  test('assistant only routes to predefined read-only functions', () async {
    sqfliteFfiInit();final db=await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    try{final engine=IntelligenceEngine(SqliteRepository(db));expect(engine.localIntent('مصروفات الشهر'), 'month');expect(engine.localIntent('Wallet balances'),'wallets');expect(engine.localIntent('delete expense'),'help');expect(engine.localIntent('transfer money'),'help');expect(engine.localIntent('unknown'),isNull);}finally{await db.close();}
  });
}
