import 'monthly_budget_page.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'ivy_theme.dart';
import 'auth.dart';
import 'intelligence_engine.dart';
import 'local_model.dart';
import 'planner.dart';
import 'assistant.dart';
import 'wallet_dashboard.dart';
import 'advanced.dart';

class IntelligenceCenter extends StatelessWidget {
  final IntelligenceEngine engine;
  final String workspace;
  const IntelligenceCenter(this.engine, this.workspace, {super.key});
  @override Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Intelligence Center')),
    body: ListView(padding: const EdgeInsets.all(16), children: [
      Card(child: ListTile(leading: const Icon(Icons.auto_awesome), title: const Text('ExpenseHub Assistant'), subtitle: const Text('Ask about your recorded finances · Works offline'), trailing: const Icon(Icons.chevron_right), onTap: () => Navigator.push(context,MaterialPageRoute(builder: (_) => AssistantPage(engine,workspace))))),
      Card(child:ListTile(leading:const Icon(Icons.calendar_month),title:const Text('Upcoming & recurring'),subtitle:const Text('Planned payments and receipts'),trailing:const Icon(Icons.chevron_right),onTap:()=>Navigator.push(context,MaterialPageRoute(builder:(_)=>PlannerPage(engine,workspace))))),
      Card(child:ListTile(leading:const Icon(Icons.account_balance_wallet_outlined),title:const Text('Pocket money'),subtitle:const Text('Wallets with low-balance reminders'),trailing:const Icon(Icons.chevron_right),onTap:()=>Navigator.push(context,MaterialPageRoute(builder:(_)=>PocketMoneyPage(engine))))),
      Card(child: ListTile(leading: const Icon(Icons.account_tree_outlined), title: const Text('Automations'), subtitle: const Text('Scheduled reminders and financial conditions'), trailing: const Icon(Icons.chevron_right), onTap: () => Navigator.push(context,MaterialPageRoute(builder: (_) => AutomationsPage(engine))))),
      Card(child: ListTile(leading: const Icon(Icons.notifications_outlined), title: const Text('Smart notifications'), subtitle: const Text('Budget alerts, wallet warnings and reminders'), trailing: FutureBuilder<int>(future: engine.unread(),builder: (_,s) => Text('${s.data ?? 0} new')), onTap: () => Navigator.push(context,MaterialPageRoute(builder: (_) => SmartInbox(engine))))),
      Card(child:ListTile(leading:const Icon(Icons.memory),title:const Text('Offline AI model'),subtitle:const Text('Import or remove a local GGUF model'),trailing:const Icon(Icons.chevron_right),onTap:()=>Navigator.push(context,MaterialPageRoute(builder:(_)=>const LocalModelSettings())))),
      const SizedBox(height: 12),
      const ListTile(leading: Icon(Icons.shield_outlined), title: Text('Local and private'), subtitle: Text('Automation actions create reminders only. The assistant proposes actions; financial changes require user confirmation.')),
    ]),
  );
}

class SmartInbox extends StatefulWidget {
  final IntelligenceEngine engine;
  final String? initialKey;
  const SmartInbox(this.engine,{super.key,this.initialKey});
  @override State<SmartInbox> createState() => _SmartInboxState();
}
class _SmartInboxState extends State<SmartInbox> {
  late Future<List<Map<String,Object?>>> rows;
  bool budget = true, device = false, planner=true,pocket=true,cashflow=true,settingsReady = false;
  String error = '';
  @override void initState() {super.initState(); rows=load(); unawaited(loadSettings()); unawaited(check());if(widget.initialKey!=null)WidgetsBinding.instance.addPostFrameCallback((_)=>openInitial());}
  Future<List<Map<String,Object?>>> load() => widget.engine.db.query('smart_notifications',where:'archived=0',orderBy:'created_at DESC, id DESC',limit:200);
  Future<void> openInitial()async{
    final key=widget.initialKey;if(key==null||key=='inbox')return;
    try{await widget.engine.check();}catch(_){}
    if(!mounted||auth.locked||!auth.signedIn)return;
    final found=await widget.engine.db.query('smart_notifications',where:'event_key=?',whereArgs:[key]);
    if(!mounted)return;
    if(found.isNotEmpty){await openAlert(found.first);}
    else{await openAlert({'event_key':key,'title':'Scheduled reminder','body':'This reminder may have changed since it was scheduled. Review the current record.','created_at':DateTime.now().toIso8601String()});}
  }
  Future<void> openAlert(Map<String,Object?> n)async{
    if(!mounted||auth.locked||!auth.signedIn)return;
    await Navigator.push(context,MaterialPageRoute(builder:(_)=>AlertDetails(widget.engine,n)));
    final id=n['id'];if(id is int&&mounted&&auth.signedIn&&!auth.locked)await mark(id);
  }
  Future<void> loadSettings() async {
    try {
      final b=await widget.engine.preference('smart_budget_alerts')!='0';
      final d=await widget.engine.preference('smart_device_alerts')=='1';
      final p=await widget.engine.preference('smart_planner_alerts')!='0',m=await widget.engine.preference('smart_pocket_alerts')!='0',f=await widget.engine.preference('smart_cashflow_alerts')!='0';
      if(mounted)setState((){budget=b;device=d;planner=p;pocket=m;cashflow=f;settingsReady=true;});
    } catch (e) {if(mounted)setState(()=>error='$e');}
  }
  Future<void> check() async {
    try {if(auth.signedIn&&!auth.locked)await widget.engine.check(); if(mounted)setState(()=>rows=load());}
    catch(e){if(mounted)setState(()=>error='Could not check rules: $e');}
  }
  Future<void> setBudget(bool yes) async {
    await widget.engine.setPreference('smart_budget_alerts',yes?'1':'0');
    if(mounted)setState(()=>budget=yes);
    if(yes)await check();
  }
  Future<void> setExtra(String key,bool yes)async{await widget.engine.setPreference(key,yes?'1':'0');if(mounted)setState((){if(key=='smart_planner_alerts')planner=yes;if(key=='smart_pocket_alerts')pocket=yes;if(key=='smart_cashflow_alerts')cashflow=yes;});if(key=='smart_planner_alerts'&&!yes){await SmartDeviceAlerts.schedule({});}else if(yes){await check();}}
  Future<void> setDevice(bool yes) async {
    final ok=!yes||await SmartDeviceAlerts.request();
    await widget.engine.setPreference('smart_device_alerts',yes&&ok?'1':'0');
    if(mounted)setState((){device=yes&&ok;error=yes&&!ok?'Android notifications are unavailable or permission was not granted. In-app alerts still work.':'';});
    if(!yes||!ok){await SmartDeviceAlerts.schedule({});}else{await check();}
  }
  Future<void> mark(int? id,{bool archive=false}) async {
    await widget.engine.db.update('smart_notifications',{'read':1,if(archive)'archived':1},where:id==null?'archived=0':'id=?',whereArgs:id==null?null:[id]);
    if(mounted)setState(()=>rows=load());
  }
  @override Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Smart notifications'),actions:[IconButton(onPressed:check,icon:const Icon(Icons.refresh),tooltip:'Check now'),PopupMenuButton<String>(onSelected:(v)=>mark(null,archive:v=='clear'),itemBuilder:(_)=>const [PopupMenuItem(value:'read',child:Text('Mark all read')),PopupMenuItem(value:'clear',child:Text('Archive all'))])]),
    body: ListView(padding: const EdgeInsets.all(12),children:[
      Card(child:ExpansionTile(title:const Text('Notification preferences'),leading:const Icon(Icons.settings_outlined),children:[SwitchListTile(value:budget,onChanged:settingsReady?setBudget:null,title:const Text('Budget alerts'),subtitle:const Text('Traditional and monthly category limits: daily, weekly and monthly')),SwitchListTile(value:planner,onChanged:settingsReady?(v)=>setExtra('smart_planner_alerts',v):null,title:const Text('Upcoming, due and overdue items')),SwitchListTile(value:pocket,onChanged:settingsReady?(v)=>setExtra('smart_pocket_alerts',v):null,title:const Text('Pocket money low balance')),SwitchListTile(value:cashflow,onChanged:settingsReady?(v)=>setExtra('smart_cashflow_alerts',v):null,title:const Text('Upcoming payment shortfalls')),SwitchListTile(value:device,onChanged:settingsReady?setDevice:null,title:const Text('Device alerts'),subtitle:const Text('Privacy-safe Android notifications; details stay in the app'))])),
      const Padding(padding:EdgeInsets.all(8),child:Text('Upcoming money reminders also use Android alarms at about 9 AM when device alerts are enabled. Android can delay alarms. Balance and budget checks run while the app is open or when unlocked.')),
      if(error.isNotEmpty)Padding(padding:const EdgeInsets.all(8),child:Text(error,style:TextStyle(color:Theme.of(context).colorScheme.error))),
      FutureBuilder<List<Map<String,Object?>>>(future:rows,builder:(_,s){
        if(s.hasError)return Text('Could not load notifications: ${s.error}');
        if(!s.hasData)return const Center(child:CircularProgressIndicator());
        if(s.data!.isEmpty)return const Padding(padding:EdgeInsets.all(24),child:Center(child:Text('No notifications yet.')));
        return Column(children:[for(final n in s.data!)Card(child:ListTile(leading:Icon(n['read']==0?Icons.notifications_active:Icons.notifications_none),title:Text(n['title'] as String,style:TextStyle(fontWeight:n['read']==0?FontWeight.bold:FontWeight.normal)),subtitle:Text('${n['body']}\n${DateTime.tryParse(n['created_at'] as String)?.toLocal().toString().substring(0,16)??''}'),onTap:()=>openAlert(n),trailing:IconButton(icon:const Icon(Icons.archive_outlined),tooltip:'Archive',onPressed:()=>mark(n['id'] as int,archive:true))))]);
      }),
    ]),
  );
}

class AlertDetails extends StatelessWidget{
 final IntelligenceEngine engine;final Map<String,Object?> alert;
 const AlertDetails(this.engine,this.alert,{super.key});
 Future<({String kind,int id,Map<String,Object?> row})?> target()async{
   final parts=(alert['event_key'] as String).split(':');
   if(parts.length<2)return null;
   var id=int.tryParse(parts[1]);if(id==null)return null;
   String kind;
   switch(parts[0]){
     case 'plan':kind='planned_transactions';break;
     case 'budget':kind='budgets';break;
     case 'monthly-budget':kind='monthly_plans';break;
     case 'pocket':case 'cashflow':kind='wallets';break;
     case 'rule':
       final rules=await engine.db.query('automation_rules',where:'id=?',whereArgs:[id]);if(rules.isEmpty)return null;
       if(rules.first['kind']=='wallet_low'&&rules.first['target_id'] is int){kind='wallets';id=rules.first['target_id'] as int;}
       else if(rules.first['kind']=='budget_threshold'&&parts.length>2&&int.tryParse(parts[2])!=null){kind='budgets';id=int.parse(parts[2]);}
       else{kind='automation_rules';}break;
     default:return null;
   }
   final rows=await engine.db.query(kind,where:'id=?',whereArgs:[id]);
   if(rows.isEmpty)return null;
   final row=rows.first;
   // An old recurrence must not offer recording the new occurrence as if it were the old one.
   if(kind=='planned_transactions'&&(parts.length<3||row['due_date']!=parts[2]||row['enabled']!=1))return null;
   return (kind:kind,id:id,row:row);
 }
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Notification')),body:ListView(padding:const EdgeInsets.all(24),children:[
   Icon(Icons.notifications_active_outlined,size:44,color:Theme.of(context).colorScheme.primary),const SizedBox(height:18),
   Text('${alert['title']}',style:Theme.of(context).textTheme.headlineSmall),const SizedBox(height:12),Text('${alert['body']}',style:Theme.of(context).textTheme.bodyLarge),const SizedBox(height:12),Text('${alert['created_at']}',style:Theme.of(context).textTheme.bodySmall),const SizedBox(height:24),
   FutureBuilder(future:target(),builder:(c,s){
     if(s.hasError)return const Text('Related record could not be loaded.');if(s.connectionState!=ConnectionState.done)return const LinearProgressIndicator();
     final t=s.data;if(t==null)return const Text('This reminder has no active related record. It may have been completed, changed or deleted.');
     final label=switch(t.kind){'wallets'=>'Open wallet','budgets'=>'Open budget','monthly_plans'=>'Open monthly budget','planned_transactions'=>'Open scheduled payment',_=>'Open automation'};
     return FilledButton.icon(onPressed:(){if(!auth.signedIn||auth.locked)return;Navigator.push(context,MaterialPageRoute(builder:(_)=>switch(t.kind){'wallets'=>WalletDetail(engine.repo,t.id),'budgets'=>FinancePage(engine.repo,'budgets',targetId:t.id),'monthly_plans'=>MonthlyBudgetPage(engine.repo,initialScope:t.row['workspace'] as String,initialDate:DateTime.parse('${t.row['month']}-01'),focusCategory:int.tryParse((alert['event_key'] as String).split(':').length>2?(alert['event_key'] as String).split(':')[2]:'')),'planned_transactions'=>PlannerPage(engine,t.row['workspace'] as String,initialPlanId:t.id),_=>AutomationsPage(engine)}));},icon:const Icon(Icons.open_in_new),label:Text(label));
   })
 ]));
}

class AutomationsPage extends StatefulWidget {
  final IntelligenceEngine engine;
  const AutomationsPage(this.engine,{super.key});
  @override State<AutomationsPage> createState()=>_AutomationsPageState();
}
class _AutomationsPageState extends State<AutomationsPage>{
  static const labels={'daily':'Daily reminder','weekly':'Weekly reminder','monthly':'Monthly reminder','wallet_low':'Wallet below limit','budget_threshold':'Budget reaches percentage'};
  late Future<List<Map<String,Object?>>> rules;
  bool busy=false;
  @override void initState(){super.initState();rules=load();}
  Future<List<Map<String,Object?>>> load()=>widget.engine.db.query('automation_rules',orderBy:'name');
  void refresh(){if(mounted)setState(()=>rules=load());}
  void message(String text){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(text)));}
  Future<void> run(Future<void> Function() task) async {
    if(busy||!auth.signedIn||auth.locked)return;
    setState(()=>busy=true);
    try {await task();await widget.engine.check();refresh();}
    catch(e){message('Rule operation failed: $e');}
    finally{if(mounted)setState(()=>busy=false);}
  }
  Future<void> edit([Map<String,Object?>? row]) async {
    final wallets=await widget.engine.db.query('wallets',orderBy:'name'), budgets=await widget.engine.db.query('budgets',orderBy:'name');
    if(!mounted)return;
    final result=await Navigator.push<Map<String,Object?>>(context,MaterialPageRoute(builder:(_)=>RuleEditor(row,wallets,budgets)));
    if(result==null||!mounted)return;
    await run(()async{
      if(row==null){await widget.engine.db.insert('automation_rules',result);}
      else{await widget.engine.db.update('automation_rules',result,where:'id=?',whereArgs:[row['id']]);}
    });
  }
  Future<void> remove(Map<String,Object?> row)async{
    final yes=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(title:const Text('Delete automation?'),content:Text('Remove ${row['name']}? Existing notification history is kept.'),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Delete'))]));
    if(yes==true&&mounted)await run(()async{await widget.engine.db.delete('automation_rules',where:'id=?',whereArgs:[row['id']]);});
  }
  String describe(Map<String,Object?> r){final kind=r['kind'] as String;return '${labels[kind]??kind}${kind=='monthly'?' · day ${r['day']}':kind=='weekly'?' · ${['Mon','Tue','Wed','Thu','Fri','Sat','Sun'][((r['day'] as int)-1).clamp(0,6).toInt()]}':kind=='budget_threshold'?' · ${r['threshold']}%':kind=='wallet_low'?' · ${smartMoney(r['threshold'] as int)}':''}\nAction: create notification';}
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Automations'),actions:[IconButton(onPressed:busy?null:()=>run(()async{}),icon:const Icon(Icons.play_arrow),tooltip:'Evaluate rules')]),floatingActionButton:FloatingActionButton.extended(onPressed:busy?null:()=>edit(),icon:const Icon(Icons.add),label:const Text('New rule')),body:FutureBuilder<List<Map<String,Object?>>>(future:rules,builder:(_,s){if(s.hasError)return Center(child:Text('${s.error}'));if(!s.hasData)return const Center(child:CircularProgressIndicator());return ListView(padding:const EdgeInsets.fromLTRB(12,12,12,100),children:[const Text('Create rules that produce local reminders. No automatic money movement.'),if(busy)const LinearProgressIndicator(),if(s.data!.isEmpty)const Padding(padding:EdgeInsets.all(24),child:Text('No rules yet. Add an automation to get started.')),for(final r in s.data!)Card(child:Column(children:[SwitchListTile(value:r['enabled']==1,onChanged:busy?null:(yes)=>run(()async{await widget.engine.db.update('automation_rules',{'enabled':yes?1:0},where:'id=?',whereArgs:[r['id']]);}),title:Text(r['name'] as String),subtitle:Text(describe(r))),ButtonBar(children:[TextButton.icon(onPressed:busy?null:()=>edit(r),icon:const Icon(Icons.edit_outlined),label:const Text('Edit')),TextButton.icon(onPressed:busy?null:()=>remove(r),icon:const Icon(Icons.delete_outline),label:const Text('Delete'))])]))]);}));
}

class RuleEditor extends StatefulWidget {
  final Map<String,Object?>? row;
  final List<Map<String,Object?>> wallets,budgets;
  const RuleEditor(this.row,this.wallets,this.budgets,{super.key});
  @override State<RuleEditor> createState()=>_RuleEditorState();
}
class _RuleEditorState extends State<RuleEditor>{
  final form=GlobalKey<FormState>();
  late final TextEditingController name,threshold,body;
  late String kind;late int day;int? target;
  @override void initState(){super.initState();final r=widget.row;kind=r?['kind'] as String? ?? 'monthly';day=r?['day'] as int? ?? 1;target=r?['target_id'] as int?;name=TextEditingController(text:r?['name'] as String?);body=TextEditingController(text:r?['message'] as String?);threshold=TextEditingController(text:r==null?'80':kind=='wallet_low'?smartMoney(r['threshold'] as int):'${r['threshold']}');}
  @override void dispose(){name.dispose();threshold.dispose();body.dispose();super.dispose();}
  int? get limit {
    final value=threshold.text.trim();
    if(kind=='budget_threshold'){final n=int.tryParse(value);return n!=null&&n>=1&&n<=1000?n:null;}
    if(kind=='wallet_low'){final m=RegExp(r'^([0-9]{1,10})(?:\.([0-9]{1,2}))?$').firstMatch(value);if(m==null)return null;return int.parse(m[1]!)*100+int.parse((m[2]??'').padRight(2,'0'));}
    return 0;
  }
  bool get conditional=>kind=='wallet_low'||kind=='budget_threshold';
  List<Map<String,Object?>> get targets=>kind=='wallet_low'?widget.wallets:widget.budgets;
  void save(){FocusManager.instance.primaryFocus?.unfocus();if(!form.currentState!.validate())return;Navigator.pop(context,<String,Object?>{'name':name.text.trim(),'kind':kind,'target_id':conditional?target:null,'threshold':limit??0,'day':day,'message':body.text.trim(),'enabled':widget.row?['enabled']??1});}
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:Text(widget.row==null?'New automation':'Edit automation')),body:Form(key:form,child:ListView(padding:const EdgeInsets.all(20),children:[IvyField(TextFormField(controller:name,onTapOutside:(_)=>FocusManager.instance.primaryFocus?.unfocus(),decoration:const InputDecoration(labelText:'Rule name'),maxLength:100,validator:(v)=>v==null||v.trim().isEmpty?'Enter a name':null)),const SizedBox(height:12),const Text('WHEN'),IvyField(DropdownButtonFormField<String>(isExpanded:true,value:kind,decoration:const InputDecoration(labelText:'Trigger'),items:[for(final e in _AutomationsPageState.labels.entries)DropdownMenuItem(value:e.key,child:Text(e.value))],onChanged:(v){if(v!=null)setState((){kind=v;target=null;day=1;threshold.text=kind=='budget_threshold'?'80':'50.00';});})),if(kind=='weekly'||kind=='monthly')IvyField(DropdownButtonFormField<int>(isExpanded:true,key:ValueKey(kind),value:day,decoration:InputDecoration(labelText:kind=='weekly'?'Weekday':'Day of month'),items:[for(int i=1;i<=(kind=='weekly'?7:31);i++)DropdownMenuItem(value:i,child:Text(kind=='weekly'?['Monday','Tuesday','Wednesday','Thursday','Friday','Saturday','Sunday'][i-1]:'$i'))],onChanged:(v)=>setState(()=>day=v??1))),if(conditional)...[IvyField(DropdownButtonFormField<int>(key:ValueKey('target:$kind'),value:targets.any((x)=>x['id']==target)?target:null,isExpanded:true,decoration:InputDecoration(labelText:kind=='wallet_low'?'Wallet':'Budget'),items:[for(final t in targets)DropdownMenuItem(value:t['id'] as int,child:Text('${t['name']} · ${t['currency']}'))],onChanged:(v)=>setState(()=>target=v),validator:(v)=>v==null?'Choose an existing item':null)),IvyField(TextFormField(controller:threshold,onTapOutside:(_)=>FocusManager.instance.primaryFocus?.unfocus(),decoration:InputDecoration(labelText:kind=='wallet_low'?'Minimum balance (wallet currency)':'Budget percentage'),keyboardType:const TextInputType.numberWithOptions(decimal:true),validator:(_)=>limit==null?'Enter a valid threshold':null))],const SizedBox(height:24),const Text('THEN'),const ListTile(contentPadding:EdgeInsets.zero,leading:Icon(Icons.notifications_outlined),title:Text('Create a notification')),if(!conditional)IvyField(TextFormField(controller:body,onTapOutside:(_)=>FocusManager.instance.primaryFocus?.unfocus(),decoration:const InputDecoration(labelText:'Reminder text (optional)'),maxLength:500,maxLines:3)),const SizedBox(height:24),FilledButton(onPressed:save,child:const Text('Save rule'))])));
}
