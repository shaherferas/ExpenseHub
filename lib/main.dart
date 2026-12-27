import 'assistant_context.dart';
import 'assistant_snapshot.dart';
import 'package:flutter/material.dart';
import 'dart:io';
import 'dart:async';
import 'intelligence.dart';
import 'intelligence_engine.dart';
import 'planner.dart';
import 'dart:convert';
import 'package:image_picker/image_picker.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'store.dart';
import 'project_catalog.dart';
import 'people_sync.dart';
import 'management.dart';
import 'auth.dart';
import 'advanced.dart';
import 'transfers.dart';
import 'ivy_theme.dart';
import 'wallet_dashboard.dart';
import 'expense_filters.dart';
import 'daily_planner.dart';
import 'wallet_adjustments.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try { final repo = await SqliteRepository.open(); await auth.init(); runApp(ExpenseApp(repo)); }
  catch(e) { runApp(MaterialApp(home:Scaffold(body:Center(child:Text('Database initialization failed: $e'))))); }
}
class ExpenseApp extends StatefulWidget {
 final ExpenseRepository repo;
 const ExpenseApp(this.repo,{super.key});
 @override State<ExpenseApp> createState()=>_ExpenseAppState();
}
class _ExpenseAppState extends State<ExpenseApp>{
 String appearance='dark';
 @override void initState(){super.initState();load();}
 Future<void> load()async{final repo=widget.repo;if(repo is SqliteRepository){final rows=await repo.db.query('preferences',where:"key='appearance'");if(mounted&&rows.isNotEmpty)setState(()=>appearance=rows.first['value'] as String);}}
 Future<void> change(String value)async{setState(()=>appearance=value);final repo=widget.repo;if(repo is SqliteRepository){await repo.db.rawInsert("INSERT OR REPLACE INTO preferences(key,value) VALUES('appearance',?)",[value]);}}
 @override Widget build(BuildContext context)=>MaterialApp(title:'ExpenseHub',debugShowCheckedModeBanner:false,theme:ivyTheme(Brightness.light),darkTheme:ivyTheme(Brightness.dark,amoled:appearance=='amoled'),themeMode:appearance=='system'?ThemeMode.system:appearance=='light'?ThemeMode.light:ThemeMode.dark,builder:(context,child)=>AuthGate(child:child!),home:Home(widget.repo,appearance:appearance,onAppearance:change));
}
String money(int minor)=> (minor/100).toStringAsFixed(2);
class Home extends StatefulWidget {
  final ExpenseRepository repo;
  final String appearance;final Future<void> Function(String)? onAppearance;
  const Home(this.repo,{super.key,this.appearance='dark',this.onAppearance});
  @override State<Home> createState()=>_HomeState();
}
class _HomeState extends State<Home> with WidgetsBindingObserver {
  String workspace='work'; int tab=0; String search=''; ExpenseFilter filter=const ExpenseFilter(); bool hideBalance=false; DateTime month=DateTime(DateTime.now().year,DateTime.now().month);
  late Future<List<Map<String,Object?>>> expenseRows;
  Future<List<Map<String,Object?>>> loadExpenses(){final repo=widget.repo;return repo is SqliteRepository?joinedExpenses(repo,workspace:workspace=='all'?null:workspace):repo.list(workspace=='all'?'work':workspace);}
  IntelligenceEngine? intelligence; Timer? smartTimer, projectTimer;
  int unreadAlerts=0; bool foreground=true; bool alertNavigationBusy=false;String? pendingAlertKey;
  @override void initState(){super.initState();expenseRows=loadExpenses();if(widget.repo is SqliteRepository){intelligence=IntelligenceEngine(widget.repo as SqliteRepository);WidgetsBinding.instance.addObserver(this);auth.addListener(checkIntelligence);auth.addListener(syncProjects);projectTimer=Timer.periodic(const Duration(seconds:30),(_)=>syncProjects());smartTimer=Timer.periodic(const Duration(minutes:3),(_)=>checkIntelligence());WidgetsBinding.instance.addPostFrameCallback((_){checkIntelligence();syncProjects();openPendingAlert();});auth.addListener(openPendingAlert);SmartDeviceAlerts.onTap=openPendingAlert;}}
  @override void dispose(){smartTimer?.cancel();projectTimer?.cancel();auth.removeListener(syncProjects);auth.removeListener(checkIntelligence);auth.removeListener(openPendingAlert);SmartDeviceAlerts.onTap=null;WidgetsBinding.instance.removeObserver(this);super.dispose();}
  @override void didChangeAppLifecycleState(AppLifecycleState state){foreground=state==AppLifecycleState.resumed;if(foreground){checkIntelligence();syncProjects();openPendingAlert();}}
  void openPendingAlert(){final engine=intelligence;if(engine==null||!mounted||!foreground||!auth.signedIn||auth.locked||alertNavigationBusy)return;
    unawaited(()async{alertNavigationBusy=true;try{
      pendingAlertKey=await SmartDeviceAlerts.takeAlert()??pendingAlertKey;final key=pendingAlertKey;if(key==null||!mounted||auth.locked||!auth.signedIn)return;
      await engine.check();
      if(!mounted||auth.locked||!auth.signedIn)return;
      pendingAlertKey=null;await Navigator.push(context,MaterialPageRoute(builder:(_)=>SmartInbox(engine,initialKey:key)));
      if(mounted)refresh();
    }catch(e){debugPrint('Alert routing: $e');}finally{alertNavigationBusy=false;}}());
  }
  bool projectNavigationBusy=false;
  void syncProjects(){if(!foreground||!auth.signedIn||auth.locked||widget.repo is! SqliteRepository||projectNavigationBusy)return;
    unawaited(()async{
      projectNavigationBusy=true;
      try{
        final repo=widget.repo as SqliteRepository;
        try{await ProjectCatalog.sync(repo);}catch(_){}
        try{await syncExpensePeople(repo);}catch(_){}
        await refreshAssistantContext(()=>expenseAssistantSnapshot(repo));
        if(!mounted||!foreground||!auth.signedIn||auth.locked||ModalRoute.of(context)?.isCurrent!=true)return;
        final id=await ProjectCatalog.takeProject();
        if(id==null||!mounted||auth.locked||!auth.signedIn)return;
        final rows=await repo.db.query('projects',where:'lifehub_id=?',whereArgs:[id],limit:1);
        if(!mounted||auth.locked||!auth.signedIn)return;
        if(rows.isNotEmpty)await Navigator.push(context,MaterialPageRoute(builder:(_)=>Management(repo,initialSection:'projects',initialProjectId:id)));
        else ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Project not synced yet. Check LifeHub sharing permission.')));
      }catch(_){}finally{projectNavigationBusy=false;}
    }());}
  void checkIntelligence(){final engine=intelligence;if(engine==null||!foreground||!auth.signedIn||auth.locked)return;unawaited(()async{try{await engine.check();final count=await engine.unread();if(mounted&&count!=unreadAlerts)setState(()=>unreadAlerts=count);}catch(e){debugPrint('Intelligence check failed: $e');}}());}
  Future<void> openIntelligence({bool inbox=false})async{final engine=intelligence;if(engine==null)return;final scope=inbox?workspace:await chooseWorkspace();if(scope==null||!mounted)return;FocusManager.instance.primaryFocus?.unfocus();await Navigator.push(context,MaterialPageRoute(builder:(_)=>inbox?SmartInbox(engine):IntelligenceCenter(engine,scope)));if(mounted)refresh();}
  Future<String?> chooseWorkspace() async {if(workspace!='all')return workspace;return showModalBottomSheet<String>(context:context,builder:(c)=>SafeArea(child:Column(mainAxisSize:MainAxisSize.min,children:[const ListTile(title:Text('Choose workspace')),ListTile(leading:const Icon(Icons.person_outline),title:const Text('Personal'),onTap:()=>Navigator.pop(c,'personal')),ListTile(leading:const Icon(Icons.work_outline),title:const Text('Work'),onTap:()=>Navigator.pop(c,'work'))])));}
  Future<void> openPlanner({bool pocket=false,bool daily=false})async{final e=intelligence;if(e==null)return;final scope=daily||pocket?workspace:await chooseWorkspace();if(scope==null||!mounted)return;await Navigator.push(context,MaterialPageRoute(builder:(_)=>pocket?PocketMoneyPage(e):daily?DailyPlanner(e,scope):PlannerPage(e,scope)));if(mounted)refresh();}
  void refresh(){if(mounted)setState(()=>expenseRows=loadExpenses());checkIntelligence();if(foreground&&auth.signedIn&&!auth.locked&&widget.repo is SqliteRepository)unawaited(refreshAssistantContext(()=>expenseAssistantSnapshot(widget.repo as SqliteRepository)));}
  Future<void> createMenu() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final action=await showModalBottomSheet<String>(context:context,builder:(ctx)=>SafeArea(child:Padding(padding:const EdgeInsets.fromLTRB(20,0,20,24),child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text('Add transaction',style:Theme.of(ctx).textTheme.titleLarge),const SizedBox(height:12),
      for(final item in <(String,IconData,String)>[('expense',Icons.arrow_upward,'Expense'),('wallets',Icons.arrow_downward,'Wallet credit / money received'),('transfers',Icons.swap_horiz,'Transfer'),('scan',Icons.document_scanner_outlined,'Scan receipt (OCR)'),('planner',Icons.calendar_month,'Plan payment'),('savings',Icons.savings_outlined,'Record saving')])
        ListTile(leading:CircleAvatar(child:Icon(item.$2)),title:Text(item.$3),trailing:const Icon(Icons.chevron_right),onTap:()=>Navigator.pop(ctx,item.$1))
    ]))));
    if(!mounted||action==null)return;
    if(action=='scan'){await edit(null,true);}else if(action=='expense'){await edit();}else if(action=='planner'){await openPlanner(daily:true);}else{await manage(action);}
  }
  Future<void> more()async{
    final selected=await showModalBottomSheet<String>(context:context,isScrollControlled:true,builder:(c)=>SafeArea(child:ListView(shrinkWrap:true,padding:const EdgeInsets.fromLTRB(16,0,16,20),children:[
      Text('More',style:Theme.of(c).textTheme.headlineSmall),
      for(final item in <(String,IconData,String)>[('projects',Icons.folder_outlined,'Projects · LifeHub'),('reports',Icons.summarize_outlined,'Reports'),('people',Icons.people_outline,'People'),('budgets',Icons.track_changes,'Budgets'),('savings',Icons.savings_outlined,'Savings'),('pocket',Icons.account_balance_wallet_outlined,'Pocket money'),('planner',Icons.event_repeat,'Recurring payments'),('intelligence',Icons.auto_awesome,'Intelligence Center'),('profile',Icons.account_circle_outlined,'My profile'),('settings',Icons.settings_outlined,'Settings and backup'),('appearance',Icons.palette_outlined,'Appearance')])
        ListTile(leading:Icon(item.$2),title:Text(item.$3),trailing:const Icon(Icons.chevron_right),onTap:()=>Navigator.pop(c,item.$1))
    ])));
    if(!mounted||selected==null)return;
    if(selected=='pocket'){await openPlanner(pocket:true);}else if(selected=='planner'){await openPlanner();}else if(selected=='intelligence'){await openIntelligence();}else if(selected=='appearance'){
      final value=await showModalBottomSheet<String>(context:context,builder:(c)=>SafeArea(child:Column(mainAxisSize:MainAxisSize.min,children:[for(final t in ['system','light','dark','amoled'])RadioListTile<String>(value:t,groupValue:widget.appearance,onChanged:(v)=>Navigator.pop(c,v),title:Text(t.toUpperCase()))])));
      if(value!=null)await widget.onAppearance?.call(value);
    }else{await manage(selected);}
  }
  Future<void> analytics()async{final repo=widget.repo;if(repo is! SqliteRepository)return;await Navigator.push(context,MaterialPageRoute(builder:(_)=>AnalyticsPage(repo,workspace:workspace=='all'?null:workspace)));if(mounted)refresh();}
  Future<void> manage(String section) async { if(widget.repo is! SqliteRepository)return; if(['projects','budgets','savings'].contains(section)){try{await ProjectCatalog.sync(widget.repo as SqliteRepository);}catch(_){}
      try{await syncExpensePeople(widget.repo as SqliteRepository);}catch(_){}}if(!mounted)return;await Navigator.push(context,MaterialPageRoute(builder:(_)=>Management(widget.repo as SqliteRepository,initialSection:section)));if(mounted)refresh(); }
  Future<void> edit([Map<String,Object?>? row, bool scan=false]) async {
    if(widget.repo is SqliteRepository){try{await ProjectCatalog.sync(widget.repo as SqliteRepository);}catch(_){}
      try{await syncExpensePeople(widget.repo as SqliteRepository);}catch(_){}}
    final scope=row?['workspace'] as String? ?? await chooseWorkspace();if(scope==null||!mounted)return;
    final repo=widget.repo;
    final projects=repo is SqliteRepository?(await repo.db.query('projects',orderBy:'name')).where((p)=>projectWorkspace(p)==scope&&projectActive(p)).map((p)=>p['name'] as String).toList():await repo.projects(); if(!mounted)return;
    final result=await Navigator.push<bool>(context,MaterialPageRoute(builder:(_)=>Editor(widget.repo,scope,projects,row,scan:scan)));
    if(result==true && mounted)refresh();
  }
  Future<void> addProject() async => manage('projects');
  @override Widget build(BuildContext context){
    final cs=Theme.of(context).colorScheme,repo=widget.repo;
    return Scaffold(
      appBar:AppBar(title:Text(tab==0?'ExpenseHub':'Accounts',style:const TextStyle(fontWeight:FontWeight.w800)),actions:[
        if(intelligence!=null)IconButton(icon:Badge(isLabelVisible:unreadAlerts>0,label:Text('$unreadAlerts'),child:const Icon(Icons.notifications_outlined)),tooltip:'Notifications',onPressed:()=>openIntelligence(inbox:true)),
        IconButton(icon:const Icon(Icons.more_horiz),tooltip:'More',onPressed:more)]),
      bottomNavigationBar:SafeArea(top:false,child:Container(padding:const EdgeInsets.fromLTRB(18,7,18,10),decoration:BoxDecoration(color:cs.surface,borderRadius:const BorderRadius.vertical(top:Radius.circular(26))),child:Row(mainAxisAlignment:MainAxisAlignment.spaceAround,children:[
        _nav(Icons.home_outlined,'Home',0),Semantics(button:true,label:'Add transaction',child:InkWell(borderRadius:BorderRadius.circular(21),onTap:createMenu,child:Container(width:64,height:56,decoration:BoxDecoration(gradient:LinearGradient(colors:tab==1?[ivyGreen,const Color(0xff0c7a56)]:[ivyLightPurple,ivyPurple]),borderRadius:BorderRadius.circular(21)),child:const Icon(Icons.add,color:Colors.white,size:34)))),_nav(Icons.account_balance_wallet_outlined,'Wallets',1)]))),
      body:tab==1&&repo is SqliteRepository?WalletDashboard(repo,manage:()=>manage('wallets'),openExpense:(r)=>edit(r)):SafeArea(child:FutureBuilder<List<Map<String,Object?>>>(future:expenseRows,builder:(ctx,s){
        if(s.hasError)return Center(child:Text('Database error: ${s.error}'));if(!s.hasData)return const Center(child:CircularProgressIndicator());
        final rows=s.data!,first=DateTime(month.year,month.month,1).toIso8601String().substring(0,10),last=DateTime(month.year,month.month+1,0).toIso8601String().substring(0,10);
        final period=rows.where((r)=>(r['date'] as String).compareTo(first)>=0&&(r['date'] as String).compareTo(last)<=0).toList();
        final totals=<String,int>{};for(final r in period){totals.update(r['currency'] as String,(v)=>v+(r['amount_minor'] as int),ifAbsent:()=>r['amount_minor'] as int);}
        final filtered=period.where((r)=>filter.matches(r)&&r.values.join(' ').toLowerCase().contains(search.toLowerCase())).toList();
        return RefreshIndicator(onRefresh:()async{refresh();await expenseRows;},child:ListView(padding:const EdgeInsets.fromLTRB(20,4,20,24),children:[
          SegmentedButton<String>(segments:const [ButtonSegment(value:'personal',label:Text('Personal')),ButtonSegment(value:'work',label:Text('Work')),ButtonSegment(value:'all',label:Text('All'))],selected:{workspace},onSelectionChanged:(v)=>setState((){workspace=v.first;search='';filter=const ExpenseFilter();expenseRows=loadExpenses();})),
          const SizedBox(height:22),
          if(repo is SqliteRepository)FutureBuilder<List<Map<String,Object?>>>(future:repo.db.rawQuery('SELECT currency,SUM(balance_minor) AS total FROM wallets WHERE excluded=0 GROUP BY currency ORDER BY currency'),builder:(context,b){
            return Column(children:[Row(mainAxisAlignment:MainAxisAlignment.center,children:[const Text('All included wallet balances'),IconButton(onPressed:()=>setState(()=>hideBalance=!hideBalance),tooltip:'Hide balance',icon:Icon(hideBalance?Icons.visibility_off:Icons.visibility_outlined,size:18))]),if(b.hasError)const Text('Balance unavailable')else if(!b.hasData)const LinearProgressIndicator()else if(b.data!.isEmpty)Text('No wallets',style:Theme.of(context).textTheme.headlineMedium)else for(final r in b.data!)Text(hideBalance?'••••':'${r['currency']} ${money(r['total'] as int)}',style:Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight:FontWeight.w800,letterSpacing:-1))]);}),
          const SizedBox(height:10),Row(mainAxisAlignment:MainAxisAlignment.center,children:[IconButton(onPressed:()=>setState(()=>month=DateTime(month.year,month.month-1)),icon:const Icon(Icons.chevron_left)),Text(MaterialLocalizations.of(context).formatMonthYear(month),style:Theme.of(context).textTheme.titleMedium),IconButton(onPressed:()=>setState(()=>month=DateTime(month.year,month.month+1)),icon:const Icon(Icons.chevron_right))]),
          Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Expanded(child:_metric('Recorded expenses',Icons.arrow_upward,cs.error,totals.entries.map((e)=>'${e.key} ${money(e.value)}').toList())),
            const SizedBox(width:10),Expanded(child:repo is SqliteRepository?FutureBuilder<List<Map<String,Object?>>>(future:repo.db.rawQuery("SELECT w.currency,SUM(f.amount_minor) AS amount FROM wallet_funds f JOIN wallets w ON w.id=f.wallet_id WHERE substr(f.date,1,10)>=? AND substr(f.date,1,10)<=? GROUP BY w.currency",[first,last]),builder:(c,f)=>_metric('All wallet credits',Icons.arrow_downward,cs.secondary,(f.data??[]).map((r)=>'${r['currency']} ${money(r['amount'] as int)}').toList())):_metric('Records',Icons.receipt_long,cs.secondary,['${period.length}']))
          ]),
          const SizedBox(height:22),Row(mainAxisAlignment:MainAxisAlignment.spaceBetween,children:[IvyAction(Icons.calendar_month,'Planner',()=>openPlanner(daily:true)),IvyAction(Icons.donut_large,'Analytics',analytics),IvyAction(Icons.track_changes,'Budgets',()=>manage('budgets')),IvyAction(Icons.grid_view,'More',more)]),
          const SizedBox(height:24),
          if(intelligence!=null)Card(child:ListTile(leading:Icon(Icons.today,color:cs.primary),title:const Text('Daily spending plan'),subtitle:const Text('Upcoming payments and daily allowance'),trailing:const Icon(Icons.chevron_right),onTap:()=>openPlanner(daily:true))),
          const SizedBox(height:16),Row(children:[Text('Transactions',style:Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight:FontWeight.bold)),const Spacer(),if(repo is SqliteRepository)IconButton(tooltip:'Filters',icon:Badge(isLabelVisible:filter.count>0,label:Text('${filter.count}'),child:const Icon(Icons.tune)),onPressed:()async{final result=await pickExpenseFilter(context,repo,filter);if(result!=null&&mounted)setState(()=>filter=result);})]),
          IvyField(TextField(key:ValueKey(workspace),onTapOutside:(_)=>FocusManager.instance.primaryFocus?.unfocus(),onChanged:(v)=>setState(()=>search=v),decoration:const InputDecoration(prefixIcon:Icon(Icons.search),hintText:'Search transactions'))),
          const SizedBox(height:8),
          if(filtered.isEmpty)const Padding(padding:EdgeInsets.all(20),child:Center(child:Text('No transactions for this period.'))),
          for(int i=0;i<filtered.length;i++)...[
            if(i==0||filtered[i]['date']!=filtered[i-1]['date'])Padding(padding:const EdgeInsets.only(top:14,bottom:6),child:Text('${filtered[i]['date']}',style:Theme.of(context).textTheme.labelMedium)),
            ListTile(contentPadding:const EdgeInsets.symmetric(vertical:3),leading:CircleAvatar(backgroundColor:cs.primary.withOpacity(.14),child:Icon(_expenseIcon(filtered[i]['category'].toString()),color:cs.primary)),title:Text('${filtered[i]['description']}',maxLines:1,overflow:TextOverflow.ellipsis),subtitle:Text("${filtered[i]['category']} · ${filtered[i]['workspace']} · ${filtered[i]['wallet']??filtered[i]['source']}",maxLines:2,overflow:TextOverflow.ellipsis),trailing:Text('−${filtered[i]['currency']} ${money(filtered[i]['amount_minor'] as int)}',style:TextStyle(fontWeight:FontWeight.w600,color:cs.error)),onTap:()=>edit(filtered[i]))
          ]
        ]));
      })));
  }
  Widget _nav(IconData icon,String title,int index){final cs=Theme.of(context).colorScheme;return InkWell(borderRadius:BorderRadius.circular(18),onTap:(){FocusManager.instance.primaryFocus?.unfocus();setState(()=>tab=index);if(index==0)refresh();},child:Padding(padding:const EdgeInsets.symmetric(horizontal:22,vertical:7),child:Column(mainAxisSize:MainAxisSize.min,children:[Icon(icon,color:tab==index?cs.primary:cs.onSurfaceVariant,size:26),Text(title,style:TextStyle(color:tab==index?cs.primary:cs.onSurfaceVariant,fontWeight:tab==index?FontWeight.bold:FontWeight.normal))])));}
  Widget _metric(String label,IconData icon,Color color,List<String> values)=>Container(padding:const EdgeInsets.all(14),decoration:BoxDecoration(color:color.withOpacity(.10),borderRadius:BorderRadius.circular(22)),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Icon(icon,color:color),const SizedBox(height:8),Text(label,style:Theme.of(context).textTheme.labelMedium),const SizedBox(height:6),if(values.isEmpty)Text('0.00',style:TextStyle(color:color,fontWeight:FontWeight.w700))else for(final v in values)Text(hideBalance?'••••':v,style:TextStyle(color:color,fontSize:17,fontWeight:FontWeight.w700))]));
  IconData _expenseIcon(String category){final c=category.toLowerCase();if(c.contains('food'))return Icons.restaurant;if(c.contains('transport'))return Icons.directions_car;if(c.contains('bill'))return Icons.receipt_long;if(c.contains('shopping'))return Icons.shopping_bag_outlined;if(c.contains('health'))return Icons.favorite_border;if(c.contains('material')||c.contains('equipment'))return Icons.construction;return Icons.payments_outlined;}

}
class Editor extends StatefulWidget {
 final ExpenseRepository repo;final String workspace;final List<String> projects;final Map<String,Object?>? row;
 final bool scan;
 const Editor(this.repo,this.workspace,this.projects,this.row,{super.key,this.scan=false});
 @override State<Editor> createState()=>_EditorState();
}
class _EditorState extends State<Editor>{
 final form=GlobalKey<FormState>();late final TextEditingController description,amount,notes;late String currency,category,project,source,date;int? walletId,personId,reportId,vendorId; List<Map<String,Object?>> wallets=[],people=[],reports=[],vendors=[];List<String> configuredTypes=[],configuredCurrencies=[];Map<String,String> projectLabels={}; bool busy=false;
 Future<void> loadLinks() async {final repo=widget.repo;if(repo is! SqliteRepository)return;final w=await repo.db.query('wallets');final pr=await repo.db.query('projects');final pe=await repo.db.query('people');final re=await repo.db.query('reports');final ve=await repo.db.query('vendors',orderBy:'name');final ty=await repo.db.query('expense_types',where:'workspace=?',whereArgs:[widget.workspace],orderBy:'name');final cu=await repo.db.query('currencies',orderBy:'code');final pref=await repo.db.query('preferences',where:"key='default_currency'");if(mounted)setState((){wallets=w;projectLabels={for(final p in pr)p['name'] as String:projectLabel(p)};people=pe.where((r)=>contactActive(r)||r['id']==personId).toList();reports=re;vendors=ve.where((r)=>contactActive(r)||r['id']==vendorId).toList();configuredTypes=ty.map((r)=>r['name'] as String).toList();configuredCurrencies=cu.map((r)=>r['code'] as String).toList();if(widget.row==null&&walletId==null&&pref.isNotEmpty)currency=pref.first['value'] as String;});}
 Widget linkPicker(String label,int? value,List<Map<String,Object?>> rows,ValueChanged<int?> change,{bool required=false})=>IvyField(DropdownButtonFormField<int>(isExpanded:true,key:ValueKey('$label:$value'),value:rows.any((r)=>r['id']==value)?value:null,decoration:InputDecoration(labelText:label),items:[if(!required)const DropdownMenuItem<int>(value:null,child:Text('None')),for(final r in rows)DropdownMenuItem(value:r['id'] as int,child:Text(contactLabel(r)))],onChanged:(v)=>setState(()=>change(v)),validator:required?(v)=>v==null?'Select a wallet':null:null));
 bool scanning=false; List<String> attachments=[];
 Future<void> attach(String path) async {final dir=await getApplicationDocumentsDirectory();final target=await Directory(p.join(dir.path,'receipts')).create(recursive:true);final file=await File(path).copy(p.join(target.path,'${DateTime.now().microsecondsSinceEpoch}_${p.basename(path)}'));if(mounted)setState(()=>attachments.add(file.path));}
 Future<void> pickFile() async {try{final result=await FilePicker.platform.pickFiles();final path=result?.files.single.path;if(path!=null)await attach(path);}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('$e')));}}
 Future<void> scanReceipt(ImageSource source) async {if(scanning)return;setState(()=>scanning=true);try{final image=await ImagePicker().pickImage(source:source,maxWidth:2000,imageQuality:90);if(image==null)return;await attach(image.path);final recognizer=TextRecognizer();try{final result=await recognizer.processImage(InputImage.fromFilePath(image.path));if(!mounted)return;final lines=result.text.split('\n').where((v)=>v.trim().isNotEmpty).toList();if(lines.isNotEmpty){description.text=lines.first;notes.text=result.text;for(final line in lines.reversed){if(RegExp(r'\b(total|amount due|grand total)\b',caseSensitive:false).hasMatch(line)){final matches=RegExp(r'\d+[.,]\d{2}').allMatches(line).toList();if(matches.isNotEmpty){amount.text=matches.last.group(0)!.replaceAll(',','.');break;}}}}}finally{await recognizer.close();}}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:const Text('Receipt recognition failed. Your image is retained if attached. Enter the amount manually or retry.')));}finally{if(mounted)setState(()=>scanning=false);}}

 List<String> get categories=>widget.workspace=='work'?['Materials','Civil works','Transport','Labor','Equipment','Food','Other']:['Food','Transport','Bills','Shopping','Health','Other'];
 List<String> get sources=>widget.workspace=='work'?['Company cash','Company card','Personal funds','Supplier credit']:['Cash','Bank','Card'];
 @override void initState(){super.initState();final r=widget.row;walletId=r?['wallet_id'] as int?;personId=r?['person_id'] as int?;reportId=r?['report_id'] as int?;vendorId=r?['vendor_id'] as int?;loadLinks();attachments=List<String>.from(jsonDecode(r?['attachments'] as String? ?? '[]') as List);if(widget.scan)WidgetsBinding.instance.addPostFrameCallback((_) {if(mounted)scanReceipt(ImageSource.camera);});description=TextEditingController(text:r?['description'] as String?);amount=TextEditingController(text:r==null?'':money(r['amount_minor'] as int));notes=TextEditingController(text:r?['notes'] as String?);currency=r?['currency'] as String? ?? 'USD';category=r?['category'] as String? ?? categories.first;project=r?['project'] as String? ?? '';source=r?['source'] as String? ?? sources.first;date=r?['date'] as String? ?? DateTime.now().toIso8601String().substring(0,10);}
 @override void dispose(){description.dispose();amount.dispose();notes.dispose();super.dispose();}
 int? parseAmount(String s){final m=RegExp(r'^([0-9]{1,12})(?:\.([0-9]{1,2}))?$').firstMatch(s.trim());if(m==null)return null;return int.parse(m[1]!)*100+int.parse((m[2]??'').padRight(2,'0'));}
 Widget dropdown(String label,String value,List<String> options,ValueChanged<String> change)=>IvyField(DropdownButtonFormField<String>(isExpanded:true,key:ValueKey('$label:$value'),value:value,decoration:InputDecoration(labelText:label),items:options.map((v)=>DropdownMenuItem(value:v,child:Text(v.isEmpty?'No project':label=='Project'?(projectLabels[v]??v):v,overflow:TextOverflow.ellipsis))).toList(),onChanged:(v){if(v!=null)setState(()=>change(v));}));
 Future<void> save()async{FocusManager.instance.primaryFocus?.unfocus();if(busy||!form.currentState!.validate())return;setState(()=>busy=true);try{await widget.repo.save({'id':widget.row?['id']??DateTime.now().microsecondsSinceEpoch.toString(),'workspace':widget.workspace,'description':description.text.trim(),'amount_minor':parseAmount(amount.text)!,'currency':currency,'category':category,'project':project,'source':source,'wallet_id':walletId,'person_id':personId,'report_id':reportId,'vendor_id':vendorId,'date':date,'notes':notes.text,'attachments':jsonEncode(attachments),'updated_at':DateTime.now().toUtc().toIso8601String()});if(mounted)Navigator.pop(context,true);}catch(e){if(mounted){setState(()=>busy=false);ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Save failed: $e')));}}}
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:Text(widget.row==null?'New expense':'Edit expense'),actions:[if(widget.row!=null)IconButton(icon:const Icon(Icons.print),tooltip:'Print expense receipt',onPressed:()=>printReceipt(widget.row!)),if(widget.row!=null)IconButton(icon:const Icon(Icons.delete_outline),onPressed:busy?null:()async{final yes=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(title:const Text('Delete expense?'),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Cancel')),TextButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Delete'))]));if(yes==true){await widget.repo.remove(widget.row!['id'] as String);if(mounted)Navigator.pop(context,true);}})]),body:Form(key:form,child:ListView(padding:const EdgeInsets.all(20),children:[FilledButton.icon(onPressed:scanning?null:()=>scanReceipt(ImageSource.camera),icon:const Icon(Icons.document_scanner),label:Text(scanning?'Scanning…':'Scan receipt')),const SizedBox(height:8),OutlinedButton.icon(onPressed:scanning?null:()=>scanReceipt(ImageSource.gallery),icon:const Icon(Icons.image),label:const Text('Scan image from gallery')),const SizedBox(height:8),OutlinedButton.icon(onPressed:pickFile,icon:const Icon(Icons.attach_file),label:const Text('Attach image or file')),const SizedBox(height:6),for(final file in attachments)ListTile(leading:const Icon(Icons.attachment),title:Text(p.basename(file)),trailing:IconButton(icon:const Icon(Icons.close),onPressed:()=>setState(()=>attachments.remove(file)))),IvyField(TextFormField(onTapOutside:(_)=>FocusManager.instance.primaryFocus?.unfocus(),controller:description,decoration:const InputDecoration(labelText:'Description'),validator:(v)=>v==null||v.trim().isEmpty?'Required':null)),IvyField(TextFormField(onTapOutside:(_)=>FocusManager.instance.primaryFocus?.unfocus(),controller:amount,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Amount'),validator:(v)=>(parseAmount(v??'')??0)<=0?'Enter a positive amount (up to 2 decimals)':null)),if(widget.repo is SqliteRepository)ValueListenableBuilder<TextEditingValue>(valueListenable:amount,builder:(context,value,_)=>CurrencyTotals(repo:widget.repo as SqliteRepository,rows:[{'amount_minor':parseAmount(value.text)??0,'currency':currency,'date':date}])),dropdown('Currency',currency,{...configuredCurrencies,currency}.toList(),(v){currency=v;walletId=null;}),dropdown('Category',category,{...(configuredTypes.isEmpty?categories:configuredTypes),category}.toList(),(v)=>category=v),dropdown('Project',project,{'',...widget.projects,project}.toList(),(v){project=v;reportId=null;}),linkPicker('Payment wallet',walletId,wallets,(v){walletId=v;if(v!=null){final w=wallets.firstWhere((r)=>r['id']==v);currency=w['currency'] as String;source=w['name'] as String;}},required:true),linkPicker('Person',personId,people,(v)=>personId=v),linkPicker('Vendor (optional)',vendorId,vendors,(v)=>vendorId=v),if(widget.workspace=='work')linkPicker('Report',reportId,reports.where((r)=>r['project']==project).toList(),(v)=>reportId=v),ListTile(contentPadding:EdgeInsets.zero,title:Text('Date: $date'),trailing:const Icon(Icons.calendar_today),onTap:()async{final d=await showDatePicker(context:context,initialDate:DateTime.parse(date),firstDate:DateTime(2000),lastDate:DateTime(2100));if(d!=null && mounted)setState(()=>date=d.toIso8601String().substring(0,10));}),IvyField(TextFormField(onTapOutside:(_)=>FocusManager.instance.primaryFocus?.unfocus(),controller:notes,decoration:const InputDecoration(labelText:'Notes'),maxLines:3)),const SizedBox(height:24),FilledButton(onPressed:busy?null:save,child:const Text('Save expense'))])));
}
