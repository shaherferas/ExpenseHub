import 'package:sqflite/sqflite.dart';
import 'store.dart';

String planDate(DateTime d) => '${d.year.toString().padLeft(4,'0')}-${d.month.toString().padLeft(2,'0')}-${d.day.toString().padLeft(2,'0')}';
DateTime calendarDay(DateTime d)=>DateTime(d.year,d.month,d.day);
DateTime addCalendarDays(DateTime d,int days)=>DateTime(d.year,d.month,d.day+days);
int calendarDaysBetween(DateTime a,DateTime b)=>DateTime.utc(b.year,b.month,b.day).difference(DateTime.utc(a.year,a.month,a.day)).inDays;
int? moneyMinor(String text){final m=RegExp(r'^([0-9]{1,10})(?:\.([0-9]{1,2}))?$').firstMatch(text.trim());if(m==null)return null;return int.parse(m[1]!)*100+int.parse((m[2]??'').padRight(2,'0'));}
String moneyText(num minor)=>(minor/100).toStringAsFixed(2);
DateTime? validPlanDate(String text){final d=DateTime.tryParse(text);return d!=null&&planDate(d)==text&&d.year>=2000&&d.year<=2100?d:null;}
DateTime? nextOccurrence(DateTime current,String recurrence,int anchor){
  switch(recurrence){case 'once':return null;case 'daily':return addCalendarDays(current,1);case 'weekly':return addCalendarDays(current,7);case 'monthly':case 'yearly':final month=recurrence=='monthly'?DateTime(current.year,current.month+1,1):DateTime(current.year+1,current.month,1);final last=DateTime(month.year,month.month+1,0).day;return DateTime(month.year,month.month,anchor.clamp(1,last).toInt());default:throw ArgumentError('Invalid recurrence');}
}
class PlannerService {
  final SqliteRepository repo;
  PlannerService(this.repo);
  Database get db=>repo.db;
  static const repeats=['once','daily','weekly','monthly','yearly'];
  Future<List<Map<String,Object?>>> plans(String workspace)=>db.rawQuery('SELECT p.*,w.name AS wallet_name,w.balance_minor FROM planned_transactions p LEFT JOIN wallets w ON p.wallet_id=w.id WHERE p.workspace=? ORDER BY p.enabled DESC,p.due_date,p.id',[workspace]);
  Future<List<Map<String,Object?>>> pockets()=>db.rawQuery('SELECT p.*,w.name,w.currency,w.balance_minor FROM pocket_money p JOIN wallets w ON p.wallet_id=w.id ORDER BY w.name');
  static Future<Map<String,Object?>> wallet(DatabaseExecutor tx,int id,{String? currency})async{
    final rows=await tx.query('wallets',where:'id=?',whereArgs:[id]);if(rows.isEmpty)throw StateError('Wallet no longer exists.');final w=rows.first;if(currency!=null&&w['currency']!=currency)throw StateError('Wallet currency changed. Update the linked record.');return w;
  }
  static void positive(int amount){if(amount<=0||amount>999999999999)throw StateError('Enter a valid positive amount.');}
  static Future<int> credit(DatabaseExecutor tx,int id,String currency,int amount,String date)async{
    positive(amount);await wallet(tx,id,currency:currency);final fund=await tx.insert('wallet_funds',{'wallet_id':id,'amount_minor':amount,'date':date});await tx.rawUpdate('UPDATE wallets SET balance_minor=balance_minor+? WHERE id=?',[amount,id]);return fund;
  }
  static Future<String> expense(DatabaseExecutor tx,{required int walletId,required String currency,required int amount,required String description,required String workspace,required String category,required String date,required String notes,required String id})async{
    positive(amount);final w=await wallet(tx,walletId,currency:currency);if((w['balance_minor'] as int)<amount)throw StateError('Insufficient available wallet balance.');
    if(!['work','personal'].contains(workspace)||description.trim().isEmpty)throw StateError('Invalid expense.');
    final types=await tx.query('expense_types',where:'workspace=? AND name=?',whereArgs:[workspace,category]);if(types.isEmpty)throw StateError('Select an existing expense type.');
    await tx.insert('expenses',{'id':id,'workspace':workspace,'owner_id':'local','description':description.trim(),'amount_minor':amount,'currency':currency,'category':category,'project':'','source':w['name'],'wallet_id':walletId,'date':date,'notes':notes,'attachments':'[]','updated_at':DateTime.now().toUtc().toIso8601String()});
    await tx.rawUpdate('UPDATE wallets SET balance_minor=balance_minor-? WHERE id=?',[amount,walletId]);return id;
  }
  Future<void> configurePocket({required int walletId,required int threshold,required bool enabled})async{
    if(threshold<0||threshold>999999999999)throw StateError('Enter a valid alert limit.');
    await db.transaction((tx)async{await wallet(tx,walletId);await tx.insert('pocket_money',{'wallet_id':walletId,'threshold_minor':threshold,'enabled':enabled?1:0},conflictAlgorithm:ConflictAlgorithm.replace);});
  }
  Future<void> createPocket(String name,String currency,int threshold)async{
    if(name.trim().isEmpty||threshold<0||threshold>999999999999)throw StateError('Enter a name and a valid alert limit.');
    await db.transaction((tx)async{if((await tx.query('currencies',where:'code=?',whereArgs:[currency])).isEmpty)throw StateError('Choose an existing currency.');final id=await tx.insert('wallets',{'name':name.trim(),'currency':currency,'balance_minor':0,'details':'Pocket money','color':0xff17665e});await tx.insert('pocket_money',{'wallet_id':id,'threshold_minor':threshold,'enabled':1});});
  }
  Future<int> savePlan(Map<String,Object?> value,{int? id})async{
    final due=validPlanDate(value['due_date'] as String);if(due==null)throw StateError('Choose a valid date.');
    final amount=value['amount_minor'] as int;positive(amount);
    if(!repeats.contains(value['recurrence'])||!['spend','receive'].contains(value['direction'])||!['work','personal'].contains(value['workspace'])||(value['name'] as String).trim().isEmpty|| (value['reminder_days'] as int)<0||(value['reminder_days'] as int)>30)throw StateError('Invalid plan.');
    return db.transaction<int>((tx)async{
      final w=await wallet(tx,value['wallet_id'] as int,currency:value['currency'] as String);
      if(value['direction']=='spend'&&(await tx.query('expense_types',where:'workspace=? AND name=?',whereArgs:[value['workspace'],value['category']])).isEmpty)throw StateError('Select an existing expense type.');
      final data={...value,'currency':w['currency']};
      if(id==null){return tx.insert('planned_transactions',data);}
      else{final done=await tx.query('planned_history',where:'plan_id=? AND due_date=?',whereArgs:[id,value['due_date']]);if(done.isNotEmpty)throw StateError('This occurrence was already resolved. Choose another due date.');final count=await tx.update('planned_transactions',data,where:'id=?',whereArgs:[id]);if(count!=1)throw StateError('Plan no longer exists.');return id;}
    });
  }
  /// Record or skip exactly one occurrence; update balance and history atomically.
  Future<void> resolve(int id,String expectedDue,{required bool record,DateTime? recordedAt})async{
    await db.transaction((tx)async{
      final rows=await tx.query('planned_transactions',where:'id=? AND enabled=1',whereArgs:[id]);if(rows.isEmpty||rows.first['due_date']!=expectedDue)throw StateError('Occurrence has changed. Refresh first.');
      final p=rows.first;final amount=p['amount_minor'] as int,currency=p['currency'] as String,walletId=p['wallet_id'] as int;
      if((await tx.query('planned_history',where:'plan_id=? AND due_date=?',whereArgs:[id,expectedDue])).isNotEmpty)throw StateError('Occurrence already resolved.');
      final at=recordedAt??DateTime.now(), date=planDate(at);String? expenseId;int? fundId;
      if(record){if(p['direction']=='spend'){expenseId=await expense(tx,walletId:walletId,currency:currency,amount:amount,description:p['name'] as String,workspace:p['workspace'] as String,category:p['category'] as String,date:date,notes:'Planned for $expectedDue. ${p['notes']}',id:'plan-$id-$expectedDue-${at.microsecondsSinceEpoch}');}else{fundId=await credit(tx,walletId,currency,amount,date);}}
      await tx.insert('planned_history',{'plan_id':id,'name':p['name'],'direction':p['direction'],'currency':currency,'amount_minor':amount,'due_date':expectedDue,'resolved_at':at.toUtc().toIso8601String(),'status':record?'recorded':'skipped','expense_id':expenseId,'fund_id':fundId});
      final next=nextOccurrence(DateTime.parse(expectedDue),p['recurrence'] as String,p['anchor_day'] as int);
      await tx.update('planned_transactions',next==null?{'enabled':0}:{'due_date':planDate(next)},where:'id=?',whereArgs:[id]);
    });
  }
}
