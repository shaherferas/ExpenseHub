import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:expensehub/store.dart';
import 'package:expensehub/intelligence_engine.dart';
import 'package:expensehub/local_model.dart';

void main(){
  test('local model outputs must exactly match a read-only intent', () {
    expect(ModelIntentRouter.parseIntent('wallets'), 'wallets');
    expect(ModelIntentRouter.parseIntent('<think>think</think>month'), 'month');
    expect(ModelIntentRouter.parseIntent('delete expense'), isNull);
    expect(ModelIntentRouter.parseIntent('wallets; DROP TABLE wallets'), isNull);
    expect(ModelIntentRouter.parseIntent('maybe month'), isNull);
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
      await SqliteRepository.upgrade7(db);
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
