import 'monthly_budget.dart';
import 'dart:convert';
import 'store.dart';

Future<String> expenseAssistantSnapshot(SqliteRepository repo) async {
  final monthly=await currentMonthlyBudgetProjections(repo,DateTime.now());
  return repo.db.transaction((tx)async{
  final columns=<String,List<String>>{
    'expenses':['id','workspace','amount_minor','currency','category','project','date','wallet_id','person_id','vendor_id'],
    'wallets':['id','name','currency','balance_minor','company_id'],
    'projects':['name','company_id','lifehub_id','lifehub_title','lifehub_scope','lifehub_due','lifehub_status'],
    'budgets':['id','name','workspace','currency','amount_minor','start_date','end_date','project'],
    'savings':['id','name','wallet_id','amount_minor','date','project'],
    'people':['id','name','role','peoplehub_id'],
    'vendors':['id','name','peoplehub_id'],
    'planned_transactions':['id','name','direction','workspace','wallet_id','currency','amount_minor','category','due_date','recurrence','enabled'],
    'monthly_plans':['id','workspace','month','currency','work_mask','week_start','warning_percent','alerts'],
    'monthly_categories':['id','plan_id','category','amount_minor','allocation'],
    'monthly_days':['plan_id','day','kind'],
    'pocket_money':['wallet_id','threshold_minor','enabled'],
  };
  final records=<String,Object?>{};
  for(final entry in columns.entries){
    records[entry.key]=await tx.query(entry.key,columns:entry.value,
      where:entry.key=='expenses'?"owner_id='local'":entry.key=='planned_transactions'?'enabled=1':null);
  }
  records['monthly_budget_summary']=monthly;
  return jsonEncode({'format':'HubGraph.snapshot','version':1,'source':'expensehub','generatedAt':DateTime.now().toUtc().toIso8601String(),'records':records});
});
}
