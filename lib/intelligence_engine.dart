import 'dart:convert';
import 'monthly_budget.dart';
import 'dart:async';
import 'package:flutter/services.dart';
import 'package:sqflite/sqflite.dart';
import 'store.dart';
import 'planner_service.dart';

String smartDay(DateTime d) => '${d.year.toString().padLeft(4,'0')}-${d.month.toString().padLeft(2,'0')}-${d.day.toString().padLeft(2,'0')}';
String smartMoney(num minor) => (minor / 100).toStringAsFixed(2);

/// Stable occurrence keys make reminder checks repeatable without duplicate alerts.
String? reminderOccurrence(String kind, int day, DateTime now) {
  if (kind == 'daily') return smartDay(now);
  if (kind == 'weekly') {
    if (day < 1 || day > 7) return null;
    final monday = DateTime(now.year, now.month, now.day - now.weekday + 1);
    if (now.weekday < day) return null;
    return smartDay(monday);
  }
  if (kind == 'monthly') {
    if (day < 1 || day > 31) return null;
    final last = DateTime(now.year, now.month + 1, 0).day;
    if (now.day < (day > last ? last : day)) return null;
    return smartDay(now).substring(0,7);
  }
  return null;
}

/// Device notifications contain no financial details, even on a locked screen.
class SmartDeviceAlerts {
  static const _channel = MethodChannel('expensehub/smart_notifications');
  static set onTap(void Function()? callback){
    _channel.setMethodCallHandler(callback==null?null:(call)async{if(call.method=='alertTapped')callback();});
  }
  static Future<String?> takeAlert() async {
    try{return await _channel.invokeMethod<String>('takeAlert');}
    on PlatformException{return null;}on MissingPluginException{return null;}
  }
  static Future<bool> request() async {
    try { return await _channel.invokeMethod<bool>('request') ?? false; }
    on PlatformException { return false; } on MissingPluginException { return false; }
  }
  static Future<bool> allowed() async {
    try { return await _channel.invokeMethod<bool>('allowed') ?? false; }
    on PlatformException { return false; } on MissingPluginException { return false; }
  }
  static Future<void> show(int id,String key) async {
    try { await _channel.invokeMethod<void>('show', {'id': id,'key':key}); }
    on PlatformException { /* The in-app alert is still available. */ }
    on MissingPluginException { /* Non-Android platforms keep in-app alerts. */ }
  }
  static Future<void> schedule(Map<String,int> alarms)async{
    try{await _channel.invokeMethod<void>('schedule',{'alarms':alarms});}
    on PlatformException {/* In-app notifications remain available. */}
    on MissingPluginException {/* No platform alarm implementation. */}
  }
}

class BudgetUsage {
  final double spent;
  final int missing;
  const BudgetUsage(this.spent, this.missing);
}

class IntelligenceEngine {
  final SqliteRepository repo;
  IntelligenceEngine(this.repo);
  Database get db => repo.db;
  Future<void>? _active;

  Future<String?> preference(String key) async {
    final rows = await db.query('preferences', where: 'key=?', whereArgs: [key]);
    return rows.isEmpty ? null : rows.first['value'] as String;
  }
  Future<void> setPreference(String key, String value) async {
    await db.insert('preferences', {'key': key, 'value': value}, conflictAlgorithm: ConflictAlgorithm.replace);
  }
  Future<int> unread() async => Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM smart_notifications WHERE archived=0 AND read=0')) ?? 0;
  Future<BudgetUsage> usage(Map<String,Object?> budget, String until) async {
    final rows = await db.query('expenses', where: "owner_id='local' AND workspace=? AND date>=? AND date<=? AND date<=? AND (?='' OR project=?)", whereArgs: [budget['workspace'], budget['start_date'], budget['end_date'], until, budget['project'], budget['project']]);
    double total = 0;
    int missing = 0;
    for (final r in rows) {
      final amount = await repo.convertMinor(r['amount_minor'] as int, r['currency'] as String, budget['currency'] as String, r['date'] as String);
      if (amount == null) { missing++; } else { total += amount; }
    }
    return BudgetUsage(total, missing);
  }
  Future<void> publish(String key, String title, String body) async {
    final id = await db.transaction<int?>((tx) async {
      if ((await tx.query('smart_notifications', columns: ['id'], where: 'event_key=?', whereArgs: [key], limit: 1)).isNotEmpty) return null;
      return tx.insert('smart_notifications', {'event_key': key, 'title': title, 'body': body, 'created_at': DateTime.now().toUtc().toIso8601String()});
    });
    if (id != null && await preference('smart_device_alerts') == '1') await SmartDeviceAlerts.show(id,key);
  }
  Future<void> check({DateTime? now}) async {
    final inFlight = _active;
    if (inFlight != null) { await inFlight; return; }
    final task = _evaluate(now ?? DateTime.now());
    _active = task;
    try { await task; } finally { _active = null; }
  }
  Future<void> _evaluate(DateTime now) async {
    final day = smartDay(now);
    final budgets = await db.query('budgets', where: 'start_date<=? AND end_date>=?', whereArgs: [day,day]);
    final used = <int,BudgetUsage>{};
    Future<BudgetUsage> getUsage(Map<String,Object?> b) async {
      final id = b['id'] as int;
      return used[id] ??= await usage(b,day);
    }
    Future<void> budgetAlert(Map<String,Object?> b, int percent, String prefix, String label) async {
      final stat = await getUsage(b);
      final limit = (b['amount_minor'] as int)/100;
      if (limit <= 0 || stat.spent < limit * percent / 100) return;
      final rate = (stat.spent / limit * 100).floor();
      await publish('$prefix:${b['id']}:${b['start_date']}:${b['end_date']}:${b['amount_minor']}:$percent', label,
        '${b['name']} (${b['workspace']}): $rate% of limit recorded. ${b['currency']} ${stat.spent.toStringAsFixed(2)} / ${limit.toStringAsFixed(2)}.${stat.missing>0 ? ' ${stat.missing} expenses lack exchange rates; actual usage may be higher.' : ''}');
    }
    final projections=<Map<String,Object?>>[];
    final service=MonthlyBudgetService(repo);
    final budgetAlerts=await preference('smart_budget_alerts')!='0';
    if (budgetAlerts) {
      for (final b in budgets) {
        final stat = await getUsage(b);
        final limit = (b['amount_minor'] as int)/100;
        if (stat.spent >= limit) { await budgetAlert(b,100,'budget','Budget limit reached'); }
        else { await budgetAlert(b,80,'budget','Budget warning'); }
      }
    }
    for(final scope in ['personal','work']){
      final monthly=await service.load(scope,now);
      if(monthly==null||monthly.categories.isEmpty)continue;
      projections.add(monthlyBudgetProjection(monthly,now));
      if(budgetAlerts){for(final alert in monthlyBudgetAlerts(monthly,now)){await publish(alert.key,alert.title,alert.body);}}
    }
    await setPreference('monthly_budget_projection_v1',jsonEncode(projections));
    await checkPlanner(now);
    final rules = await db.query('automation_rules', where: 'enabled=1', orderBy: 'id');
    for (final r in rules) {
      final id = r['id'] as int, kind = r['kind'] as String, name = r['name'] as String;
      final threshold = r['threshold'] as int;
      if (kind == 'wallet_low') {
        final wallets = await db.query('wallets', where: 'id=?', whereArgs: [r['target_id']]);
        if (wallets.isEmpty) continue;
        final w = wallets.first;
        if ((w['balance_minor'] as int) < threshold) {
          await publish('rule:$id:wallet:$day', name, '${w['name']} balance: ${w['currency']} ${smartMoney(w['balance_minor'] as int)}. Alert limit: ${smartMoney(threshold)}.');
        }
      } else if (kind == 'budget_threshold') {
        for (final b in budgets.where((b) => b['id'] == r['target_id'])) {
          if (threshold > 0) await budgetAlert(b,threshold,'rule:$id',name);
        }
      } else {
        final occurrence = reminderOccurrence(kind,r['day'] as int,now);
        if (occurrence == null) continue;
        final message = (r['message'] as String).trim();
        await publish('rule:$id:$kind:$occurrence',name,message.isEmpty ? 'Your scheduled reminder is due.' : message);
      }
    }
  }

  Future<void> checkPlanner(DateTime now) async {
    final today=planDate(now);
    if(await preference('smart_pocket_alerts')!='0'){
      final pockets=await PlannerService(repo).pockets();
      for(final p in pockets){if(p['enabled']==1&&(p['balance_minor'] as int)<(p['threshold_minor'] as int))await publish('pocket:${p['wallet_id']}:$today','Pocket money running low','${p['name']}: ${p['currency']} ${moneyText(p['balance_minor'] as int)}; reminder limit ${moneyText(p['threshold_minor'] as int)}.');}
    }
    if(await preference('smart_planner_alerts')=='0'){await SmartDeviceAlerts.schedule({});return;}
    final rows=await db.rawQuery('SELECT p.*,w.name AS wallet_name,w.balance_minor,w.currency AS wallet_currency FROM planned_transactions p LEFT JOIN wallets w ON p.wallet_id=w.id WHERE p.enabled=1 ORDER BY p.due_date');
    final needed=<int,int>{},wallets=<int,Map<String,Object?>>{};final alarms=<String,int>{};final device=await preference('smart_device_alerts')=='1';
    Future<void> schedule(String key,DateTime d)async{if(!device||!d.isAfter(now)||alarms.length>=100)return;if((await db.query('smart_notifications',columns:['id'],where:'event_key=?',whereArgs:[key],limit:1)).isEmpty)alarms[key]=d.millisecondsSinceEpoch;}
    for(final p in rows){
      final due=validPlanDate(p['due_date'] as String);if(due==null)continue;final remaining=calendarDaysBetween(now,due),receive=p['direction']=='receive',type=receive?'receiving':'payment',id=p['id'],date=p['due_date'];
      if(device&&remaining>=0){final lead=addCalendarDays(due,-(p['reminder_days'] as int));if((p['reminder_days'] as int)>0)await schedule('plan:$id:$date:upcoming',DateTime(lead.year,lead.month,lead.day,9));await schedule('plan:$id:$date:due',DateTime(due.year,due.month,due.day,9));final late=addCalendarDays(due,1);await schedule('plan:$id:$date:overdue',DateTime(late.year,late.month,late.day,9));}
      if(remaining<0){await publish('plan:$id:$date:overdue','Overdue $type','${p['name']} · ${p['currency']} ${moneyText(p['amount_minor'] as int)} was due $date. Review the planner.');}
      else if(remaining==0){await publish('plan:$id:$date:due','${receive?'Money expected':'Payment due'} today','${p['name']} · ${p['currency']} ${moneyText(p['amount_minor'] as int)}. Confirm only after the actual transaction.');}
      else if(remaining<=(p['reminder_days'] as int)){await publish('plan:$id:$date:upcoming','Upcoming $type','${p['name']} · ${p['currency']} ${moneyText(p['amount_minor'] as int)} due $date (in $remaining days).');}
      if(!receive&&remaining<=7&&p['balance_minor']!=null&&p['wallet_currency']==p['currency']){final w=p['wallet_id'] as int;wallets[w]=p;needed.update(w,(v)=>v+(p['amount_minor'] as int),ifAbsent:()=>p['amount_minor'] as int);}
    }
    await SmartDeviceAlerts.schedule(alarms);
    if(await preference('smart_cashflow_alerts')!='0'){
      for(final e in needed.entries){final w=wallets[e.key]!,balance=w['balance_minor'] as int;if(e.value>balance){await publish('cashflow:${e.key}:$today','Upcoming payments exceed wallet balance','${w['wallet_name']}: ${w['currency']} ${moneyText(e.value)} planned (overdue and next 7 days, next occurrence per plan); available ${moneyText(balance)}. Expected receipts are not counted as funds.');}}
    }
  }

  /// Read-only tool routing. Model outputs are never treated as SQL or transactions.
  static const intents = ['month','last_month','recent','wallets','budgets','savings','categories','upcoming','pocket','receiving','recurring','help'];
  String? localIntent(String input) {
    final s = input.toLowerCase();
    bool any(List<String> terms) => terms.any(s.contains);
    if (any(['transfer','delete','add expense','create','record','save expense','احذف','حول','حوّل','سجل','سجّل','أضف','اضف','انشئ','أنشئ'])) return 'help';
    if(any(['pocket money','pocket wallet','مصروف جيب','مصروف الجيب']))return 'pocket';
    if(any(['recurring','recurrent','متكرر','متكررة']))return 'recurring';
    if(any(['upcoming receiving','expected receiving','expected income','upcoming income','قبض قادم','واردات قادمة']))return 'receiving';
    if(any(['upcoming','planned','due','قادم','مستحق']))return 'upcoming';
    if (any(['wallet','balance','محفظ','رصيد','أرصدة'])) return 'wallets';
    if (any(['budget','ميزان','موازنة'])) return 'budgets';
    if (any(['saving','ادخار','إدخار','توفير','مدخر'])) return 'savings';
    if (any(['category','categories','breakdown','تصنيف','فئات','أقسام'])) return 'categories';
    if (any(['last month','previous month','الشهر الماضي','الشهر السابق'])) return 'last_month';
    if (any(['recent','latest','last expense','آخر','اخر','أحدث'])) return 'recent';
    if (any(['month','spent','spending','expense','total','شهر','مصروف','إنفاق','انفاق','صرف','إجمالي','اجمالي'])) return 'month';
    return null;
  }
  Future<String> reply(String intent, String workspace, {bool arabic = false, DateTime? now}) async {
    final date = now ?? DateTime.now();
    final today = smartDay(date);
    final scope = workspace == 'personal' ? (arabic?'الشخصي':'Personal') : (arabic?'العمل':'Work');
    String lines(List<String> list) => list.isEmpty ? (arabic?'لا توجد سجلات.':'No records found.') : list.join('\n');
    if(intent=='pocket'){final entries=await PlannerService(repo).pockets();return '${arabic?'مصروف الجيب':'Pocket money (all pocket wallets)'}\n${lines([for(final p in entries) '${p['name']}: ${p['currency']} ${moneyText(p['balance_minor'] as int)} · limit ${moneyText(p['threshold_minor'] as int)}'])}';}
    if(['upcoming','receiving','recurring'].contains(intent)){final rows=(await PlannerService(repo).plans(workspace)).where((p)=>p['enabled']==1&&(intent!='receiving'||p['direction']=='receive')&&(intent!='recurring'||p['recurrence']!='once')).take(12);return '${arabic?'المعاملات المخططة':'Planned transactions'} · $scope\n${lines([for(final p in rows) '${p['due_date']} · ${p['name']} · ${p['direction']=='receive'?'receive':'pay'} ${p['currency']} ${moneyText(p['amount_minor'] as int)} (${p['recurrence']})'])}';}
    if (intent == 'wallets') {
      final rows = await db.query('wallets',orderBy:'name');
      return '${arabic?'أرصدة المحافظ (جميع المحافظ)':'Wallet balances (all wallets)'}\n${lines([for(final w in rows) '${w['name']}: ${w['currency']} ${smartMoney(w['balance_minor'] as int)}'])}';
    }
    if (intent == 'savings') {
      final rows = await db.rawQuery('SELECT w.currency, SUM(s.amount_minor) AS total FROM savings s JOIN wallets w ON w.id=s.wallet_id GROUP BY w.currency');
      return '${arabic?'المدخرات المسجلة (جميع المحافظ)':'Recorded savings (all wallets)'}\n${lines([for(final r in rows) '${r['currency']} ${smartMoney(r['total'] as num)}'])}';
    }
    if (intent == 'budgets') {
      final rows = await db.query('budgets',where:'workspace=? AND start_date<=? AND end_date>=?',whereArgs:[workspace,today,today]);
      final out = <String>[];
      for (final b in rows) { final u = await usage(b,today); out.add('${b['name']}: ${b['currency']} ${u.spent.toStringAsFixed(2)} / ${smartMoney(b['amount_minor'] as int)}${u.missing>0?' (${u.missing} ${arabic?'أسعار صرف مفقودة':'missing exchange rates'})':''}'); }
      final monthly=await MonthlyBudgetService(repo).load(workspace,DateTime.parse(today));
      if(monthly!=null&&monthly.categories.isNotEmpty){
        final day=monthly.day(DateTime.parse(today)),week=monthly.weekAmounts(DateTime.parse(today)),total=monthly.total;
        out.add('Monthly category budget: ${monthly.currency} ${smartMoney(total.spent)} / ${smartMoney(total.limit)}; remaining ${smartMoney(total.remaining)}.');
        out.add('Today remaining: ${smartMoney(day.remaining)}; week remaining: ${smartMoney(week.remaining)}; month after pending payments: ${smartMoney(total.afterPlans)}.');
        if(!total.complete)out.add('Some records lack exchange rates; these totals are incomplete.');
      }
      return '${arabic?'الميزانيات الحالية':'Active budgets'} · $scope\n${lines(out)}';
    }
    if (intent == 'recent') {
      final rows = await db.query('expenses',where:'workspace=? AND owner_id=?',whereArgs:[workspace,'local'],orderBy:'date DESC, updated_at DESC',limit:5);
      return '${arabic?'آخر المصروفات':'Recent expenses'} · $scope\n${lines([for(final e in rows) '${e['date']} · ${e['description']}: ${e['currency']} ${smartMoney(e['amount_minor'] as int)}'])}';
    }
    if (['month','last_month','categories'].contains(intent)) {
      final start = intent=='last_month'?DateTime(date.year,date.month-1,1):DateTime(date.year,date.month,1);
      final end = intent=='last_month'?DateTime(date.year,date.month,0):date;
      final from = smartDay(start), to = smartDay(end), currency = await preference('default_currency') ?? 'USD';
      final rows = await db.query('expenses',where:'workspace=? AND owner_id=? AND date>=? AND date<=?',whereArgs:[workspace,'local',from,to]);
      final totals = <String,int>{}, grouped = <String,double>{};
      double converted = 0; int missing = 0;
      for (final e in rows) {
        final code=e['currency'] as String, amount=e['amount_minor'] as int;
        totals.update(code,(v)=>v+amount,ifAbsent:()=>amount);
        final value=await repo.convertMinor(amount,code,currency,e['date'] as String);
        if(value==null){missing++;continue;}
        converted+=value; final category=e['category'] as String;
        grouped.update(category,(v)=>v+value,ifAbsent:()=>value);
      }
      final groups=grouped.entries.toList()..sort((a,b)=>b.value.compareTo(a.value));
      return '$scope · $from — $to\n${arabic?'المصروفات':'Expenses'}: ${rows.length}\n${lines([for(final e in totals.entries) '${e.key} ${smartMoney(e.value)}'])}\n${arabic?'الإجمالي المحوّل':'Converted total'}: $currency ${converted.toStringAsFixed(2)}${missing>0?'\n$missing ${arabic?'مصروفات دون سعر صرف (مستبعدة)':'expenses with missing rates (excluded)'}':''}${intent=='categories'?'\n${lines([for(final e in groups) '${e.key}: $currency ${e.value.toStringAsFixed(2)}'])}':''}';
    }
    return arabic?'يمكنني عرض مصروفات الشهر، الشهر الماضي، آخر المصروفات، المحافظ، الميزانيات، المدخرات وتصنيف المصروفات. استخدم شاشة الإنشاء لتعديل البيانات.':'I can show this month, last month, recent expenses, wallets, budgets, savings and category totals. Use Create to record or change financial data.';
  }
}
