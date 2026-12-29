import 'monthly_budget_page.dart';
import 'package:flutter/material.dart';
import 'ivy_theme.dart';
import 'dart:math' as math;
import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'dart:typed_data';
import 'expense_filters.dart';
import 'wallet_adjustments.dart';
import 'cashflow.dart';
import 'package:sqflite/sqflite.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';
import 'store.dart';
import 'people_link.dart';
import 'people_sync.dart';

String fmt(num n)=>n.toStringAsFixed(2);
String today()=>DateTime.now().toIso8601String().substring(0,10);
Future<void> printReceipt(Map<String,Object?> r) async {
 final doc=pw.Document();
 doc.addPage(pw.Page(pageFormat:PdfPageFormat.a6,margin:const pw.EdgeInsets.all(18),build:(_)=>pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
 pw.Text('ExpenseHub',style:pw.TextStyle(fontSize:20,fontWeight:pw.FontWeight.bold)),pw.Text('Expense record (not a vendor tax invoice)'),pw.Divider(),
 for(final k in ['id','date','description','category','project','source','currency'])pw.Padding(padding:const pw.EdgeInsets.only(bottom:5),child:pw.Text('$k: ${r[k]??""}')),
 pw.Divider(),pw.Text('Total: ${r['currency']} ${fmt((r['amount_minor'] as int)/100)}',style:pw.TextStyle(fontSize:16,fontWeight:pw.FontWeight.bold)),pw.SizedBox(height:8),pw.Text('Notes: ${r['notes']??""}',maxLines:8)])));
 await Printing.layoutPdf(name:'ExpenseHub-receipt.pdf',onLayout:(_) => doc.save());
}
class FinancePage extends StatefulWidget {
 final SqliteRepository repo;final String section;final String? projectFilter,projectScope;final int? targetId;final bool showMonthlyLink;
 const FinancePage(this.repo,this.section,{super.key,this.projectFilter,this.projectScope,this.targetId,this.showMonthlyLink=true});
 @override State<FinancePage> createState()=>_FinancePageState();
}
class _FinancePageState extends State<FinancePage>{
 Database get db=>widget.repo.db;
 String get section=>widget.section;
 void msg(Object e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('$e')));}
 void refresh(){if(mounted)setState((){});}
 Future<String?> ask(String label,{String initial=''})async{String v=initial;return showDialog<String>(context:context,builder:(c)=>AlertDialog(scrollable:true,title:Text(label),content:IvyField(TextFormField(onTapOutside:(_)=>FocusManager.instance.primaryFocus?.unfocus(),initialValue:initial,onChanged:(s)=>v=s,autofocus:false)),actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(c,v.trim()),child:const Text('Save'))]));}
 Future<void> edit([Map<String,Object?>? row]) async {
  if(section=='vendors'&&(isManagedContact(row)||(row==null&&await pairedPeople()))){msg('Manage synced vendors in PeopleHub.');await openPeopleHub();return;}
  try{
   if(section=='currencies'){
    final code=row?['code'] as String? ?? (await ask('Currency code (3 letters)'))?.toUpperCase();
    if(code==null||!RegExp(r'^[A-Z]{3}$').hasMatch(code)){msg('Enter a three-letter currency code');return;}
    final name=await ask('Currency name',initial:row?['name'] as String? ?? code);if(name==null||name.isEmpty)return;
    if(row==null){await db.insert(section,{'code':code,'name':name});}else{await db.update(section,{'name':name},where:'code=?',whereArgs:[code]);}refresh();return;
   }
   if(section=='people_types'||section=='vendors'){
    final name=await ask('Name',initial:row?['name'] as String? ?? '');if(name==null||name.isEmpty)return;
    if(section=='people_types'){await db.transaction((tx)async{if(row==null){await tx.insert(section,{'name':name});}else{await tx.update(section,{'name':name},where:'name=?',whereArgs:[row['name']]);await tx.update('people',{'role':name},where:'role=?',whereArgs:[row['name']]);}});}else{final details=await ask('Vendor details',initial:row?['details'] as String? ?? '');if(details==null)return;final data={'name':name,'details':details};if(row==null){await db.insert(section,data);}else{await db.update(section,data,where:'id=?',whereArgs:[row['id']]);}}
    refresh();return;
   }
   final currencies=(await db.query('currencies',orderBy:'code')).map((x)=>x['code'] as String).toList();
   final wallets=await db.query('wallets',orderBy:'name');
   final projects=await db.query('projects',orderBy:'name');
   if(!mounted)return;
   if(currencies.isEmpty){msg('Create a currency first');return;}
   if(section=='savings'&&wallets.isEmpty){msg('Create a wallet first');return;}
   String name=row?['name'] as String? ?? '',amount=row==null?'':section=='exchange_rates'?' ${row['rate']}'.trim():fmt((row['amount_minor'] as int)/100);
   String currency=row?['currency'] as String? ?? row?['base'] as String? ?? currencies.first,quote=row?['quote'] as String? ?? currencies.last,date=row?['date'] as String? ?? row?['start_date'] as String? ?? today(),end=row?['end_date'] as String? ?? today(),workspace=row?['workspace'] as String? ?? widget.projectScope??'personal',project=row?['project'] as String? ?? widget.projectFilter??'';
   final eligibleWallets=wallets.where((w)=>widget.projectScope==null||(w['company_id']==null?'personal':'work')==widget.projectScope||w['id']==row?['wallet_id']).toList();
   int? wallet=row?['wallet_id'] as int? ?? (eligibleWallets.isEmpty?null:eligibleWallets.first['id'] as int);
   String walletScope()=>wallets.any((w)=>w['id']==wallet&&w['company_id']!=null)?'work':'personal';
   List<Map<String,Object?>> projectOptions(String scope)=>projects.where((p)=>projectWorkspace(p)==scope&&(projectActive(p)||p['name']==row?['project'])).toList();
   Widget projectPicker(String scope,StateSetter local)=>IvyField(DropdownButtonFormField<String>(isExpanded:true,key:ValueKey('project:$scope:$project'),value:projectOptions(scope).any((p)=>p['name']==project)?project:'',decoration:const InputDecoration(labelText:'Project (optional)'),items:[const DropdownMenuItem(value:'',child:Text('No project')),for(final p in projectOptions(scope))DropdownMenuItem(value:p['name'] as String,child:Text(projectLabel(p),overflow:TextOverflow.ellipsis))],onChanged:widget.projectFilter!=null?null:(v)=>local(()=>project=v??'')));
   final ok=await showDialog<bool>(context:context,builder:(c)=>StatefulBuilder(builder:(c,local)=>AlertDialog(title:Text(row==null?'Create entry':'Edit entry'),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
   if(section!='exchange_rates')IvyField(TextFormField(onTapOutside:(_)=>FocusManager.instance.primaryFocus?.unfocus(),initialValue:name,onChanged:(v)=>name=v,decoration:const InputDecoration(labelText:'Name'))),
   if(section!='savings')IvyField(DropdownButtonFormField<String>(isExpanded:true,value:currency,decoration:InputDecoration(labelText:section=='exchange_rates'?'Base currency':'Currency'),items:[for(final v in currencies)DropdownMenuItem(value:v,child:Text(v))],onChanged:(v)=>local(()=>currency=v!))),
   if(section=='exchange_rates')IvyField(DropdownButtonFormField<String>(isExpanded:true,value:quote,decoration:const InputDecoration(labelText:'Quote currency'),items:[for(final v in currencies)DropdownMenuItem(value:v,child:Text(v))],onChanged:(v)=>local(()=>quote=v!))),
   if(section=='savings')...[IvyField(DropdownButtonFormField<int>(isExpanded:true,value:wallet,decoration:const InputDecoration(labelText:'Source wallet'),items:[for(final w in eligibleWallets)DropdownMenuItem(value:w['id'] as int,child:Text('${w['name']} · ${w['currency']}'))],onChanged:(v)=>local((){wallet=v;if(widget.projectFilter==null&&!projectOptions(walletScope()).any((p)=>p['name']==project))project='';}))),projectPicker(walletScope(),local)],
   IvyField(TextFormField(onTapOutside:(_)=>FocusManager.instance.primaryFocus?.unfocus(),initialValue:amount,onChanged:(v)=>amount=v,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:InputDecoration(labelText:section=='exchange_rates'?'1 base = ? quote':'Amount'))),
   ListTile(title:Text('${section=='budgets'?'Start':'Date'}: $date'),onTap:()async{final d=await showDatePicker(context:c,initialDate:DateTime.parse(date),firstDate:DateTime(2000),lastDate:DateTime(2100));if(d!=null&&c.mounted)local(()=>date=d.toIso8601String().substring(0,10));}),
   if(section=='budgets')...[ListTile(title:Text('End: $end'),onTap:()async{final d=await showDatePicker(context:c,initialDate:DateTime.parse(end),firstDate:DateTime(2000),lastDate:DateTime(2100));if(d!=null&&c.mounted)local(()=>end=d.toIso8601String().substring(0,10));}),IvyField(DropdownButtonFormField<String>(isExpanded:true,value:workspace,items:const [DropdownMenuItem(value:'work',child:Text('Work')),DropdownMenuItem(value:'personal',child:Text('Personal'))],onChanged:widget.projectFilter!=null?null:(v)=>local((){workspace=v!;if(!projectOptions(workspace).any((p)=>p['name']==project))project='';}))),projectPicker(workspace,local)]
   ])),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Save'))])));
   if(ok!=true)return;final n=double.tryParse(amount);if(n==null||!n.isFinite||n<=0||n>1e12){msg('Enter a positive amount or rate');return;}
   if(section=='exchange_rates'){
    if(currency==quote){msg('Choose different currencies');return;}
    await db.transaction((tx)async{if(row!=null)await tx.delete(section,where:'base=? AND quote=? AND date=?',whereArgs:[row['base'],row['quote'],row['date']]);await tx.insert(section,{'base':currency,'quote':quote,'date':date,'rate':n});});
   }else{
    final minor=(n*100).round();if(name.trim().isEmpty||minor<=0){msg('Name and positive amount required');return;}
    if(section=='budgets'){if(project.isNotEmpty&&!projectOptions(workspace).any((p)=>p['name']==project)){msg('Select an active project in this workspace');return;}if(end.compareTo(date)<0){msg('End date must follow start date');return;}final values={'name':name.trim(),'workspace':workspace,'currency':currency,'amount_minor':minor,'start_date':date,'end_date':end,'project':project};await db.transaction((tx)async{
      if(project.isNotEmpty){final current=await tx.query('projects',where:'name=?',whereArgs:[project]);if(current.isEmpty||projectWorkspace(current.single)!=workspace||(!projectActive(current.single)&&row?['project']!=project))throw StateError('Project changed; select an active project in this workspace');}
      if(row==null){await tx.insert(section,values);}else{await tx.update(section,values,where:'id=?',whereArgs:[row['id']]);}
    });}
    if(section=='savings'){if(wallet==null){msg('Select a wallet');return;}if(project.isNotEmpty&&!projectOptions(walletScope()).any((p)=>p['name']==project)){msg('Select an active project in the wallet workspace');return;}await db.transaction((tx)async{if(project.isNotEmpty){final current=await tx.query('projects',where:'name=?',whereArgs:[project]);final selectedWallet=await tx.query('wallets',where:'id=?',whereArgs:[wallet]);if(current.isEmpty||selectedWallet.isEmpty||projectWorkspace(current.single)!=(selectedWallet.single['company_id']==null?'personal':'work')||(!projectActive(current.single)&&row?['project']!=project)||(current.single['company_id']!=null&&current.single['company_id']!=selectedWallet.single['company_id']))throw StateError('Project or wallet assignment changed; select a valid wallet and project');}if(row!=null)await tx.rawUpdate('UPDATE wallets SET balance_minor=balance_minor+? WHERE id=?',[row['amount_minor'],row['wallet_id']]);await tx.rawUpdate('UPDATE wallets SET balance_minor=balance_minor-? WHERE id=?',[minor,wallet]);final values={'name':name.trim(),'wallet_id':wallet,'amount_minor':minor,'date':date,'project':project};if(row==null){await tx.insert(section,values);}else{await tx.update(section,values,where:'id=?',whereArgs:[row['id']]);}});}
   }refresh();
  }catch(e){msg(e);}
 }
 Future<void> remove(Map<String,Object?> row)async{
  if(section=='vendors'&&isManagedContact(row)){msg('Archive this vendor in PeopleHub.');return;}
  final yes=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(title:const Text('Delete entry?'),content:const Text('Referenced records cannot be deleted.'),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Delete'))]));if(yes!=true)return;
  try{await db.transaction((tx)async{
   Future<void> guard(String sql,List<Object?> args)async{if((await tx.rawQuery(sql,args)).isNotEmpty)throw StateError('This entry is in use');}
   if(section=='currencies'){final v=row['code'];for(final t in ['wallets','expenses','budgets','monthly_plans'])await guard('SELECT 1 FROM $t WHERE currency=? LIMIT 1',[v]);await guard('SELECT 1 FROM exchange_rates WHERE base=? OR quote=? LIMIT 1',[v,v]);await guard("SELECT 1 FROM preferences WHERE key='default_currency' AND value=?",[v]);if(v=='USD')throw StateError('USD is the fallback currency');await tx.delete(section,where:'code=?',whereArgs:[v]);}
   else if(section=='people_types'){await guard('SELECT 1 FROM people WHERE role=? LIMIT 1',[row['name']]);await tx.delete(section,where:'name=?',whereArgs:[row['name']]);}
   else if(section=='exchange_rates'){await tx.delete(section,where:'base=? AND quote=? AND date=?',whereArgs:[row['base'],row['quote'],row['date']]);}
   else{if(section=='vendors')await guard('SELECT 1 FROM expenses WHERE vendor_id=? LIMIT 1',[row['id']]);if(section=='savings')await tx.rawUpdate('UPDATE wallets SET balance_minor=balance_minor+? WHERE id=?',[row['amount_minor'],row['wallet_id']]);await tx.delete(section,where:'id=?',whereArgs:[row['id']]);}
  });refresh();}catch(e){msg(e);}
 }
 Future<List<Map<String,Object?>>> load()async{
  if(section=='savings')return db.rawQuery('SELECT s.*,w.name AS wallet,w.currency,COALESCE(p.lifehub_title,p.name) AS project_title FROM savings s JOIN wallets w ON w.id=s.wallet_id LEFT JOIN projects p ON p.name=s.project WHERE (? IS NULL OR s.project=?) ORDER BY date DESC',[widget.projectFilter,widget.projectFilter]);
  final rows=await db.query(section,where:widget.targetId!=null?'id=?':section=='budgets'&&widget.projectFilter!=null?'project=?':null,whereArgs:widget.targetId!=null?[widget.targetId]:section=='budgets'&&widget.projectFilter!=null?[widget.projectFilter]:null,orderBy:section=='currencies'?'code':section=='exchange_rates'?'date DESC':'name');
  if(section!='budgets')return rows;
  final result=<Map<String,Object?>>[];
  for(final b in rows){final expenses=await db.query('expenses',where:"workspace=? AND date>=? AND date<=? AND (?='' OR project=?)",whereArgs:[b['workspace'],b['start_date'],b['end_date'],b['project'],b['project']]);double used=0;int missing=0;for(final e in expenses){final v=await widget.repo.convertMinor(e['amount_minor'] as int,e['currency'] as String,b['currency'] as String,e['date'] as String);if(v==null){missing++;}else{used+=v;}}result.add({...b,'used':used,'missing':missing});}return result;
 }
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:Text({'currencies':'Currencies','exchange_rates':'Exchange rates','people_types':'People types','vendors':'Vendors','budgets':'Budgets','savings':'Savings'}[section]!)),floatingActionButton:FloatingActionButton.extended(onPressed:()=>edit(),icon:const Icon(Icons.add),label:const Text('Add')),body:FutureBuilder<List<Map<String,Object?>>>(future:load(),builder:(c,s){if(s.hasError)return Center(child:Text('${s.error}'));if(!s.hasData)return const Center(child:CircularProgressIndicator());return ListView(padding:const EdgeInsets.fromLTRB(12,12,12,90),children:[if(section=='budgets'&&widget.projectFilter==null&&widget.targetId==null&&widget.showMonthlyLink)Card(child:ListTile(leading:const Icon(Icons.calendar_month),title:const Text('Monthly budget planner'),subtitle:const Text('Daily and weekly category limits, workdays and smart alerts'),trailing:const Icon(Icons.chevron_right),onTap:()=>Navigator.push(context,MaterialPageRoute(builder:(_)=>MonthlyBudgetPage(widget.repo))))),if(section=='exchange_rates')const Text('Enter dated rates: 1 base = rate × quote. Reports use the latest available rate on or before each expense date.'),if(section=='savings')const Text('Savings reserve money from a wallet without recording an expense. Deleting a saving releases its funds.'),if(s.data!.isEmpty)const Text('No entries. Tap Add.'),for(final x in s.data!)Card(child:ListTile(title:Text(section=='exchange_rates'?'${x['base']} → ${x['quote']}':section=='currencies'?'${x['code']} · ${x['name']}':section=='vendors'?contactLabel(x):'${x['name']}'),subtitle:Text(section=='exchange_rates'?'${x['date']} · ${x['rate']}':section=='budgets'?'${x['currency']} ${fmt((x['amount_minor'] as int)/100)} limit · ${fmt(x['used'] as num)} spent\n${x['missing']} missing rates · ${x['project']??''} · ${x['start_date']} to ${x['end_date']}':section=='savings'?'${x['currency']} ${fmt((x['amount_minor'] as int)/100)} · ${x['wallet']} · ${x['project_title']??'No project'}':(x['details']??'').toString()),onTap:()=>edit(x),trailing:IconButton(icon:const Icon(Icons.delete_outline),onPressed:()=>remove(x))))]);}));
}
class AnalyticsPage extends StatefulWidget{
 final SqliteRepository repo;final String? workspace;final int? reportId;final bool embedded;
 const AnalyticsPage(this.repo,{super.key,this.workspace,this.reportId,this.embedded=false});
 @override State<AnalyticsPage> createState()=>_AnalyticsPageState();
}
class _AnalyticsPageState extends State<AnalyticsPage>{
 String currency='USD',group='Category',from=DateTime(DateTime.now().year,DateTime.now().month,1).toIso8601String().substring(0,10),to=today(),workspaceFilter='';
 List<String> currencies=['USD'];bool ready=false;ExpenseFilter filter=const ExpenseFilter();
 late Future<AnalyticsResult> result;
 @override void initState(){super.initState();init();}
 Future<void> init()async{final db=widget.repo.db;final cs=(await db.query('currencies',orderBy:'code')).map((x)=>x['code'] as String).toList();final pref=await db.query('preferences',where:"key='default_currency'");if(mounted)setState((){currencies=cs.isEmpty?['USD']:cs;final d=pref.isEmpty?'USD':pref.first['value'] as String;currency=currencies.contains(d)?d:currencies.first;ready=true;result=load();});}
 void refresh(){if(mounted)setState(()=>result=load());}
 String key(Map<String,Object?> e,String grouping){final value=(switch(grouping){'Day'=>e['date'],'Month'=>(e['date'] as String).substring(0,7),'Company'=>e['company'],'Project'=>e['project_label'],'Wallet'=>e['wallet'],'Vendor'=>e['vendor'],'Person'=>e['person'],'Report'=>e['report'],_=>e['category']})?.toString()??'Unassigned';return value.isEmpty?'Unassigned':value;}
 Future<AnalyticsResult> load()async{
  final grouping=group,reporting=currency,start=from,end=to,applied=filter,scope=widget.workspace??(workspaceFilter.isEmpty?null:workspaceFilter);
  final all=await joinedExpenses(widget.repo,workspace:scope,from:start,to:end,reportId:widget.reportId);
  final rows=all.where(applied.matches).toList(),totals=<String,double>{},days=<String,double>{},native=<String,int>{},details=<String,List<Map<String,Object?>>>{};
  int missing=0;double grand=0;
  for(final e in rows){
    final c=e['currency'] as String,a=e['amount_minor'] as int;
    native.update(c,(v)=>v+a,ifAbsent:()=>a);
    final k=key(e,grouping);details.putIfAbsent(k,()=>[]).add(e);
    final amount=await widget.repo.convertMinor(a,c,reporting,e['date'] as String);
    if(amount==null){missing++;continue;}
    grand+=amount;totals.update(k,(v)=>v+amount,ifAbsent:()=>amount);
    days.update(e['date'] as String,(v)=>v+amount,ifAbsent:()=>amount);
  }
  final a=DateTime.parse(start),b=DateTime.parse(end);final count=DateTime.utc(b.year,b.month,b.day).difference(DateTime.utc(a.year,a.month,a.day)).inDays+1;
  final prevTo=DateTime(a.year,a.month,a.day-1).toIso8601String().substring(0,10),prevFrom=DateTime(a.year,a.month,a.day-count).toIso8601String().substring(0,10);
  final previous=(await joinedExpenses(widget.repo,workspace:scope,from:prevFrom,to:prevTo,reportId:widget.reportId)).where(applied.matches);
  double prior=0;int previousMissing=0;
  for(final e in previous){final x=await widget.repo.convertMinor(e['amount_minor'] as int,e['currency'] as String,reporting,e['date'] as String);if(x==null){previousMissing++;}else{prior+=x;}}
  return AnalyticsResult(totals,days,native,details,rows,missing,previousMissing,grand,prior,count);
 }
 Future<void> printChart(AnalyticsResult d)async{
   final doc=pw.Document();final max=d.totals.values.fold<double>(1,math.max);
   doc.addPage(pw.MultiPage(build:(_)=>[pw.Text('ExpenseHub analytics',style:pw.TextStyle(fontSize:22,fontWeight:pw.FontWeight.bold)),pw.Text('$from to $to | $group | $currency'),pw.Text('Filtered expenses: ${d.rows.length} · Missing exchange rates: ${d.missing} (excluded from converted totals)'),pw.Text('Total: $currency ${fmt(d.total)}'),pw.Divider(),for(final e in d.totals.entries)pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[pw.Text('${e.key}: ${fmt(e.value)} $currency'),pw.Container(height:10,width:350*e.value/max,color:PdfColors.teal),pw.SizedBox(height:8)])]));await Printing.layoutPdf(onLayout:(_)=>doc.save(),name:'ExpenseHub-analytics.pdf');
 }
 Future<void> exportCsv(AnalyticsResult d)async{
   String field(Object? value){var s=value?.toString()??'';if(RegExp(r'^[=+@-]').hasMatch(s))s="'$s";return '"${s.replaceAll('"','""')}"';}
   const keys=['date','workspace','description','currency','amount_minor','category','project_label','wallet','company','person','vendor','report'];
   final csv=[keys.map((k)=>k=='amount_minor'?'amount':k).join(','),for(final r in d.rows)keys.map((k)=>field(k=='amount_minor'?minorText(r[k] as int):r[k])).join(',')].join('\r\n');
   try{await FilePicker.platform.saveFile(dialogTitle:'Export filtered expenses',fileName:'ExpenseHub-expenses.csv',bytes:Uint8List.fromList(utf8.encode(csv)),type:FileType.custom,allowedExtensions:['csv']);}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('$e')));}
 }
 Future<void> savePreset()async{
   final db=widget.repo.db;
   await db.rawInsert("INSERT OR REPLACE INTO preferences(key,value) VALUES('analytics_filter_preset',?)",[jsonEncode({'values':filter.values.map((k,v)=>MapEntry(k,v.toList())),'keywords':filter.keywords,'exclude':filter.exclude,'attachment':filter.attachment,'minimum':filter.minimum,'maximum':filter.maximum,'group':group,'currency':currency})]);
   if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Filter preset saved')));
 }
 Future<void> restorePreset()async{
   final rows=await widget.repo.db.query('preferences',where:"key='analytics_filter_preset'");
   if(!mounted)return;
   if(rows.isEmpty){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('No saved preset')));return;}
   try{final d=jsonDecode(rows.first['value'] as String) as Map;final values=(d['values'] as Map).map((k,v)=>MapEntry(k as String,Set<String>.from(v as List)));
   setState((){filter=ExpenseFilter(values:values,keywords:d['keywords'] as String,exclude:d['exclude'] as String,attachment:d['attachment'] as String,minimum:d['minimum'] as String,maximum:d['maximum'] as String);if(currencies.contains(d['currency']))currency=d['currency'] as String;if(groups.contains(d['group']))group=d['group'] as String;result=load();});}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Saved preset is invalid')));}
 }
 static const groups=['Category','Day','Month','Company','Project','Wallet','Vendor','Person','Report'];
 void drill(String key,AnalyticsResult d){final rows=d.details[key]??[];showModalBottomSheet<void>(context:context,isScrollControlled:true,builder:(c)=>SafeArea(child:SizedBox(height:MediaQuery.sizeOf(c).height*.72,child:Column(children:[Padding(padding:const EdgeInsets.all(16),child:Text(key,style:Theme.of(c).textTheme.titleLarge)),Expanded(child:ListView(children:[for(final e in rows)ListTile(title:Text('${e['description']}'),subtitle:Text("${e['date']} · ${e['workspace']}"),trailing:Text("${e['currency']} ${minorText(e['amount_minor'] as int)}"))]))]))));}
 @override Widget build(BuildContext context){
   final cs=Theme.of(context).colorScheme;
   return Scaffold(appBar:widget.embedded?null:AppBar(title:const Text('Analytics'),actions:[PopupMenuButton<String>(onSelected:(v)=>v=='save'?savePreset():restorePreset(),itemBuilder:(_)=>const [PopupMenuItem(value:'save',child:Text('Save filter preset')),PopupMenuItem(value:'restore',child:Text('Load filter preset'))])]),body:!ready?const Center(child:CircularProgressIndicator()):ListView(padding:const EdgeInsets.all(18),children:[
     if(widget.workspace==null)IvyField(DropdownButtonFormField<String>(isExpanded:true,value:workspaceFilter,decoration:const InputDecoration(labelText:'Workspace'),items:const [DropdownMenuItem(value:'',child:Text('All workspaces')),DropdownMenuItem(value:'work',child:Text('Work')),DropdownMenuItem(value:'personal',child:Text('Personal'))],onChanged:(v){workspaceFilter=v??'';refresh();})),
     const SizedBox(height:10),Wrap(spacing:8,children:[for(final days in [1,7,30,90,365])ActionChip(label:Text(days==1?'Today':'Last $days days'),onPressed:(){final now=DateTime.now();to=today();from=DateTime(now.year,now.month,now.day-days+1).toIso8601String().substring(0,10);refresh();})]),
     Row(children:[Expanded(child:TextButton.icon(onPressed:()async{final d=await showDateRangePicker(context:context,firstDate:DateTime(2000),lastDate:DateTime(2100),initialDateRange:DateTimeRange(start:DateTime.parse(from),end:DateTime.parse(to)));if(d!=null&&mounted){from=d.start.toIso8601String().substring(0,10);to=d.end.toIso8601String().substring(0,10);refresh();}},icon:const Icon(Icons.date_range),label:Text('$from – $to'))),IconButton(tooltip:'Advanced filters',onPressed:()async{final f=await pickExpenseFilter(context,widget.repo,filter);if(f!=null&&mounted){filter=f;refresh();}},icon:Badge(label:Text('${filter.count}'),isLabelVisible:filter.count>0,child:const Icon(Icons.tune)))]),
     Row(children:[Expanded(child:IvyField(DropdownButtonFormField<String>(value:currency,isExpanded:true,decoration:const InputDecoration(labelText:'Currency'),items:[for(final c in currencies)DropdownMenuItem(value:c,child:Text(c))],onChanged:(v){currency=v!;refresh();}))),const SizedBox(width:10),Expanded(child:IvyField(DropdownButtonFormField<String>(value:group,isExpanded:true,decoration:const InputDecoration(labelText:'Group by'),items:[for(final c in groups)DropdownMenuItem(value:c,child:Text(c))],onChanged:(v){group=v!;refresh();})))]),
     const SizedBox(height:10),OutlinedButton.icon(onPressed:()=>Navigator.push(context,MaterialPageRoute(builder:(_)=>CashFlowPage(widget.repo))),icon:const Icon(Icons.account_balance_wallet_outlined),label:const Text('Wallet cash flow & forecast')),const SizedBox(height:18),FutureBuilder<AnalyticsResult>(future:result,builder:(context,s){
       if(s.hasError)return Text('${s.error}');if(s.connectionState!=ConnectionState.done||!s.hasData)return const Center(child:CircularProgressIndicator());
       final d=s.data!,entries=d.totals.entries.toList()..sort((a,b)=>b.value.compareTo(a.value));
       final max=entries.fold<double>(1,(v,e)=>math.max(v,e.value));
       final colors=[cs.primary,cs.secondary,const Color(0xff3193f5),const Color(0xfff57a3d),const Color(0xfff53d99),const Color(0xff8f4724)];
       return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Card(child:Padding(padding:const EdgeInsets.all(20),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[const Text('Recorded spending'),Text('$currency ${fmt(d.total)}',style:Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight:FontWeight.bold)),Text('${d.rows.length} transactions · ${d.missing} missing rates'),const SizedBox(height:12),Text('Daily average: $currency ${fmt(d.total/d.dayCount)}'),Text(d.previousMissing>0||d.missing>0?'Previous-period comparison incomplete (missing exchange rates)': 'Previous equal period: $currency ${fmt(d.previous)} (${d.total-d.previous>=0?'+':''}${fmt(d.total-d.previous)})')]))),
        const SizedBox(height:12),Text('Original currency totals',style:Theme.of(context).textTheme.titleMedium),for(final t in d.native.entries)ListTile(contentPadding:EdgeInsets.zero,title:Text(t.key),trailing:Text(minorText(t.value))),
        if(d.missing>0)Text('Missing rates are excluded only from the converted chart. Original currency totals include all matching expenses.',style:TextStyle(color:cs.error)),
        const SizedBox(height:14),Text('Spending by $group',style:Theme.of(context).textTheme.titleLarge),
        if(entries.isNotEmpty&&d.total>0)Center(child:SizedBox(width:210,height:210,child:CustomPaint(painter:_Donut(entries.map((e)=>e.value).toList(),colors,cs.surface),child:Center(child:Text('${d.totals.length}\ngroups',textAlign:TextAlign.center,style:Theme.of(context).textTheme.titleMedium))))),
        for(int i=0;i<entries.length;i++)InkWell(onTap:()=>drill(entries[i].key,d),child:Padding(padding:const EdgeInsets.symmetric(vertical:7),child:Column(children:[Row(children:[Icon(Icons.circle,size:12,color:colors[i%colors.length]),const SizedBox(width:8),Expanded(child:Text(entries[i].key)),Text(fmt(entries[i].value)),const Icon(Icons.chevron_right,size:16)]),const SizedBox(height:7),LinearProgressIndicator(value:entries[i].value/max,color:colors[i%colors.length])]))),
        if(entries.isEmpty)const Text('No matching converted expenses.'),
        for(final e in d.details.keys.where((k)=>!d.totals.containsKey(k)))ListTile(title:Text(e),subtitle:const Text('Missing conversion rates'),onTap:()=>drill(e,d),trailing:const Icon(Icons.chevron_right)),
        const Divider(),Text('Daily spending trend',style:Theme.of(context).textTheme.titleLarge),
        if(d.days.isNotEmpty)SizedBox(height:135,child:CustomPaint(painter:_Trend(d.days,from,to,cs.primary),size:Size.infinite)),
        const SizedBox(height:14),Wrap(spacing:8,runSpacing:8,children:[FilledButton.icon(onPressed:()=>printChart(d),icon:const Icon(Icons.picture_as_pdf),label:const Text('PDF report')),OutlinedButton.icon(onPressed:()=>exportCsv(d),icon:const Icon(Icons.download),label:const Text('CSV export'))])
       ]);
     })
   ]));
 }
}
class AnalyticsResult{
 final Map<String,double> totals,days;final Map<String,int> native;final Map<String,List<Map<String,Object?>>> details;final List<Map<String,Object?>> rows;
 final int missing,previousMissing,dayCount;final double total,previous;
 AnalyticsResult(this.totals,this.days,this.native,this.details,this.rows,this.missing,this.previousMissing,this.total,this.previous,this.dayCount);
}
class _Donut extends CustomPainter{
 final List<double> amounts;final List<Color> colors;final Color background;
 _Donut(this.amounts,this.colors,this.background);
 @override void paint(Canvas canvas,Size size){final total=amounts.fold<double>(0,(a,b)=>a+b);if(total<=0)return;final rect=Rect.fromCircle(center:size.center(Offset.zero),radius:math.min(size.width,size.height)/2-17);var start=-math.pi/2;for(int i=0;i<amounts.length;i++){final sweep=amounts[i]/total*2*math.pi;canvas.drawArc(rect,start,sweep,false,Paint()..color=colors[i%colors.length]..style=PaintingStyle.stroke..strokeWidth=29);start+=sweep;}}
 @override bool shouldRepaint(covariant _Donut oldDelegate)=>true;
}
class _Trend extends CustomPainter{
 final Map<String,double> days;final String from,to;final Color color;
 _Trend(this.days,this.from,this.to,this.color);
 @override void paint(Canvas canvas,Size size){
  final a=DateTime.parse(from),b=DateTime.parse(to),count=math.max(1,DateTime.utc(b.year,b.month,b.day).difference(DateTime.utc(a.year,a.month,a.day)).inDays+1),max=days.values.fold<double>(1,math.max);
  final width=size.width/count,p=Paint()..color=color;
  for(final e in days.entries){final d=DateTime.parse(e.key),i=DateTime.utc(d.year,d.month,d.day).difference(DateTime.utc(a.year,a.month,a.day)).inDays;final height=e.value/max*(size.height-10);canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(i*width,size.height-height,math.max(.5,width-1),height),const Radius.circular(3)),p);}
 }
 @override bool shouldRepaint(covariant _Trend oldDelegate)=>true;
}
