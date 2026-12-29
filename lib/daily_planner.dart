import 'monthly_budget.dart';
import 'monthly_budget_page.dart';
import 'lifehub_schedule.dart';
import 'package:flutter/material.dart';
import 'ivy_theme.dart';
import 'package:sqflite/sqflite.dart';
import 'auth.dart';
import 'intelligence_engine.dart';
import 'planner_service.dart';
import 'planner.dart';
import 'wallet_adjustments.dart';

class DailyPlanner extends StatefulWidget{
 final IntelligenceEngine engine;final String workspace;final String? initialCurrency;final DateTime? initialDay;final String? focusedId;
 const DailyPlanner(this.engine,this.workspace,{super.key,this.initialCurrency,this.initialDay,this.focusedId});
 @override State<DailyPlanner> createState()=>_DailyPlannerState();
}
class _DailyPlannerState extends State<DailyPlanner> with WidgetsBindingObserver{
 late DateTime date=calendarDay(widget.initialDay??DateTime.now());late String workspace=widget.workspace=='all'?'personal':widget.workspace;
 late String? currency=widget.initialCurrency;late String? focusedId=widget.focusedId;bool busy=false;
 late Future<({List<String> currencies,List<Map<String,Object?>> actual,List<Map<String,Object?>> planned,int? limit,Set<String> links,MonthlyBudgetSnapshot? budget})> data=load();
 Future<({List<String> currencies,List<Map<String,Object?>> actual,List<Map<String,Object?>> planned,int? limit,Set<String> links,MonthlyBudgetSnapshot? budget})> load()async{
   final db=widget.engine.db,day=planDate(date),ws=workspace;
   final currencies=(await db.query('currencies',orderBy:'code')).map((x)=>x['code'] as String).toList();
   final pref=await widget.engine.preference('default_currency')??'USD';
   if(currencies.isEmpty)currencies.add('USD');
   final c=currency!=null&&currencies.contains(currency)?currency!:currencies.contains(pref)?pref:currencies.first;
   currency=c;
   final actual=await db.query('expenses',where:"owner_id='local' AND workspace=? AND date=? AND currency=?",whereArgs:[ws,day,c],orderBy:'updated_at DESC');
   final planned=await db.rawQuery('SELECT p.*,w.name AS wallet_name,w.balance_minor FROM planned_transactions p LEFT JOIN wallets w ON w.id=p.wallet_id WHERE p.workspace=? AND p.currency=? AND p.enabled=1 AND p.due_date<=? ORDER BY p.due_date,p.id',[ws,c,day]);
   final limits=await db.query('daily_limits',where:'workspace=? AND currency=? AND day=?',whereArgs:[ws,c,day]);
   return (currencies:currencies,actual:actual,planned:planned,limit:limits.isEmpty?null:limits.first['amount_minor'] as int,links:await LifeHubSchedule.linked(widget.engine.repo),budget:await MonthlyBudgetService(widget.engine.repo).load(ws,date));
 }
 @override void initState(){super.initState();WidgetsBinding.instance.addObserver(this);}
 @override void dispose(){WidgetsBinding.instance.removeObserver(this);super.dispose();}
 @override void didChangeAppLifecycleState(AppLifecycleState state){if(state==AppLifecycleState.resumed){refresh();takeReturn();}}
 Future<void> takeReturn()async{if(!mounted||ModalRoute.of(context)?.isCurrent!=true||!auth.signedIn||auth.locked)return;try{final ref=await LifeHubSchedule.incoming(widget.engine.repo);if(ref==null||!mounted)return;final d=DateTime.tryParse(ref['day'] as String);if(d==null)return;setState((){date=d;workspace=ref['scope'] as String;currency=ref['currency'] as String?;focusedId=ref['id'].toString();data=load();});}catch(_){}}
 Future<void> link(Map<String,Object?> row,{bool actual=false})async{if(busy||!auth.signedIn||auth.locked)return;await openExpenseSchedule(context,widget.engine.repo,row,actual:actual);refresh();}
 void refresh(){if(mounted)setState(()=>data=load());}
 Future<void> limit(int? old)async{
   final day=planDate(date),ws=workspace,c=currency;
   if(c==null)return;
   String value=old==null?'':minorText(old);
   final result=await showDialog<String>(context:context,builder:(c)=>StatefulBuilder(builder:(c,set)=>AlertDialog(scrollable:true,title:Text('Daily allowance · ${currency!}'),content:IvyField(TextFormField(initialValue:value,onChanged:(v)=>set(()=>value=v),keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Amount (empty = no limit)'))),actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('Cancel')),FilledButton(onPressed:value.trim().isEmpty||(signedMinor(value)??-1)>=0?()=>Navigator.pop(c,value):null,child:const Text('Save'))])));
   if(result==null||!mounted||!auth.signedIn||auth.locked)return;
   final db=widget.engine.db;
   try{if(result.trim().isEmpty){await db.delete('daily_limits',where:'workspace=? AND currency=? AND day=?',whereArgs:[ws,c,day]);}
   else{await db.insert('daily_limits',{'workspace':ws,'currency':c,'day':day,'amount_minor':signedMinor(result)!},conflictAlgorithm:ConflictAlgorithm.replace);}refresh();}
   catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('$e')));}
 }
 Future<void> edit([Map<String,Object?>? p])async{
   await Navigator.push(context,MaterialPageRoute(builder:(_)=>PlanEditor(widget.engine,workspace,row:p,draft:{'date':planDate(date)})));refresh();
 }
 Future<void> resolve(Map<String,Object?> p,bool record)async{
   if(busy)return;
   final ok=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(title:Text(record?'Record actual transaction?':'Skip occurrence?'),content:Text(record?"${p['name']}: ${p['currency']} ${minorText(p['amount_minor'] as int)} will be recorded today and the wallet will change. Only confirm after the actual payment or receipt.":'No wallet change will be made.'),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:Text(record?'Record now':'Skip'))]));
   if(ok!=true||!mounted||!auth.signedIn||auth.locked)return;
   setState(()=>busy=true);try{await PlannerService(widget.engine.repo).resolve(p['id'] as int,p['due_date'] as String,record:record);await widget.engine.check();}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('$e')));}finally{if(mounted)setState((){busy=false;data=load();});}
 }
 @override Widget build(BuildContext context){
  final cs=Theme.of(context).colorScheme,day=planDate(date),today=planDate(DateTime.now());
  final monday=addCalendarDays(date,1-date.weekday);
  return Scaffold(appBar:AppBar(title:const Text('Daily planner'),actions:[IconButton(tooltip:'Recurring plans',icon:const Icon(Icons.event_repeat),onPressed:()async{await Navigator.push(context,MaterialPageRoute(builder:(_)=>PlannerPage(widget.engine,workspace)));refresh();})]),floatingActionButton:FloatingActionButton.extended(onPressed:busy?null:()=>edit(),icon:const Icon(Icons.add),label:const Text('Plan expense')),body:FutureBuilder(future:data,builder:(context,s){
   if(s.hasError)return Center(child:Text('${s.error}'));if(!s.hasData)return const Center(child:CircularProgressIndicator());
   final d=s.data!,c=currency!,spent=d.actual.fold<int>(0,(v,r)=>v+(r['amount_minor'] as int));
   final due=d.planned.where((p)=>p['due_date']==day).toList(),overdue=d.planned.where((p)=>(p['due_date'] as String).compareTo(day)<0).toList();
   final pending=due.where((p)=>p['direction']=='spend').fold<int>(0,(v,r)=>v+(r['amount_minor'] as int));
   final receive=due.where((p)=>p['direction']=='receive').fold<int>(0,(v,r)=>v+(r['amount_minor'] as int));
   return ListView(padding:const EdgeInsets.fromLTRB(18,12,18,100),children:[
    SegmentedButton<String>(segments:const [ButtonSegment(value:'personal',label:Text('Personal')),ButtonSegment(value:'work',label:Text('Work'))],selected:{workspace},onSelectionChanged:(v){setState(()=>workspace=v.first);refresh();}),
    const SizedBox(height:12),Row(children:[IconButton(onPressed:busy?null:(){date=addCalendarDays(date,-7);refresh();},icon:const Icon(Icons.chevron_left)),Expanded(child:TextButton.icon(onPressed:()async{final pick=await showDatePicker(context:context,initialDate:date,firstDate:DateTime(2000),lastDate:DateTime(2100));if(pick!=null&&mounted){date=pick;refresh();}},icon:const Icon(Icons.calendar_month),label:Text(day))),IconButton(onPressed:busy?null:(){date=addCalendarDays(date,7);refresh();},icon:const Icon(Icons.chevron_right))]),
    Row(children:[for(int i=0;i<7;i++)Expanded(child:Padding(padding:const EdgeInsets.symmetric(horizontal:2),child:InkWell(borderRadius:BorderRadius.circular(14),onTap:(){date=addCalendarDays(monday,i);refresh();},child:Container(padding:const EdgeInsets.symmetric(vertical:11),decoration:BoxDecoration(color:planDate(addCalendarDays(monday,i))==day?cs.primary:cs.surface,borderRadius:BorderRadius.circular(14)),child:Column(children:[Text(['M','T','W','T','F','S','S'][i],style:TextStyle(color:planDate(addCalendarDays(monday,i))==day?cs.onPrimary:cs.onSurface)),Text('${addCalendarDays(monday,i).day}',style:TextStyle(fontWeight:FontWeight.bold,color:planDate(addCalendarDays(monday,i))==day?cs.onPrimary:cs.onSurface))])))))]),
    const SizedBox(height:16),IvyField(DropdownButtonFormField<String>(isExpanded:true,value:c,decoration:const InputDecoration(labelText:'Currency'),items:[for(final item in d.currencies)DropdownMenuItem(value:item,child:Text(item))],onChanged:(v){currency=v;refresh();})),
    const SizedBox(height:12),Card(child:Padding(padding:const EdgeInsets.all(20),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text(d.limit==null?'Recorded spending':'Remaining after today’s plans',style:Theme.of(context).textTheme.titleSmall),
      Text('$c ${minorText(d.limit==null?spent:d.limit!-spent-pending)}',style:Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight:FontWeight.bold,color:d.limit!=null&&spent+pending>d.limit!?cs.error:cs.secondary)),
      if(d.limit!=null&&d.limit!>0)LinearProgressIndicator(value:(spent/d.limit!).clamp(0.0,1.0).toDouble()),
      ListTile(contentPadding:EdgeInsets.zero,title:const Text('Daily allowance'),trailing:TextButton(onPressed:()=>limit(d.limit),child:Text(d.limit==null?'Set limit':minorText(d.limit!)))),
      Text('Recorded: $c ${minorText(spent)}'),Text('Planned spending: $c ${minorText(pending)}'),Text('Expected receipts (not available): $c ${minorText(receive)}'),
    ]))),
    if(d.budget!=null)Card(child:ListTile(leading:const Icon(Icons.calendar_month),title:const Text('Monthly category budget'),subtitle:Text('${d.budget!.currency} ${moneyText(d.budget!.day(date).limit)} expected today · ${moneyText(d.budget!.day(date).afterPlans)} remaining after pending expenses${d.budget!.day(date).complete?'':' · missing exchange rates'}'),trailing:const Icon(Icons.chevron_right),onTap:()async{await Navigator.push(context,MaterialPageRoute(builder:(_)=>MonthlyBudgetPage(widget.engine.repo,initialScope:workspace,initialDate:date)));refresh();})),
    if(d.budget==null)TextButton.icon(onPressed:()async{await Navigator.push(context,MaterialPageRoute(builder:(_)=>MonthlyBudgetPage(widget.engine.repo,initialScope:workspace,initialDate:date)));refresh();},icon:const Icon(Icons.calendar_month),label:const Text('Set up monthly category budget')),
    const SizedBox(height:14),Text('Recorded expenses',style:Theme.of(context).textTheme.titleLarge),
    if(d.actual.isEmpty)const Padding(padding:EdgeInsets.symmetric(vertical:12),child:Text('No recorded expenses on this day.')),
    for(final e in d.actual)ListTile(selected:focusedId==e['id'].toString(),leading:const Icon(Icons.check_circle_outline),title:Text('${e['description']}'),subtitle:Text('${e['category']} · ${minorText(e['amount_minor'] as int)}'),trailing:IconButton(tooltip:d.links.contains(LifeHubSchedule.key(e,actual:true))?'Open LifeHub link':'Link to LifeHub',icon:Icon(d.links.contains(LifeHubSchedule.key(e,actual:true))?Icons.link:Icons.add_link),onPressed:busy?null:()=>link(e,actual:true))),
    const Divider(),Text('Due on this date',style:Theme.of(context).textTheme.titleLarge),
    if(due.isEmpty)const Text('No current occurrences due.'),
    for(final p in due)planCard(p,day.compareTo(today)<=0,d.links),
    if(overdue.isNotEmpty)...[const Divider(),Text('Earlier unresolved occurrences',style:Theme.of(context).textTheme.titleLarge),for(final p in overdue)planCard(p,(p['due_date'] as String).compareTo(today)<=0,d.links)],
    const Padding(padding:EdgeInsets.symmetric(vertical:8),child:Text('Only the next unresolved occurrence of each recurring plan is shown. Record or skip it to advance the series.'))
   ]);
  }));
 }
 Widget planCard(Map<String,Object?> p,bool canRecord,Set<String> links)=>Card(child:ListTile(selected:focusedId==p['id'].toString(),leading:Icon(links.contains(LifeHubSchedule.key(p))?Icons.link:p['direction']=='receive'?Icons.arrow_downward:Icons.schedule),title:Text('${p['name']}'),subtitle:Text("${p['due_date']} · ${p['wallet_name']??'Wallet unavailable'} · ${p['currency']} ${minorText(p['amount_minor'] as int)}${links.contains(LifeHubSchedule.key(p))?' · LifeHub linked':''}"),trailing:PopupMenuButton<String>(onSelected:(v){if(v=='edit'){edit(p);}else if(v=='lifehub'){link(p);}else{resolve(p,v=='record');}},itemBuilder:(_)=>[const PopupMenuItem(value:'edit',child:Text('Edit / reschedule')),PopupMenuItem(value:'lifehub',enabled:!busy,child:Text(links.contains(LifeHubSchedule.key(p))?'Open LifeHub link':'Link to LifeHub')),if(canRecord)...[PopupMenuItem(value:'record',enabled:!busy,child:const Text('Record now')),PopupMenuItem(value:'skip',enabled:!busy,child:const Text('Skip'))]])));
}
