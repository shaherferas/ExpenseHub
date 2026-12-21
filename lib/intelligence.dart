import 'dart:async';
import 'package:flutter/material.dart';
import 'auth.dart';
import 'store.dart';
import 'intelligence_engine.dart';
import 'local_model.dart';

class IntelligenceCenter extends StatelessWidget {
  final IntelligenceEngine engine;
  final String workspace;
  const IntelligenceCenter(this.engine, this.workspace, {super.key});
  @override Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Intelligence Center')),
    body: ListView(padding: const EdgeInsets.all(16), children: [
      Card(child: ListTile(leading: const Icon(Icons.auto_awesome), title: const Text('ExpenseHub Assistant'), subtitle: const Text('Ask about your recorded finances · Works offline'), trailing: const Icon(Icons.chevron_right), onTap: () => Navigator.push(context,MaterialPageRoute(builder: (_) => AssistantPage(engine,workspace))))),
      Card(child: ListTile(leading: const Icon(Icons.account_tree_outlined), title: const Text('Automations'), subtitle: const Text('Scheduled reminders and financial conditions'), trailing: const Icon(Icons.chevron_right), onTap: () => Navigator.push(context,MaterialPageRoute(builder: (_) => AutomationsPage(engine))))),
      Card(child: ListTile(leading: const Icon(Icons.notifications_outlined), title: const Text('Smart notifications'), subtitle: const Text('Budget alerts, wallet warnings and reminders'), trailing: FutureBuilder<int>(future: engine.unread(),builder: (_,s) => Text('${s.data ?? 0} new')), onTap: () => Navigator.push(context,MaterialPageRoute(builder: (_) => SmartInbox(engine))))),
      Card(child:ListTile(leading:const Icon(Icons.memory),title:const Text('Offline AI model'),subtitle:const Text('Import or remove a local GGUF model'),trailing:const Icon(Icons.chevron_right),onTap:()=>Navigator.push(context,MaterialPageRoute(builder:(_)=>const LocalModelSettings())))),
      const SizedBox(height: 12),
      const ListTile(leading: Icon(Icons.shield_outlined), title: Text('Local and private'), subtitle: Text('Automation actions create reminders only. Financial records are never changed by the assistant.')),
    ]),
  );
}

class SmartInbox extends StatefulWidget {
  final IntelligenceEngine engine;
  const SmartInbox(this.engine,{super.key});
  @override State<SmartInbox> createState() => _SmartInboxState();
}
class _SmartInboxState extends State<SmartInbox> {
  late Future<List<Map<String,Object?>>> rows;
  bool budget = true, device = false, settingsReady = false;
  String error = '';
  @override void initState() {super.initState(); rows=load(); unawaited(loadSettings()); unawaited(check());}
  Future<List<Map<String,Object?>>> load() => widget.engine.db.query('smart_notifications',where:'archived=0',orderBy:'created_at DESC, id DESC',limit:200);
  Future<void> loadSettings() async {
    try {
      final b=await widget.engine.preference('smart_budget_alerts')!='0';
      final d=await widget.engine.preference('smart_device_alerts')=='1';
      if(mounted)setState((){budget=b;device=d;settingsReady=true;});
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
  Future<void> setDevice(bool yes) async {
    final ok=!yes||await SmartDeviceAlerts.request();
    await widget.engine.setPreference('smart_device_alerts',yes&&ok?'1':'0');
    if(mounted)setState((){device=yes&&ok;error=yes&&!ok?'Android notifications are unavailable or permission was not granted. In-app alerts still work.':'';});
  }
  Future<void> mark(int? id,{bool archive=false}) async {
    await widget.engine.db.update('smart_notifications',{'read':1,if(archive)'archived':1},where:id==null?'archived=0':'id=?',whereArgs:id==null?null:[id]);
    if(mounted)setState(()=>rows=load());
  }
  @override Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Smart notifications'),actions:[IconButton(onPressed:check,icon:const Icon(Icons.refresh),tooltip:'Check now'),PopupMenuButton<String>(onSelected:(v)=>mark(null,archive:v=='clear'),itemBuilder:(_)=>const [PopupMenuItem(value:'read',child:Text('Mark all read')),PopupMenuItem(value:'clear',child:Text('Archive all'))])]),
    body: ListView(padding: const EdgeInsets.all(12),children:[
      Card(child:Column(children:[SwitchListTile(value:budget,onChanged:settingsReady?setBudget:null,title:const Text('Budget alerts'),subtitle:const Text('80% and full budget limit')),SwitchListTile(value:device,onChanged:settingsReady?setDevice:null,title:const Text('Device alerts'),subtitle:const Text('Privacy-safe Android notifications; details stay in the app'))])),
      const Padding(padding:EdgeInsets.all(8),child:Text('Rules are checked while ExpenseHub is open, after financial changes or when you unlock. Closed-app scheduling is not enabled yet.')),
      if(error.isNotEmpty)Padding(padding:const EdgeInsets.all(8),child:Text(error,style:TextStyle(color:Theme.of(context).colorScheme.error))),
      FutureBuilder<List<Map<String,Object?>>>(future:rows,builder:(_,s){
        if(s.hasError)return Text('Could not load notifications: ${s.error}');
        if(!s.hasData)return const Center(child:CircularProgressIndicator());
        if(s.data!.isEmpty)return const Padding(padding:EdgeInsets.all(24),child:Center(child:Text('No notifications yet.')));
        return Column(children:[for(final n in s.data!)Card(child:ListTile(leading:Icon(n['read']==0?Icons.notifications_active:Icons.notifications_none),title:Text(n['title'] as String,style:TextStyle(fontWeight:n['read']==0?FontWeight.bold:FontWeight.normal)),subtitle:Text('${n['body']}\n${DateTime.tryParse(n['created_at'] as String)?.toLocal().toString().substring(0,16)??''}'),onTap:()=>mark(n['id'] as int),trailing:IconButton(icon:const Icon(Icons.archive_outlined),tooltip:'Archive',onPressed:()=>mark(n['id'] as int,archive:true))))]);
      }),
    ]),
  );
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
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:Text(widget.row==null?'New automation':'Edit automation')),body:Form(key:form,child:ListView(padding:const EdgeInsets.all(20),children:[TextFormField(controller:name,onTapOutside:(_)=>FocusManager.instance.primaryFocus?.unfocus(),decoration:const InputDecoration(labelText:'Rule name'),maxLength:100,validator:(v)=>v==null||v.trim().isEmpty?'Enter a name':null),const SizedBox(height:12),const Text('WHEN'),DropdownButtonFormField<String>(value:kind,decoration:const InputDecoration(labelText:'Trigger'),items:[for(final e in _AutomationsPageState.labels.entries)DropdownMenuItem(value:e.key,child:Text(e.value))],onChanged:(v){if(v!=null)setState((){kind=v;target=null;day=1;threshold.text=kind=='budget_threshold'?'80':'50.00';});}),if(kind=='weekly'||kind=='monthly')DropdownButtonFormField<int>(key:ValueKey(kind),value:day,decoration:InputDecoration(labelText:kind=='weekly'?'Weekday':'Day of month'),items:[for(int i=1;i<=(kind=='weekly'?7:31);i++)DropdownMenuItem(value:i,child:Text(kind=='weekly'?['Monday','Tuesday','Wednesday','Thursday','Friday','Saturday','Sunday'][i-1]:'$i'))],onChanged:(v)=>setState(()=>day=v??1)),if(conditional)...[DropdownButtonFormField<int>(key:ValueKey('target:$kind'),value:targets.any((x)=>x['id']==target)?target:null,isExpanded:true,decoration:InputDecoration(labelText:kind=='wallet_low'?'Wallet':'Budget'),items:[for(final t in targets)DropdownMenuItem(value:t['id'] as int,child:Text('${t['name']} · ${t['currency']}'))],onChanged:(v)=>setState(()=>target=v),validator:(v)=>v==null?'Choose an existing item':null),TextFormField(controller:threshold,onTapOutside:(_)=>FocusManager.instance.primaryFocus?.unfocus(),decoration:InputDecoration(labelText:kind=='wallet_low'?'Minimum balance (wallet currency)':'Budget percentage'),keyboardType:const TextInputType.numberWithOptions(decimal:true),validator:(_)=>limit==null?'Enter a valid threshold':null)],const SizedBox(height:24),const Text('THEN'),const ListTile(contentPadding:EdgeInsets.zero,leading:Icon(Icons.notifications_outlined),title:Text('Create a notification')),if(!conditional)TextFormField(controller:body,onTapOutside:(_)=>FocusManager.instance.primaryFocus?.unfocus(),decoration:const InputDecoration(labelText:'Reminder text (optional)'),maxLength:500,maxLines:3),const SizedBox(height:24),FilledButton(onPressed:save,child:const Text('Save rule'))])));
}

class AssistantPage extends StatefulWidget {
  final IntelligenceEngine engine;
  final String workspace;
  const AssistantPage(this.engine,this.workspace,{super.key});
  @override State<AssistantPage> createState()=>_AssistantPageState();
}
class _AssistantPageState extends State<AssistantPage>{
  final controller=TextEditingController();final scroll=ScrollController();
  final messages=<({bool user,String text})>[];
  late String workspace;bool busy=false,modelAvailable=false,useModel=true;final modelRouter=ModelIntentRouter();
  @override void initState(){super.initState();workspace=widget.workspace;auth.addListener(authChanged);unawaited(LocalModel.available().then((v){if(mounted)setState(()=>modelAvailable=v);}).catchError((Object _){}));}
  void authChanged(){if(auth.locked||!auth.signedIn)unawaited(modelRouter.cancel());if(!auth.signedIn){if(mounted)setState(()=>messages.clear());}}
  @override void dispose(){auth.removeListener(authChanged);unawaited(modelRouter.cancel());controller.dispose();scroll.dispose();super.dispose();}
  Future<void> ask([String? suggestion])async{
    if(busy||!auth.signedIn||auth.locked)return;
    final q=(suggestion??controller.text).trim();if(q.isEmpty)return;
    FocusManager.instance.primaryFocus?.unfocus();controller.clear();
    setState((){busy=true;messages.add((user:true,text:q));});
    try{String? intent;String? note;if(modelAvailable&&useModel){try{intent=await modelRouter.classify(q);}catch(e){note='Local model unavailable; quick assistant used.';}}if(!mounted||!auth.signedIn||auth.locked)return;intent??=widget.engine.localIntent(q)??'help';final answer=await widget.engine.reply(intent,workspace,arabic:RegExp(r'[\u0600-\u06FF]').hasMatch(q));if(mounted&&auth.signedIn&&!auth.locked)setState(()=>messages.add((user:false,text:note==null?answer:'$note\n$answer')));}
    catch(e){if(mounted)setState(()=>messages.add((user:false,text:'Unable to read local data: $e')));}
    finally{if(mounted){setState(()=>busy=false);WidgetsBinding.instance.addPostFrameCallback((_) {if(scroll.hasClients)scroll.animateTo(scroll.position.maxScrollExtent,duration:const Duration(milliseconds:200),curve:Curves.easeOut);});}}
  }
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('ExpenseHub Assistant'),actions:[IconButton(onPressed:busy?null:()=>setState(()=>messages.clear()),icon:const Icon(Icons.delete_sweep_outlined),tooltip:'Clear conversation')]),body:SafeArea(child:Column(children:[ListTile(leading:const Icon(Icons.offline_bolt_outlined),title:Text(modelAvailable&&useModel?'Local model assistant':'Offline quick assistant'),subtitle:Text(modelAvailable&&useModel?'Local GGUF interprets commands; all calculations stay in ExpenseHub.':'Reads your records using predefined commands. No model needed.'),trailing:modelAvailable?Switch(value:useModel,onChanged:busy?null:(v)=>setState(()=>useModel=v)):null),Padding(padding:const EdgeInsets.symmetric(horizontal:12),child:SegmentedButton<String>(segments:const [ButtonSegment(value:'work',label:Text('Work')),ButtonSegment(value:'personal',label:Text('Personal'))],selected:{workspace},onSelectionChanged:busy?null:(v)=>setState((){workspace=v.first;messages.clear();}))),Expanded(child:ListView(controller:scroll,padding:const EdgeInsets.all(12),children:[if(messages.isEmpty)Wrap(spacing:8,runSpacing:4,children:[for(final q in ['This month','Last month','Wallet balances','Active budgets','Savings','Spending by category','مصروفات الشهر'])ActionChip(label:Text(q),onPressed:()=>ask(q))]),for(final m in messages)Align(alignment:m.user?Alignment.centerRight:Alignment.centerLeft,child:Card(color:m.user?Theme.of(context).colorScheme.primaryContainer:null,child:Padding(padding:const EdgeInsets.all(12),child:SelectableText(m.text)))),if(busy)const Padding(padding:EdgeInsets.all(12),child:LinearProgressIndicator())])),Padding(padding:const EdgeInsets.all(12),child:Row(children:[Expanded(child:TextField(controller:controller,enabled:!busy,maxLength:500,onTapOutside:(_)=>FocusManager.instance.primaryFocus?.unfocus(),textInputAction:TextInputAction.send,onSubmitted:(_)=>ask(),decoration:const InputDecoration(hintText:'Ask about recorded expenses…',counterText:''))),IconButton.filled(onPressed:busy?null:()=>ask(),icon:const Icon(Icons.send))]))])));
}
