import 'package:flutter/material.dart';
import 'store.dart';
import 'wallet_adjustments.dart';
import 'planner_service.dart';

/// Wallet forecast is explicitly separate from recorded money.
class CashFlowPage extends StatefulWidget{
 final SqliteRepository repo;
 const CashFlowPage(this.repo,{super.key});
 @override State<CashFlowPage> createState()=>_CashFlowPageState();
}
class _CashFlowPageState extends State<CashFlowPage>{
 int horizon=30;late Future<List<Map<String,Object?>>> data=load();
 Future<List<Map<String,Object?>>> load()=>widget.repo.db.rawQuery("""SELECT w.*,COALESCE((SELECT SUM(f.amount_minor) FROM wallet_funds f WHERE f.wallet_id=w.id AND substr(f.date,1,10)>=?),0) AS credits,COALESCE((SELECT SUM(e.amount_minor) FROM expenses e WHERE e.wallet_id=w.id AND e.owner_id='local' AND e.date>=?),0) AS spending,COALESCE((SELECT SUM(p.amount_minor) FROM planned_transactions p WHERE p.wallet_id=w.id AND p.enabled=1 AND p.direction='spend' AND p.currency=w.currency AND p.due_date<=?),0) AS payable,COALESCE((SELECT SUM(p.amount_minor) FROM planned_transactions p WHERE p.wallet_id=w.id AND p.enabled=1 AND p.direction='receive' AND p.currency=w.currency AND p.due_date<=?),0) AS receivable FROM wallets w ORDER BY w.sort_order,w.name""",[planDate(DateTime(DateTime.now().year,DateTime.now().month,1)),planDate(DateTime(DateTime.now().year,DateTime.now().month,1)),planDate(addCalendarDays(DateTime.now(),horizon)),planDate(addCalendarDays(DateTime.now(),horizon))]);
 @override Widget build(BuildContext context){final cs=Theme.of(context).colorScheme;return Scaffold(appBar:AppBar(title:const Text('Wallet cash flow')),body:FutureBuilder(future:data,builder:(context,s){
   if(s.hasError)return Center(child:Text('${s.error}'));if(s.connectionState!=ConnectionState.done||!s.hasData)return const Center(child:CircularProgressIndicator());
   return ListView(padding:const EdgeInsets.all(18),children:[
    Text('Balance forecast',style:Theme.of(context).textTheme.headlineSmall),const Text('Current balances and next unresolved planned payments. Expected receipts are not available to spend.'),
    const SizedBox(height:12),SegmentedButton<int>(segments:const [ButtonSegment(value:7,label:Text('7 days')),ButtonSegment(value:30,label:Text('30 days')),ButtonSegment(value:90,label:Text('90 days'))],selected:{horizon},onSelectionChanged:(v)=>setState((){horizon=v.first;data=load();})),
    const SizedBox(height:14),
    if(s.data!.isEmpty)const Text('No wallets yet.'),
    for(final w in s.data!)...[
     Card(child:Padding(padding:const EdgeInsets.all(18),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
       Text('${w['name']}',style:Theme.of(context).textTheme.titleLarge),
       _line('Current balance',w['currency'],w['balance_minor']),
       _line('Recorded credits this month',w['currency'],w['credits']),
       _line('Recorded expenses this month',w['currency'],w['spending']),
       const Divider(),
       _line('Overdue + upcoming spending',w['currency'],w['payable']),
       _line('Expected receipts',w['currency'],w['receivable']),
       const SizedBox(height:12),const Text('After planned spending (no expected receipts)'),
       Text("${w['currency']} ${minorText((w['balance_minor'] as int)-(w['payable'] as int))}",style:Theme.of(context).textTheme.headlineSmall?.copyWith(color:(w['balance_minor'] as int)<(w['payable'] as int)?cs.error:cs.secondary)),
       _line('Forecast if all expected receipts arrive',w['currency'],(w['balance_minor'] as int)-(w['payable'] as int)+(w['receivable'] as int)),
     ]))),
    ],
    const Text('Forecast includes one next occurrence per active plan. Transfers, savings and balance adjustments are reflected in the current balance, not counted as recorded expenses or wallet credits.')
   ]);
 }));}
 Widget _line(String label,Object? currency,Object? value)=>Padding(padding:const EdgeInsets.symmetric(vertical:5),child:Row(children:[Expanded(child:Text(label)),Text('$currency ${minorText(value as int)}',style:const TextStyle(fontWeight:FontWeight.w600))]));
}
