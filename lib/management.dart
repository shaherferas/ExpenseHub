import 'monthly_budget_page.dart';
import 'dart:io';
import 'package:flutter/material.dart';
import 'ivy_theme.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'store.dart';
import 'project_catalog.dart';
import 'people_link.dart';
import 'people_sync.dart';
import 'auth.dart';
import 'advanced.dart';
import 'backup.dart';
import 'transfers.dart';
import 'wallet_adjustments.dart';

const sections=<String,String>{'profile':'My profile','companies':'Companies','wallets':'Wallets','projects':'Projects','reports':'Reports','people':'People','expense_types':'Expense types','currency':'Default currency','currencies':'Currencies','exchange_rates':'Exchange rates','people_types':'People types','vendors':'Vendors','monthly_budget':'Monthly budget','budgets':'Project & traditional budgets','savings':'Savings','analytics':'Expense analytics','security':'Security','backup':'Backup & restore','peoplehub':'PeopleHub Connect','transfers':'Wallet transfers'};
String cash(Object? n)=>((n as num? ?? 0)/100).toStringAsFixed(2);
class Management extends StatefulWidget {
 final SqliteRepository repo;
 final String initialSection;final String? initialProjectId;
 const Management(this.repo,{super.key,this.initialSection='settings',this.initialProjectId});
 @override State<Management> createState()=>_ManagementState();
}
class _ManagementState extends State<Management> {
 late String section;
 bool get advancedSection=>['currencies','exchange_rates','people_types','vendors','budgets','savings'].contains(section);
 Database get db=>widget.repo.db;
 @override void initState(){super.initState();section=widget.initialSection;
 if(widget.initialProjectId!=null)WidgetsBinding.instance.addPostFrameCallback((_)async{
   final rows=await db.query('projects',where:'lifehub_id=?',whereArgs:[widget.initialProjectId],limit:1);
   if(mounted&&rows.isNotEmpty&&auth.signedIn&&!auth.locked)await projectDetails(rows.single);
 });}
 void refresh(){if(mounted)setState((){});}
 void msg(Object e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('$e')));}
 Future<void> go(String s) async {await Navigator.push(context,MaterialPageRoute(builder:(_)=>s=='monthly_budget'?MonthlyBudgetPage(widget.repo):s=='peoplehub'?PeopleLinkPage(description:'Per-contact expense totals and transaction counts, grouped by currency and workspace. No receipts, descriptions, wallets or notes.',sync:()=>syncExpensePeople(widget.repo)):s=='transfers'?TransferPage(widget.repo):s=='backup'?BackupPage(widget.repo):s=='security'?const SecurityPage():s=='analytics'?AnalyticsPage(widget.repo):['currencies','exchange_rates','people_types','vendors','budgets','savings'].contains(s)?FinancePage(widget.repo,s):Management(widget.repo,initialSection:s)));refresh();}
 Future<String?> ask(String title,String label,{String initial='',bool number=false}) async {
  String v=initial;
  return showDialog<String>(context:context,builder:(c)=>AlertDialog(scrollable:true,title:Text(title),content:IvyField(TextFormField(onTapOutside:(_)=>FocusManager.instance.primaryFocus?.unfocus(),initialValue:initial,autofocus:false,onChanged:(s)=>v=s,keyboardType:number?const TextInputType.numberWithOptions(decimal:true):TextInputType.text,decoration:InputDecoration(labelText:label))),actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(c,v.trim()),child:const Text('Save'))]));
 }
 Future<void> pref(String k,String v) async {await db.insert('preferences',{'key':k,'value':v},conflictAlgorithm:ConflictAlgorithm.replace);}
 Future<void> fund(Map<String,Object?> w) async {
  final s=await ask('Add credit to ${w['name']}','Amount (${w['currency']})',number:true);
  if(s==null)return;final n=double.tryParse(s);
  if(n==null||!n.isFinite||n<=0||n>1e12||(n*100).round()==0){msg('Enter a positive amount');return;}
  try{await db.transaction((tx) async {final a=(n*100).round();await tx.insert('wallet_funds',{'wallet_id':w['id'],'amount_minor':a,'date':DateTime.now().toIso8601String()});await tx.rawUpdate('UPDATE wallets SET balance_minor=balance_minor+? WHERE id=?',[a,w['id']]);});refresh();msg('Credit added');}catch(e){msg(e);}
 }
 Future<void> wallet([Map<String,Object?>? row]) async {
  final companies=await db.query('companies',orderBy:'name');
  final used=row!=null&&((await db.query('expenses',where:'wallet_id=?',whereArgs:[row['id']],limit:1)).isNotEmpty||(await db.query('wallet_funds',where:'wallet_id=?',whereArgs:[row['id']],limit:1)).isNotEmpty||(await db.query('savings',where:'wallet_id=?',whereArgs:[row['id']],limit:1)).isNotEmpty||(await db.query('wallet_transfers',where:'from_wallet=? OR to_wallet=?',whereArgs:[row['id'],row['id']],limit:1)).isNotEmpty||(await db.query('planned_transactions',where:'wallet_id=?',whereArgs:[row['id']],limit:1)).isNotEmpty||(await db.query('pocket_money',where:'wallet_id=?',whereArgs:[row['id']],limit:1)).isNotEmpty||(await db.query('wallet_adjustments',where:'wallet_id=?',whereArgs:[row['id']],limit:1)).isNotEmpty);
  if(!mounted)return;
  String name=row?['name'] as String? ?? '', currency=row?['currency'] as String? ?? 'USD', details=row?['details'] as String? ?? '';
  int? company=row?['company_id'] as int?;
  String? cover=row?['cover'] as String?;
  int color=row?['color'] as int? ?? 0xff183b59;
  final ok=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,local)=>AlertDialog(title:Text(row==null?'Create wallet':'Design / edit wallet'),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
   IvyField(TextFormField(onTapOutside:(_)=>FocusManager.instance.primaryFocus?.unfocus(),initialValue:name,onChanged:(v)=>name=v,decoration:const InputDecoration(labelText:'Wallet name'))),
   IvyField(TextFormField(onTapOutside:(_)=>FocusManager.instance.primaryFocus?.unfocus(),initialValue:currency,readOnly:used,onChanged:(v)=>currency=v,decoration:const InputDecoration(labelText:'Currency (ISO code)'))),
   IvyField(DropdownButtonFormField<int>(isExpanded:true,value:company??0,decoration:const InputDecoration(labelText:'Company'),items:[const DropdownMenuItem(value:0,child:Text('Personal / no company')),for(final c in companies)DropdownMenuItem(value:c['id'] as int,child:Text(c['name'] as String))],onChanged:used?null:(v)=>local(()=>company=v==0?null:v))),
   IvyField(TextFormField(onTapOutside:(_)=>FocusManager.instance.primaryFocus?.unfocus(),initialValue:details,onChanged:(v)=>details=v,decoration:const InputDecoration(labelText:'Card details (no full card number)'))),
   Wrap(children:[for(final c in [0xff36248f,0xff085239,0xff153352,0xff521433,0xff522914,0xff183b59,0xff17665e,0xff604574,0xffa64c19])IconButton(onPressed:()=>local(()=>color=c),icon:Icon(color==c?Icons.check_circle:Icons.circle,color:Color(c)))]),
   if(cover!=null)Text(p.basename(cover!)),
   OutlinedButton.icon(onPressed:() async {try{final img=await ImagePicker().pickImage(source:ImageSource.gallery,maxWidth:1200);if(img==null)return;final dir=await getApplicationDocumentsDirectory();final path=await File(img.path).copy(p.join(dir.path,'wallet_${DateTime.now().microsecondsSinceEpoch}_${p.basename(img.path)}'));if(ctx.mounted)local(()=>cover=path.path);}catch(e){msg(e);}},icon:const Icon(Icons.image),label:const Text('Choose cover image')),
   if(cover!=null)TextButton(onPressed:()=>local(()=>cover=null),child:const Text('Remove cover'))
  ])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Save'))])));
  if(ok!=true)return;currency=currency.trim().toUpperCase();if(name.trim().isEmpty||!RegExp(r'^[A-Z]{3}$').hasMatch(currency)){msg('Enter a name and a 3-letter currency code');return;}
  final data={'name':name.trim(),'currency':currency,'details':details.trim(),'company_id':company,'color':color,'cover':cover};
  try{if(row==null){await db.insert('wallets',data);await db.insert('currencies',{'code':currency,'name':currency},conflictAlgorithm:ConflictAlgorithm.ignore);}else{await db.update('wallets',data,where:'id=?',whereArgs:[row['id']]);await db.insert('currencies',{'code':currency,'name':currency},conflictAlgorithm:ConflictAlgorithm.ignore);}refresh();}catch(e){msg(e);}
 }
 Future<void> syncProjectCatalog() async {
  try{final n=await ProjectCatalog.sync(widget.repo);msg(n==null?'Authorize LifeHub in Backup & restore → LifeHub Connect.':'Synced $n LifeHub projects.');refresh();}catch(_){msg('Open LifeHub, reauthorize Connected apps, and sync there first.');}
 }
 Future<void> openLifeHub([String? id,bool create=false]) async {try{if(!await ProjectCatalog.openLifeHub(id,create))msg('Install LifeHub first.');}catch(_){msg('LifeHub is not available.');}}
 Future<void> assignWorkProject(Map<String,Object?> row) async {
  final companies=await db.query('companies',orderBy:'name');
  final people=await db.query('people',orderBy:'name');
  final links=await db.query('project_people',where:'project=?',whereArgs:[row['name']]);
  if(!mounted)return;
  int? company=row['company_id'] as int?;
  final selected=links.map((r)=>r['person_id'] as int).toSet();
  final ok=await showDialog<bool>(context:context,builder:(c)=>StatefulBuilder(builder:(c,local)=>AlertDialog(
    title:const Text('Work project assignments'),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
      IvyField(DropdownButtonFormField<int>(isExpanded:true,initialValue:company??0,decoration:const InputDecoration(labelText:'Company (optional)'),items:[const DropdownMenuItem(value:0,child:Text('Unassigned')),for(final co in companies)DropdownMenuItem(value:co['id'] as int,child:Text(co['name'] as String))],onChanged:(v)=>local(()=>company=v==0?null:v))),
      for(final person in people.where((p)=>contactActive(p)||selected.contains(p['id'])))CheckboxListTile(value:selected.contains(person['id']),title:Text(contactLabel(person)),onChanged:(v)=>local((){if(v==true)selected.add(person['id'] as int);else selected.remove(person['id']);})),
    ])),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Save'))])));
  if(ok!=true)return;
  try {
    await db.transaction((tx)async{
      if(company!=row['company_id']&&company!=null){
        final wrong=await tx.rawQuery("SELECT 1 FROM expenses e LEFT JOIN wallets w ON e.wallet_id=w.id WHERE e.project=? AND (w.company_id IS NULL OR w.company_id<>?) LIMIT 1",[row['name'],company]);
        if(wrong.isNotEmpty)throw StateError('Existing expense wallets do not belong to this company');
        final reserves=await tx.rawQuery('SELECT 1 FROM savings s JOIN wallets w ON w.id=s.wallet_id WHERE s.project=? AND (w.company_id IS NULL OR w.company_id<>?) LIMIT 1',[row['name'],company]);
        if(reserves.isNotEmpty)throw StateError('Existing saving wallets do not belong to this company');
      }
      await tx.update('projects',{'company_id':company},where:'name=?',whereArgs:[row['name']]);
      await tx.delete('project_people',where:'project=?',whereArgs:[row['name']]);
      for(final person in selected)await tx.insert('project_people',{'project':row['name'],'person_id':person});
    });
    msg('Work assignments saved');
  }catch(e){msg(e);}
 }
 Future<void> projectDetails(Map<String,Object?> row) async {
  final name=row['name'] as String,scope=projectWorkspace(row);
  final totals=await db.rawQuery("SELECT currency,SUM(amount_minor) AS amount_minor FROM expenses WHERE project=? AND workspace=? AND owner_id='local' GROUP BY currency",[name,scope]);
  final saved=await db.rawQuery("SELECT w.currency,SUM(s.amount_minor) AS amount_minor FROM savings s JOIN wallets w ON w.id=s.wallet_id WHERE s.project=? GROUP BY w.currency",[name]);
  if(!mounted)return;
  await Navigator.push(context,MaterialPageRoute(builder:(_)=>Scaffold(appBar:AppBar(title:Text(projectLabel(row))),body:ListView(padding:const EdgeInsets.all(16),children:[
    Text('$scope · ${row['lifehub_id']==null?'Local legacy project':'Managed by LifeHub'}'),
    if(scope=='work'&&row['lifehub_id']!=null)OutlinedButton.icon(onPressed:()=>assignWorkProject(row),icon:const Icon(Icons.business),label:const Text('Assign company and people')),
    if(row['lifehub_due']!=null)Text("Due ${row['lifehub_due']}"),
    const Text('Project expenses',style:TextStyle(fontWeight:FontWeight.bold)),
    if(totals.isEmpty)const Text('No spending yet'),
    for(final r in totals)ListTile(title:Text(r['currency'] as String),trailing:Text(cash(r['amount_minor']))),
    const Text('Reserved savings',style:TextStyle(fontWeight:FontWeight.bold)),
    if(saved.isEmpty)const Text('No savings yet'),
    for(final r in saved)ListTile(title:Text(r['currency'] as String),trailing:Text(cash(r['amount_minor']))),
    FilledButton.icon(onPressed:()=>Navigator.push(context,MaterialPageRoute(builder:(_)=>FinancePage(widget.repo,'budgets',projectFilter:name,projectScope:scope))),icon:const Icon(Icons.track_changes),label:const Text('Project budgets')),
    FilledButton.icon(onPressed:()=>Navigator.push(context,MaterialPageRoute(builder:(_)=>FinancePage(widget.repo,'savings',projectFilter:name,projectScope:scope))),icon:const Icon(Icons.savings),label:const Text('Project savings')),
    OutlinedButton.icon(onPressed:()=>openLifeHub(row['lifehub_id'] as String?),icon:const Icon(Icons.open_in_new),label:const Text('Open LifeHub')),
  ]))));
  refresh();
 }
 Future<void> project([Map<String,Object?>? row]) async {
  if(row==null){await openLifeHub(null,true);return;}
  if(row['lifehub_id']!=null){await projectDetails(row);return;}
  final companies=await db.query('companies');final people=await db.query('people');
  final links=row==null?<Map<String,Object?>>[]:await db.query('project_people',where:'project=?',whereArgs:[row['name']]);
  if(!mounted)return;
  if(companies.isEmpty||people.isEmpty){msg('Create a company and at least one person first');return;}
  String name=row?['name'] as String? ?? '';int? company=row?['company_id'] as int?;
  final selected=links.map((x)=>x['person_id'] as int).toSet();
  final ok=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,local)=>AlertDialog(title:Text(row==null?'Create project':'Assign company and people'),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[IvyField(TextFormField(onTapOutside:(_)=>FocusManager.instance.primaryFocus?.unfocus(),initialValue:name,onChanged:(v)=>name=v,decoration:const InputDecoration(labelText:'Project name'))),IvyField(DropdownButtonFormField<int>(isExpanded:true,value:company,decoration:const InputDecoration(labelText:'Company'),items:[for(final c in companies)DropdownMenuItem(value:c['id'] as int,child:Text(c['name'] as String))],onChanged:(v)=>local(()=>company=v))),const Text('Assign at least one person'),for(final x in people.where((p)=>contactActive(p)||selected.contains(p['id'])))CheckboxListTile(value:selected.contains(x['id']),title:Text(x['name'] as String),onChanged:(v)=>local((){if(v==true){selected.add(x['id'] as int);}else{selected.remove(x['id']);}}))])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Save'))])));
  if(ok!=true)return;if(name.trim().isEmpty||company==null||selected.isEmpty){msg('Name, company and at least one person are required');return;}name=name.trim();
  try{await db.transaction((tx) async {if(row==null){await tx.insert('projects',{'name':name,'company_id':company});}else{final old=row['name'];if(company!=row['company_id']&&(await tx.query('expenses',where:'project=?',whereArgs:[old],limit:1)).isNotEmpty)throw StateError('Cannot change company of project with expenses');await tx.update('projects',{'name':name,'company_id':company},where:'name=?',whereArgs:[old]);for(final t in ['expenses','reports','budgets','project_people','savings']){await tx.update(t,{'project':name},where:'project=?',whereArgs:[old]);}}await tx.delete('project_people',where:'project=?',whereArgs:[name]);for(final id in selected){await tx.insert('project_people',{'project':name,'person_id':id});}});refresh();}catch(e){msg(e);}
 }
 Future<void> report([Map<String,Object?>? row]) async {
  final projects=await db.query('projects',orderBy:'name');if(!mounted)return;if(projects.isEmpty){msg('Create a project first');return;}
  String name=row?['name'] as String? ?? '',project=row?['project'] as String? ?? projects.first['name'] as String;
  final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(scrollable:true,title:const Text('Create report'),content:Column(mainAxisSize:MainAxisSize.min,children:[IvyField(TextFormField(onTapOutside:(_)=>FocusManager.instance.primaryFocus?.unfocus(),initialValue:name,onChanged:(v)=>name=v,decoration:const InputDecoration(labelText:'Report name'))),IvyField(DropdownButtonFormField<String>(isExpanded:true,value:project,decoration:const InputDecoration(labelText:'Project'),items:[for(final x in projects)DropdownMenuItem(value:x['name'] as String,child:Text(x['name'] as String))],onChanged:(v){if(v!=null)project=v;}))]),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Create'))]));
  if(ok==true&&name.trim().isNotEmpty){try{if(row==null){await db.insert('reports',{'name':name.trim(),'project':project});}else{if(project!=row['project']&&(await db.query('expenses',where:'report_id=?',whereArgs:[row['id']],limit:1)).isNotEmpty)throw StateError('Cannot move a report with expenses');await db.update('reports',{'name':name.trim(),'project':project},where:'id=?',whereArgs:[row['id']]);}refresh();}catch(e){msg(e);}}
 }
 Future<void> reportView(Map<String,Object?> row) async {
  final rows=await db.query('expenses',where:'report_id=?',whereArgs:[row['id']],orderBy:'date DESC');if(!mounted)return;
  final totals=<String,int>{};for(final x in rows){final c=x['currency'] as String;totals.update(c,(v)=>v+(x['amount_minor'] as int),ifAbsent:()=>x['amount_minor'] as int);}
  await Navigator.push(context,MaterialPageRoute(builder:(_)=>Scaffold(appBar:AppBar(title:Text(row['name'] as String)),body:ListView(padding:const EdgeInsets.all(16),children:[Text('Project: ${row['project']}'),FilledButton.icon(onPressed:()=>Navigator.push(context,MaterialPageRoute(builder:(_)=>AnalyticsPage(widget.repo,reportId:row['id'] as int))),icon:const Icon(Icons.bar_chart),label:const Text('Convert, chart and print report')),for(final e in totals.entries)ListTile(title:Text(e.key),trailing:Text(cash(e.value))),if(rows.isEmpty)const Text('No expenses linked yet. Select this report in the expense editor.'),for(final x in rows)ListTile(title:Text(x['description'] as String),subtitle:Text(x['date'] as String),trailing:Text('${x['currency']} ${cash(x['amount_minor'])}'))]))));
 }
 Future<void> profile() async {
  final prefs={for(final x in await db.query('preferences'))x['key'] as String:x['value'] as String};final companies=await db.query('companies');final links=await db.query('profile_companies');
  if(!mounted)return;String name=prefs['profile_name']??'',email=prefs['profile_email']??'',phone=prefs['profile_phone']??'';final selected=links.map((x)=>x['company_id'] as int).toSet();
  final ok=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,local)=>AlertDialog(title:const Text('Create / edit profile'),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[IvyField(TextFormField(onTapOutside:(_)=>FocusManager.instance.primaryFocus?.unfocus(),initialValue:name,onChanged:(v)=>name=v,decoration:const InputDecoration(labelText:'Full name'))),IvyField(TextFormField(onTapOutside:(_)=>FocusManager.instance.primaryFocus?.unfocus(),initialValue:email,onChanged:(v)=>email=v,keyboardType:TextInputType.emailAddress,decoration:const InputDecoration(labelText:'Email'))),IvyField(TextFormField(onTapOutside:(_)=>FocusManager.instance.primaryFocus?.unfocus(),initialValue:phone,onChanged:(v)=>phone=v,keyboardType:TextInputType.phone,decoration:const InputDecoration(labelText:'Phone'))),const Text('Companies (multiple selection)'),if(companies.isEmpty)const Text('Add companies in Settings first.'),for(final c in companies)CheckboxListTile(title:Text(c['name'] as String),value:selected.contains(c['id']),onChanged:(v)=>local((){if(v==true){selected.add(c['id'] as int);}else{selected.remove(c['id']);}}))])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Save'))])));
  if(ok!=true)return;if(name.trim().isEmpty){msg('Name is required');return;}
  try{await db.transaction((tx) async {for(final e in {'profile_name':name.trim(),'profile_email':email.trim(),'profile_phone':phone.trim()}.entries){await tx.insert('preferences',{'key':e.key,'value':e.value},conflictAlgorithm:ConflictAlgorithm.replace);}await tx.delete('profile_companies');for(final id in selected){await tx.insert('profile_companies',{'company_id':id});}});refresh();}catch(e){msg(e);}
 }
 Future<String?> choosePersonType([String? initial])async{final types=await db.query('people_types',orderBy:'name');if(!mounted)return null;return showDialog<String>(context:context,builder:(c)=>SimpleDialog(title:const Text('Person type'),children:[for(final x in types)SimpleDialogOption(onPressed:()=>Navigator.pop(c,x['name']),child:Text(x['name'] as String))]));}
 Future<void> editRow(Map<String,Object?> row)async{
  if(section=='people'&&isManagedContact(row)){msg('This contact is managed by PeopleHub. Edit it there.');await openPeopleHub();return;}
  try{if(section=='projects'){await project(row);return;}if(section=='reports'){await report(row);return;}final name=await ask('Edit name','Name',initial:row['name'] as String);if(name==null||name.isEmpty)return;
  if(section=='companies'){await db.update(section,{'name':name},where:'id=?',whereArgs:[row['id']]);}
  if(section=='people'){final type=await choosePersonType(row['role'] as String);if(type==null)return;await db.update(section,{'name':name,'role':type},where:'id=?',whereArgs:[row['id']]);}
  if(section=='expense_types'){await db.transaction((tx)async{await tx.update(section,{'name':name},where:'name=? AND workspace=?',whereArgs:[row['name'],row['workspace']]);await tx.update('expenses',{'category':name},where:'category=? AND workspace=?',whereArgs:[row['name'],row['workspace']]);await tx.update('planned_transactions',{'category':name},where:'category=? AND workspace=?',whereArgs:[row['name'],row['workspace']]);await tx.rawUpdate('UPDATE monthly_categories SET category=? WHERE category=? AND plan_id IN (SELECT id FROM monthly_plans WHERE workspace=?)',[name,row['name'],row['workspace']]);});}refresh();}catch(e){msg(e);}
 }
 Future<void> deleteRow(Map<String,Object?> row)async{
  if(section=='people'&&isManagedContact(row)){msg('Archive this contact in PeopleHub to preserve expense references.');return;}
  final yes=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(title:const Text('Delete record?'),content:const Text('Records linked to financial history cannot be deleted.'),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Delete'))]));if(yes!=true)return;
  try{await db.transaction((tx)async{
   Future<void> guard(String sql,List<Object?> args)async{if((await tx.rawQuery(sql,args)).isNotEmpty)throw StateError('Record is in use');}
   final id=row['id'],name=row['name'];
   if(section=='wallets'){await guard('SELECT 1 FROM wallet_adjustments WHERE wallet_id=? LIMIT 1',[id]);await guard('SELECT 1 FROM expenses WHERE wallet_id=? LIMIT 1',[id]);await guard('SELECT 1 FROM wallet_funds WHERE wallet_id=? LIMIT 1',[id]);await guard('SELECT 1 FROM savings WHERE wallet_id=? LIMIT 1',[id]);await guard('SELECT 1 FROM wallet_transfers WHERE from_wallet=? OR to_wallet=? LIMIT 1',[id,id]);await guard('SELECT 1 FROM planned_transactions WHERE wallet_id=? LIMIT 1',[id]);}
   if(section=='companies'){await guard('SELECT 1 FROM wallets WHERE company_id=? LIMIT 1',[id]);await guard('SELECT 1 FROM projects WHERE company_id=? LIMIT 1',[id]);await tx.delete('profile_companies',where:'company_id=?',whereArgs:[id]);}
   if(section=='people'){await guard('SELECT 1 FROM expenses WHERE person_id=? LIMIT 1',[id]);await guard('SELECT 1 FROM project_people WHERE person_id=? LIMIT 1',[id]);}
   if(section=='reports')await guard('SELECT 1 FROM expenses WHERE report_id=? LIMIT 1',[id]);
   if(section=='projects'){if(row['lifehub_id']!=null)throw StateError('Manage synced projects in LifeHub');await guard('SELECT 1 FROM savings WHERE project=? LIMIT 1',[name]);await guard('SELECT 1 FROM expenses WHERE project=? LIMIT 1',[name]);await guard('SELECT 1 FROM reports WHERE project=? LIMIT 1',[name]);await guard('SELECT 1 FROM budgets WHERE project=? LIMIT 1',[name]);await tx.delete('project_people',where:'project=?',whereArgs:[name]);await tx.delete(section,where:'name=?',whereArgs:[name]);}
   else if(section=='expense_types'){await guard('SELECT 1 FROM expenses WHERE category=? AND workspace=? LIMIT 1',[name,row['workspace']]);await guard('SELECT 1 FROM planned_transactions WHERE category=? AND workspace=? LIMIT 1',[name,row['workspace']]);await guard('SELECT 1 FROM monthly_categories c JOIN monthly_plans p ON p.id=c.plan_id WHERE c.category=? AND p.workspace=? LIMIT 1',[name,row['workspace']]);await tx.delete(section,where:'name=? AND workspace=?',whereArgs:[name,row['workspace']]);}
   else await tx.delete(section,where:'id=?',whereArgs:[id]);
  });refresh();}catch(e){msg(e);}
 }
 Future<void> add() async {
  if(section=='people'&&await pairedPeople()){if(!await openPeopleHub())msg('Open PeopleHub to create contacts.');return;}
  try{switch(section){case 'wallets':await wallet();return;case 'projects':await project();return;case 'reports':await report();return;case 'profile':await profile();return;}
  final name=await ask('Add ${sections[section]}','Name');if(name==null||name.isEmpty)return;
  if(section=='companies'){await db.insert(section,{'name':name});}
  if(section=='people'){final role=await choosePersonType();if(role==null)return;await db.insert(section,{'name':name,'role':role});}
  if(section=='expense_types'){final ws=await ask('Workspace','work or personal',initial:'work');if(ws==null)return;if(!['work','personal'].contains(ws)){msg('Use work or personal');return;}await db.insert(section,{'name':name,'workspace':ws});}refresh();
  }catch(e){msg(e);}
 }
 Future<List<Map<String,Object?>>> rows() async {
  if(section=='wallets')return db.rawQuery('SELECT w.*,c.name AS company FROM wallets w LEFT JOIN companies c ON c.id=w.company_id ORDER BY w.sort_order,w.name');
  if(section=='projects')return db.rawQuery('SELECT p.*,c.name AS company,(SELECT COUNT(*) FROM project_people pp WHERE pp.project=p.name) AS people_count FROM projects p LEFT JOIN companies c ON c.id=p.company_id ORDER BY p.name');
  if(section=='profile')return db.query('preferences',where:"key LIKE 'profile_%'");
  if(section=='currency')return db.query('preferences',where:"key='default_currency'");
  return db.query(section,orderBy:'name');
 }
 @override Widget build(BuildContext context)=>section=='monthly_budget'?MonthlyBudgetPage(widget.repo):section=='transfers'?TransferPage(widget.repo):section=='backup'?BackupPage(widget.repo):advancedSection?FinancePage(widget.repo,section):section=='security'?const SecurityPage():section=='analytics'?AnalyticsPage(widget.repo):Scaffold(appBar:AppBar(title:Text(sections[section]??'Settings'),actions:[if(section=='projects')IconButton(tooltip:'Sync LifeHub projects',onPressed:syncProjectCatalog,icon:const Icon(Icons.sync))]),floatingActionButton:section=='settings'||section=='currency'?null:FloatingActionButton.extended(onPressed:add,icon:Icon(section=='profile'?Icons.edit:Icons.add),label:Text(section=='profile'?'Edit profile':section=='projects'?'Create in LifeHub':'Add')),body:section=='settings'?ListView(children:[for(final e in sections.entries)ListTile(leading:Icon(e.key=='profile'?Icons.person:e.key=='wallets'?Icons.wallet:e.key=='reports'?Icons.summarize:Icons.settings_outlined),title:Text(e.value),trailing:const Icon(Icons.chevron_right),onTap:()=>go(e.key))]):FutureBuilder<List<Map<String,Object?>>>(future:rows(),builder:(ctx,s){
  if(s.hasError)return Center(child:Text('${s.error}'));if(!s.hasData)return const Center(child:CircularProgressIndicator());final data=s.data!;
  return ListView(padding:const EdgeInsets.fromLTRB(12,12,12,90),children:[
   if(section=='profile')...[for(final x in data)ListTile(title:Text((x['key'] as String).replaceFirst('profile_','')),subtitle:Text(x['value'] as String)),FilledButton.icon(onPressed:profile,icon:const Icon(Icons.person),label:Text(data.isEmpty?'Create profile':'Edit profile and companies'))]
   else if(section=='currency')...[ListTile(title:const Text('Default currency'),subtitle:Text(data.isEmpty?'USD':data.first['value'] as String),onTap:() async {final v=await ask('Default currency','ISO currency code',initial:data.isEmpty?'USD':data.first['value'] as String);if(v!=null&&RegExp(r'^[A-Za-z]{3}$').hasMatch(v)){await pref('default_currency',v.toUpperCase());refresh();}}),ListTile(title:const Text('Manage currencies'),onTap:()=>go('currencies')),ListTile(title:const Text('Manage exchange rates'),onTap:()=>go('exchange_rates'))]
   else ...[if(data.isEmpty)Text('No ${sections[section]?.toLowerCase()??section} yet. Tap Add to create one.'),for(final x in data)if(section=='wallets')...[
    WalletFace(row:x),Wrap(spacing:8,children:[OutlinedButton.icon(onPressed:() async {await showRebalance(context,widget.repo,x);if(mounted)refresh();},icon:const Icon(Icons.balance),label:const Text('Rebalance')),TextButton.icon(onPressed:() async {await Navigator.push(context,MaterialPageRoute(builder:(_)=>WalletHistory(widget.repo,x['id'] as int)));if(mounted)refresh();},icon:const Icon(Icons.history),label:const Text('History'))]),Row(children:[Expanded(child:FilledButton.icon(onPressed:()=>fund(x),icon:const Icon(Icons.add),label:const Text('Add credit'))),const SizedBox(width:8),OutlinedButton.icon(onPressed:()=>wallet(x),icon:const Icon(Icons.edit),label:const Text('Edit'))]),TextButton.icon(onPressed:()=>deleteRow(x),icon:const Icon(Icons.delete_outline),label:const Text('Delete wallet')),const SizedBox(height:16)
   ]else Card(child:ListTile(title:Text(section=='projects'?projectLabel(x):section=='people'?contactLabel(x):'${x['name']}'),subtitle:Text(section=='projects'?'${projectWorkspace(x)} · ${x['lifehub_id']==null?'Local':switch(x['lifehub_status']){1=>'Completed',2=>'Removed in LifeHub',3=>'Workspace conflict',_=>'LifeHub linked'}}':'${x['project']??x['role']??x['workspace']??''}'),onTap:section=='projects'?()=>projectDetails(x):section=='reports'?()=>reportView(x):()=>editRow(x),trailing:section=='projects'&&x['lifehub_id']!=null?const Icon(Icons.link):PopupMenuButton<String>(onSelected:(v){if(v=='edit'){editRow(x);}else{deleteRow(x);}},itemBuilder:(_)=>const [PopupMenuItem(value:'edit',child:Text('Edit')),PopupMenuItem(value:'delete',child:Text('Delete'))])))]
  ]);
 }));
}
class WalletFace extends StatelessWidget {
 final Map<String,Object?> row;final bool hideBalance;
 const WalletFace({super.key,required this.row,this.hideBalance=false});
 @override Widget build(BuildContext context){final cover=row['cover'] as String?;return Container(height:170,decoration:BoxDecoration(gradient:LinearGradient(colors:[Color(row['color'] as int? ?? 0xff36248f),Color.lerp(Color(row['color'] as int? ?? 0xff36248f),Colors.black,.38)!],begin:Alignment.topLeft,end:Alignment.bottomRight),borderRadius:BorderRadius.circular(26),image:cover!=null&&File(cover).existsSync()?DecorationImage(image:FileImage(File(cover)),fit:BoxFit.cover,colorFilter:const ColorFilter.mode(Colors.black45,BlendMode.darken)):null),padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Row(children:[Expanded(child:Text('${row['name']} (${row['currency']})',maxLines:2,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white,fontSize:17))),const Icon(Icons.credit_card,color:Colors.white)]),Text('${row['company']??'Personal / unassigned'} · ${row['details']??''}',maxLines:2,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white70)),const Spacer(),Text(hideBalance?'••••':cash(row['balance_minor']),style:const TextStyle(fontSize:29,color:Colors.white,fontWeight:FontWeight.w600))]));}
}
class WalletStrip extends StatelessWidget {
 final SqliteRepository repo;final VoidCallback onOpen;
 const WalletStrip({super.key,required this.repo,required this.onOpen});
 @override Widget build(BuildContext context)=>FutureBuilder<List<Map<String,Object?>>>(future:repo.db.rawQuery('SELECT w.*,c.name AS company FROM wallets w LEFT JOIN companies c ON c.id=w.company_id ORDER BY w.sort_order,w.name'),builder:(context,s){final data=s.data??[];return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Row(children:[const Expanded(child:Text('My wallets',style:TextStyle(fontSize:20,fontWeight:FontWeight.bold))),TextButton(onPressed:onOpen,child:const Text('Show all'))]),if(data.isEmpty)OutlinedButton.icon(onPressed:onOpen,icon:const Icon(Icons.add),label:const Text('Create wallet'))else SizedBox(height:170,child:ListView.separated(scrollDirection:Axis.horizontal,itemCount:data.length,separatorBuilder:(_,i)=>const SizedBox(width:12),itemBuilder:(_,i)=>SizedBox(width:270,child:GestureDetector(onTap:onOpen,child:WalletFace(row:data[i])))))]);});
}
