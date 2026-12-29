import 'dart:math' as math;
import 'package:sqflite/sqflite.dart';
import 'planner_service.dart';
import 'store.dart';

String budgetMonth(DateTime date) => planDate(DateTime(date.year,date.month,1)).substring(0,7);
DateTime budgetMonthStart(DateTime date)=>DateTime(date.year,date.month,1);
String budgetDayKind(DateTime day,int mask,Map<String,String> overrides)=>
  overrides[planDate(day)]??((mask & (1<<(day.weekday-1)))!=0?'work':'off');

/// Distribute integer minor units exactly, including the last cent. An off-day
/// holiday is eligible for off-day budgets, not work-day budgets.
Map<String,int> allocateBudget(DateTime month,int total,String rule,int mask,Map<String,String> overrides){
  final dates=<String>[];
  for(var i=1;i<=DateTime(month.year,month.month+1,0).day;i++){
    final date=DateTime(month.year,month.month,i),kind=budgetDayKind(date,mask,overrides);
    if(rule=='all'||(rule=='work'&&kind=='work')||(rule=='off'&&kind!='work'))dates.add(planDate(date));
  }
  if(dates.isEmpty)return {};
  final base=total~/dates.length,extra=total%dates.length;
  return {for(var i=0;i<dates.length;i++)dates[i]:base+(i<extra?1:0)};
}

class BudgetAmounts {
  final int limit,spent,pending,missing,missingPending;
  const BudgetAmounts({this.limit=0,this.spent=0,this.pending=0,this.missing=0,this.missingPending=0});
  int get remaining=>limit-spent;
  int get afterPlans=>remaining-pending;
  bool get complete=>missing==0&&missingPending==0;
  BudgetAmounts operator +(BudgetAmounts b)=>BudgetAmounts(limit:limit+b.limit,spent:spent+b.spent,pending:pending+b.pending,missing:missing+b.missing,missingPending:missingPending+b.missingPending);
}

class MonthlyCategory {
  final int id,amount;
  final String category,allocation;
  final Map<String,int> targets;
  final Map<String,BudgetAmounts> actual;
  const MonthlyCategory(this.id,this.amount,this.category,this.allocation,this.targets,this.actual);
  BudgetAmounts between(String from,String to){
    int limit=0;
    for(final e in targets.entries){if(e.key.compareTo(from)>=0&&e.key.compareTo(to)<=0)limit+=e.value;}
    var result=BudgetAmounts(limit:limit);
    for(final e in actual.entries){if(e.key.compareTo(from)>=0&&e.key.compareTo(to)<=0)result+=e.value;}
    return result;
  }
}

class MonthlyBudgetSnapshot {
  final Map<String,Object?> plan;
  final DateTime month;
  final Map<String,String> overrides;
  final List<MonthlyCategory> categories;
  final Map<String,BudgetAmounts> unbudgeted;
  const MonthlyBudgetSnapshot(this.plan,this.month,this.overrides,this.categories,this.unbudgeted);
  int get id=>plan['id'] as int;
  String get workspace=>plan['workspace'] as String;
  String get currency=>plan['currency'] as String;
  int get mask=>plan['work_mask'] as int;
  int get weekStart=>plan['week_start'] as int;
  int get warning=>plan['warning_percent'] as int;
  bool get alerts=>plan['alerts']==1;
  String get first=>planDate(budgetMonthStart(month));
  String get last=>planDate(DateTime(month.year,month.month+1,0));
  int get totalLimit=>categories.fold(0,(n,c)=>n+c.amount);
  int get unallocated=>categories.where((c)=>c.targets.isEmpty).fold(0,(n,c)=>n+c.amount);
  String kind(DateTime day)=>budgetDayKind(day,mask,overrides);
  BudgetAmounts other(String from,String to)=>unbudgeted.entries.where((e)=>e.key.compareTo(from)>=0&&e.key.compareTo(to)<=0).fold(const BudgetAmounts(),(a,e)=>a+e.value);
  BudgetAmounts range(String from,String to)=>categories.fold(other(from,to),(a,c)=>a+c.between(from,to));
  BudgetAmounts get total {
    final actual=range(first,last);
    return BudgetAmounts(limit:totalLimit,spent:actual.spent,pending:actual.pending,missing:actual.missing,missingPending:actual.missingPending);
  }
  (String,String) week(DateTime date){
    final offset=(date.weekday-weekStart+7)%7;
    final start=addCalendarDays(date,-offset),end=addCalendarDays(start,6);
    return (planDate(start).compareTo(first)<0?first:planDate(start),planDate(end).compareTo(last)>0?last:planDate(end));
  }
  BudgetAmounts day(DateTime date)=>range(planDate(date),planDate(date));
  BudgetAmounts weekAmounts(DateTime date){final w=week(date);return range(w.$1,w.$2);}
  /// Remaining pace only over eligible days from the selected date onward.
  /// This is a suggested adjustment; it never rewrites the original budget.
  int? pace(MonthlyCategory c,DateTime date){
    final actual=c.between(first,last);
    if(!actual.complete)return null;
    final count=c.targets.keys.where((d)=>d.compareTo(planDate(date))>=0).length;
    if(count==0)return null;
    return math.max(0,c.amount-actual.spent-actual.pending)~/count;
  }
}

class MonthlyBudgetService {
  final SqliteRepository repo;
  MonthlyBudgetService(this.repo);
  Database get db=>repo.db;

  Future<MonthlyBudgetSnapshot?> load(String scope,DateTime month)async{
    final rows=await db.query('monthly_plans',where:'workspace=? AND month=?',whereArgs:[scope,budgetMonth(month)],limit:1);
    if(rows.isEmpty)return null;
    final p=rows.single,id=p['id'],currency=p['currency'] as String;
    final rules=await db.query('monthly_categories',where:'plan_id=?',whereArgs:[id],orderBy:'category COLLATE NOCASE');
    final overrides={for(final d in await db.query('monthly_days',where:'plan_id=?',whereArgs:[id]))d['day'] as String:d['kind'] as String};
    final first=planDate(budgetMonthStart(month)),last=planDate(DateTime(month.year,month.month+1,0));
    // Both actual and pending are from the same workspace. Wallet rebalances,
    // transfers, savings and expected receipts never count as spending.
    final actual=await db.query('expenses',columns:['category','amount_minor','currency','date'],where:"owner_id='local' AND workspace=? AND date>=? AND date<=?",whereArgs:[scope,first,last]);
    final pending=await db.rawQuery("SELECT p.category,p.amount_minor,p.currency,p.due_date AS date FROM planned_transactions p WHERE workspace=? AND enabled=1 AND direction='spend' AND due_date>=? AND due_date<=? AND NOT EXISTS (SELECT 1 FROM planned_history h WHERE h.plan_id=p.id AND h.due_date=p.due_date)",[scope,first,last]);
    final byCategory=<String,Map<String,BudgetAmounts>>{for(final r in rules)r['category'] as String:{}};
    final other=<String,BudgetAmounts>{};
    final conversionCache=<String,double?>{};
    Future<void> add(Map<String,Object?> row,bool planned)async{
      final date=row['date'] as String,from=row['currency'] as String;
      final key='$from:$date';
      double? rate;
      if(from==currency){rate=1;}else if(conversionCache.containsKey(key)){rate=conversionCache[key];}
      else{rate=await repo.convertMinor(100,from,currency,date);conversionCache[key]=rate;}
      final minor=rate==null||!rate.isFinite?null:((row['amount_minor'] as int)*rate).round();
      final value=planned?BudgetAmounts(pending:minor??0,missingPending:minor==null?1:0):BudgetAmounts(spent:minor??0,missing:minor==null?1:0);
      final map=byCategory[row['category']]??other;
      map.update(date,(v)=>v+value,ifAbsent:()=>value);
    }
    for(final r in actual){await add(r,false);}
    for(final r in pending){await add(r,true);}
    return MonthlyBudgetSnapshot(p,budgetMonthStart(month),overrides,[
      for(final r in rules)MonthlyCategory(r['id'] as int,r['amount_minor'] as int,r['category'] as String,r['allocation'] as String,
        allocateBudget(month,r['amount_minor'] as int,r['allocation'] as String,p['work_mask'] as int,overrides),byCategory[r['category']]!)
    ],other);
  }

  Future<void> savePlan(String scope,DateTime month,String currency,int mask,int weekStart,int warning,bool alerts,{int? id})async{
    if(!['personal','work'].contains(scope)||month.year<2000||month.year>2100||mask<0||mask>127||weekStart<1||weekStart>7||warning<1||warning>99)throw StateError('Invalid budget settings.');
    await db.transaction((tx)async{
      if((await tx.query('currencies',where:'code=?',whereArgs:[currency])).isEmpty)throw StateError('Choose an existing currency.');
      final row={'workspace':scope,'month':budgetMonth(month),'currency':currency,'work_mask':mask,'week_start':weekStart,'warning_percent':warning,'alerts':alerts?1:0};
      if(id==null){await tx.insert('monthly_plans',row);}
      else{
        final current=await tx.query('monthly_plans',where:'id=? AND workspace=? AND month=?',whereArgs:[id,scope,budgetMonth(month)]);
        if(current.isEmpty)throw StateError('Budget no longer exists.');
        if(current.single['currency']!=currency&&(await tx.query('monthly_categories',where:'plan_id=?',whereArgs:[id],limit:1)).isNotEmpty)throw StateError('Remove budget categories before changing the currency.');
        await tx.update('monthly_plans',row,where:'id=?',whereArgs:[id]);
      }
    });
  }

  Future<void> copyPrevious(String scope,DateTime month)async{
    final previous=budgetMonth(DateTime(month.year,month.month-1));
    await db.transaction((tx)async{
      final source=await tx.query('monthly_plans',where:'workspace=? AND month=?',whereArgs:[scope,previous]);
      if(source.isEmpty)throw StateError('No previous month budget to copy.');
      final row=Map<String,Object?>.from(source.single)..remove('id');
      row['month']=budgetMonth(month);
      final id=await tx.insert('monthly_plans',row);
      for(final c in await tx.query('monthly_categories',where:'plan_id=?',whereArgs:[source.single['id']])){
        final next=Map<String,Object?>.from(c)..remove('id');next['plan_id']=id;await tx.insert('monthly_categories',next);
      }
    });
  }

  Future<void> saveCategory(MonthlyBudgetSnapshot b,String category,int amount,String allocation,{int? id,bool createType=false})async{
    category=category.trim();
    if(category.isEmpty||category.length>100||amount<=0||amount>999999999999||!['all','work','off'].contains(allocation))throw StateError('Enter a category and a valid positive amount.');
    await db.transaction((tx)async{
      if((await tx.query('monthly_plans',where:'id=? AND month=? AND workspace=?',whereArgs:[b.id,budgetMonth(b.month),b.workspace])).isEmpty)throw StateError('Budget no longer exists.');
      if(createType)await tx.insert('expense_types',{'name':category,'workspace':b.workspace},conflictAlgorithm:ConflictAlgorithm.ignore);
      if((await tx.query('expense_types',where:'name=? AND workspace=?',whereArgs:[category,b.workspace])).isEmpty)throw StateError('Choose an existing expense category.');
      final row={'plan_id':b.id,'category':category,'amount_minor':amount,'allocation':allocation};
      if(id==null)await tx.insert('monthly_categories',row);
      else if(await tx.update('monthly_categories',row,where:'id=? AND plan_id=?',whereArgs:[id,b.id])!=1)throw StateError('Category no longer exists.');
    });
  }
  Future<void> setDay(MonthlyBudgetSnapshot b,DateTime day,String? kind)async{
    if(budgetMonth(day)!=budgetMonth(b.month)||kind!=null&&!['work','off','holiday'].contains(kind))throw StateError('Invalid calendar date.');
    await db.transaction((tx)async{
      if((await tx.query('monthly_plans',where:'id=?',whereArgs:[b.id])).isEmpty)throw StateError('Budget no longer exists.');
      if(kind==null)await tx.delete('monthly_days',where:'plan_id=? AND day=?',whereArgs:[b.id,planDate(day)]);
      else await tx.insert('monthly_days',{'plan_id':b.id,'day':planDate(day),'kind':kind},conflictAlgorithm:ConflictAlgorithm.replace);
    });
  }
  Future<void> removeCategory(MonthlyBudgetSnapshot b,int id)=>db.delete('monthly_categories',where:'id=? AND plan_id=?',whereArgs:[id,b.id]).then((_){});
  Future<void> removePlan(MonthlyBudgetSnapshot b)=>db.delete('monthly_plans',where:'id=?',whereArgs:[b.id]).then((_){});
}

class MonthlyBudgetAlert {
  final String key,title,body;
  const MonthlyBudgetAlert(this.key,this.title,this.body);
}

/// Keys include the period, category and severity; repeated evaluation cannot
/// spam the inbox. Zero-allocation spending is still a genuine overrun.
List<MonthlyBudgetAlert> monthlyBudgetAlerts(MonthlyBudgetSnapshot b,DateTime today){
  if(!b.alerts||budgetMonth(today)!=budgetMonth(b.month)||b.categories.isEmpty)return [];
  final result=<MonthlyBudgetAlert>[];
  final date=planDate(today),week=b.week(today);
  void check(String label,String period,String key,BudgetAmounts stat){
    if(stat.spent<=0&&stat.pending<=0)return;
    String? severity;
    if(stat.spent>stat.limit){severity='over';}
    else if(stat.limit>0&&stat.spent==stat.limit){severity='reached';}
    else if(stat.limit>0&&stat.spent*100>=stat.limit*b.warning){severity='warning';}
    if(severity!=null){
      final title=switch(severity){'over'=>'$period budget exceeded','reached'=>'$period budget reached',_=>'$period budget warning'};
      result.add(MonthlyBudgetAlert('monthly-budget:${b.id}:$key:$severity',title,'$label · ${b.workspace}: ${b.currency} ${moneyText(stat.spent)} recorded / ${moneyText(stat.limit)} allocated.${stat.missing>0?' ${stat.missing} expenses have missing exchange rates.':''}'));
    }
    if(stat.spent<=stat.limit&&stat.pending>0&&stat.spent+stat.pending>stat.limit){
      result.add(MonthlyBudgetAlert('monthly-budget:${b.id}:$key:forecast','$period planned spending warning','$label · recorded plus pending: ${b.currency} ${moneyText(stat.spent+stat.pending)} / ${moneyText(stat.limit)} allocated.'));
    }
  }
  for(final c in b.categories){
    check(c.category,'Daily','${c.id}:day:$date',c.between(date,date));
    check(c.category,'Weekly','${c.id}:week:${week.$1}',c.between(week.$1,week.$2));
    final m=c.between(b.first,b.last);
    check(c.category,'Monthly','${c.id}:month:${budgetMonth(b.month)}',BudgetAmounts(limit:c.amount,spent:m.spent,pending:m.pending,missing:m.missing,missingPending:m.missingPending));
  }
  check('All categories','Daily','total:day:$date',b.day(today));
  check('All categories','Weekly','total:week:${week.$1}',b.weekAmounts(today));
  check('All categories','Monthly','total:month:${budgetMonth(b.month)}',b.total);
  return result;
}

/// Read-only, minimal projection shared with LifeHub/AssistantHub. No raw
/// expense rows, wallet IDs, contacts or receipt paths are exported.
Map<String,Object?> monthlyBudgetProjection(MonthlyBudgetSnapshot b,DateTime at){
  Map<String,Object?> amounts(BudgetAmounts v)=>{'amount_minor':v.limit,'spent_minor':v.spent,'pending_minor':v.pending,'missing':v.missing,'missing_pending':v.missingPending};
  return {
    'workspace':b.workspace,'month':budgetMonth(b.month),'currency':b.currency,'generated_at':at.toUtc().toIso8601String(),'week_start':b.weekStart,'warning_percent':b.warning,
    ...amounts(b.total),'unallocated_minor':b.unallocated,
    'categories':[
      for(final c in b.categories){'name':c.category,'allocation':c.allocation,...amounts(BudgetAmounts(limit:c.amount,spent:c.between(b.first,b.last).spent,pending:c.between(b.first,b.last).pending,missing:c.between(b.first,b.last).missing,missingPending:c.between(b.first,b.last).missingPending))}
    ],
    'days':[
      for(var i=1;i<=DateTime(b.month.year,b.month.month+1,0).day;i++)
        {'date':planDate(DateTime(b.month.year,b.month.month,i)),'kind':b.kind(DateTime(b.month.year,b.month.month,i)),...amounts(b.day(DateTime(b.month.year,b.month.month,i)))}
    ],
  };
}
Future<List<Map<String,Object?>>> currentMonthlyBudgetProjections(SqliteRepository repo,DateTime at,{String scope='all'})async{
  final service=MonthlyBudgetService(repo),out=<Map<String,Object?>>[];
  for(final workspace in ['personal','work']){
    if(scope!='all'&&scope!=workspace)continue;
    final b=await service.load(workspace,at);
    if(b!=null&&b.categories.isNotEmpty)out.add(monthlyBudgetProjection(b,at));
  }
  return out;
}
