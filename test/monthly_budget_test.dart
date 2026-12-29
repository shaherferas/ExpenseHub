import 'dart:convert';
import 'dart:io';
import 'package:expensehub/monthly_budget.dart';
import 'package:expensehub/store.dart';
import 'package:expensehub/intelligence_engine.dart';
import 'package:expensehub/backup_restore.dart';
import 'package:expensehub/planner_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'backup_restore_test.dart' show databaseAt;

void main(){
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  test('calendar allocation is exact and respects workdays, holidays and leap years',(){
    final month=DateTime(2028,2);
    final all=allocateBudget(month,10001,'all',31,{});
    expect(all.length,29);
    expect(all.values.reduce((a,b)=>a+b),10001);
    final work=allocateBudget(month,12345,'work',31,{'2028-02-01':'holiday','2028-02-05':'work'});
    expect(work.containsKey('2028-02-01'),false);
    expect(work.containsKey('2028-02-05'),true);
    expect(work.values.reduce((a,b)=>a+b),12345);
    final off=allocateBudget(month,999,'off',31,{'2028-02-01':'holiday','2028-02-05':'work'});
    expect(off.containsKey('2028-02-01'),true);
    expect(off.containsKey('2028-02-05'),false);
    expect(off.values.reduce((a,b)=>a+b),999);
    expect(allocateBudget(month,100,'work',0,{}),isEmpty);
  });

  test('calendar budgets track actual and pending separately, with rate warnings, scope and clipped weeks',()async{
    final db=await databaseAt(12),repo=SqliteRepository(db),service=MonthlyBudgetService(repo);
    final month=DateTime(2027,1),today=DateTime(2027,1,1);
    try{
      await service.savePlan('personal',month,'USD',31,1,80,true);
      var b=(await service.load('personal',month))!;
      await service.saveCategory(b,'Food',31000,'all');
      await service.saveCategory(b,'Transport',21000,'work');
      await service.saveCategory(b,'Entertainment',10000,'off',createType:true);
      b=(await service.load('personal',month))!;
      expect(b.totalLimit,62000);
      expect(b.day(today).limit,2000);
      expect(b.week(today),('2027-01-01','2027-01-03'));
      expect(b.weekAmounts(today).limit,6000);
      await db.insert('wallets',{'id':1,'name':'Cash','currency':'USD','balance_minor':50000});
      Future<void> expense(String id,String scope,String currency,String type,int amount,String date)async{
        await db.insert('expenses',{'id':id,'workspace':scope,'description':'Test','amount_minor':amount,'currency':currency,'category':type,'project':'','source':'Cash','date':date,'notes':'','updated_at':date});
      }
      await expense('food','personal','USD','Food',1100,'2027-01-01');
      await expense('work','work','USD','Food',90000,'2027-01-01');
      await expense('transport','personal','EUR','Transport',500,'2027-01-01');
      await db.insert('exchange_rates',{'base':'EUR','quote':'USD','date':'2027-01-01','rate':2.0});
      await expense('missing','personal','SYP','Food',100000,'2027-01-01');
      await expense('unbudgeted','personal','USD','Shopping',200,'2027-01-01');
      await expense('other-month','personal','USD','Food',5000,'2026-12-31');
      final id=await PlannerService(repo).savePlan({'name':'Upcoming food','direction':'spend','workspace':'personal','wallet_id':1,'currency':'USD','amount_minor':300,'category':'Food','due_date':'2027-01-01','anchor_day':1,'recurrence':'once','reminder_days':0,'notes':'','enabled':1});
      b=(await service.load('personal',month))!;
      expect(b.day(today).spent,2300);
      expect(b.day(today).pending,300);
      expect(b.day(today).missing,1);
      expect(b.day(today).afterPlans,-600);
      expect(b.other(b.first,b.last).spent,200);
      expect(monthlyBudgetAlerts(b,today).any((a)=>a.title=='Daily budget exceeded'&&a.body.startsWith('Food')),true);
      final projection=monthlyBudgetProjection(b,today);
      expect(projection['amount_minor'],62000);
      expect((projection['days'] as List).first['amount_minor'],2000);
      expect((projection['days'] as List).first['missing'],1);
      final engine=IntelligenceEngine(repo);
      await engine.check(now:today);
      expect((jsonDecode((await db.query('preferences',where:"key='monthly_budget_projection_v1'")).single['value'] as String) as List).single['workspace'],'personal');
      final first=(await db.query('smart_notifications')).where((r)=>(r['event_key'] as String).startsWith('monthly-budget:')).length;
      expect(first,greaterThan(0));
      await engine.check(now:today);
      expect((await db.query('smart_notifications')).where((r)=>(r['event_key'] as String).startsWith('monthly-budget:')).length,first);
      await PlannerService(repo).resolve(id,'2027-01-01',record:true,recordedAt:today);
      b=(await service.load('personal',month))!;
      expect(b.day(today).spent,2600);
      expect(b.day(today).pending,0);
      await service.setDay(b,today,'holiday');
      b=(await service.load('personal',month))!;
      expect(b.kind(today),'holiday');
      expect(b.categories.firstWhere((c)=>c.category=='Transport').targets.containsKey('2027-01-01'),false);
      expect(b.totalLimit,62000);
      await service.copyPrevious('personal',DateTime(2027,2));
      final next=(await service.load('personal',DateTime(2027,2)))!;
      expect(next.totalLimit,62000);
      expect(next.overrides,isEmpty);
      expect(next.total.spent,0);
    }finally{await db.close();}
  });

  test('v12 backup restores monthly categories and calendar, and deletion leaves the ledger alone',()async{
    final db=await databaseAt(12),target=await databaseAt(12),dir=await Directory.systemTemp.createTemp('monthly-budget');
    try{
      final service=MonthlyBudgetService(SqliteRepository(db)),month=DateTime(2027,1);
      await service.savePlan('personal',month,'USD',31,7,90,true);
      final b=(await service.load('personal',month))!;
      await service.saveCategory(b,'Food',31000,'all');
      await service.setDay(b,DateTime(2027,1,5),'holiday');
      final tables={for(final t in backupTables)t:await db.query(t)};
      await restoreExpenseBackup(target,jsonEncode({'format':'ExpenseHub.data','schema':12,'tables':tables,'files':{}}),dir);
      final restored=MonthlyBudgetService(SqliteRepository(target)),r=(await restored.load('personal',month))!;
      expect(r.totalLimit,31000);expect(r.kind(DateTime(2027,1,5)),'holiday');expect(r.weekStart,7);expect(r.warning,90);
      await restored.removePlan(r);
      expect(await target.query('monthly_categories'),isEmpty);expect(await target.query('monthly_days'),isEmpty);expect(await target.query('expense_types'),isNotEmpty);
    }finally{await db.close();await target.close();await dir.delete(recursive:true);}
  });
}
