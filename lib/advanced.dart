import 'package:flutter/material.dart';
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
 final SqliteRepository repo;final String section;final String? projectFilter,projectScope;
 const FinancePage(this.repo,this.section,{super.key,this.projectFilter,this.projectScope});
 @override State<FinancePage> createState()=>_FinancePageState();
}
class _FinancePageState extends State<FinancePage>{
 Database get db=>widget.repo.db;
 String get section=>widget.section;
 void msg(Object e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('$e')));}
 void refresh(){if(mounted)setState((){});}
 Future<String?> ask(String label,{String initial=''})async{String v=initial;return showDialog<String>(context:context,builder:(c)=>AlertDialog(title:Text(label),content:TextFormField(onTapOutside:(_)=>FocusManager.instance.primaryFocus?.unfocus(),initialValue:initial,onChanged:(s)=>v=s,autofocus:false),actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(c,v.trim()),child:const Text('Save'))]));}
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
   Widget projectPicker(String scope,StateSetter local)=>DropdownButtonFormField<String>(key:ValueKey('project:$scope:$project'),value:projectOptions(scope).any((p)=>p['name']==project)?project:'',decoration:const InputDecoration(labelText:'Project (optional)'),items:[const DropdownMenuItem(value:'',child:Text('No project')),for(final p in projectOptions(scope))DropdownMenuItem(value:p['name'] as String,child:Text(projectLabel(p),overflow:TextOverflow.ellipsis))],onChanged:widget.projectFilter!=null?null:(v)=>local(()=>project=v??''));
   final ok=await showDialog<bool>(context:context,builder:(c)=>StatefulBuilder(builder:(c,local)=>AlertDialog(title:Text(row==null?'Create entry':'Edit entry'),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
   if(section!='exchange_rates')TextFormField(onTapOutside:(_)=>FocusManager.instance.primaryFocus?.unfocus(),initialValue:name,onChanged:(v)=>name=v,decoration:const InputDecoration(labelText:'Name')),
   if(section!='savings')DropdownButtonFormField<String>(value:currency,decoration:InputDecoration(labelText:section=='exchange_rates'?'Base currency':'Currency'),items:[for(final v in currencies)DropdownMenuItem(value:v,child:Text(v))],onChanged:(v)=>local(()=>currency=v!)),
   if(section=='exchange_rates')DropdownButtonFormField<String>(value:quote,decoration:const InputDecoration(labelText:'Quote currency'),items:[for(final v in currencies)DropdownMenuItem(value:v,child:Text(v))],onChanged:(v)=>local(()=>quote=v!)),
   if(section=='savings')...[DropdownButtonFormField<int>(value:wallet,decoration:const InputDecoration(labelText:'Source wallet'),items:[for(final w in eligibleWallets)DropdownMenuItem(value:w['id'] as int,child:Text('${w['name']} · ${w['currency']}'))],onChanged:(v)=>local((){wallet=v;if(widget.projectFilter==null&&!projectOptions(walletScope()).any((p)=>p['name']==project))project='';})),projectPicker(walletScope(),local)],
   TextFormField(onTapOutside:(_)=>FocusManager.instance.primaryFocus?.unfocus(),initialValue:amount,onChanged:(v)=>amount=v,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:InputDecoration(labelText:section=='exchange_rates'?'1 base = ? quote':'Amount')),
   ListTile(title:Text('${section=='budgets'?'Start':'Date'}: $date'),onTap:()async{final d=await showDatePicker(context:c,initialDate:DateTime.parse(date),firstDate:DateTime(2000),lastDate:DateTime(2100));if(d!=null&&c.mounted)local(()=>date=d.toIso8601String().substring(0,10));}),
   if(section=='budgets')...[ListTile(title:Text('End: $end'),onTap:()async{final d=await showDatePicker(context:c,initialDate:DateTime.parse(end),firstDate:DateTime(2000),lastDate:DateTime(2100));if(d!=null&&c.mounted)local(()=>end=d.toIso8601String().substring(0,10));}),DropdownButtonFormField<String>(value:workspace,items:const [DropdownMenuItem(value:'work',child:Text('Work')),DropdownMenuItem(value:'personal',child:Text('Personal'))],onChanged:widget.projectFilter!=null?null:(v)=>local((){workspace=v!;if(!projectOptions(workspace).any((p)=>p['name']==project))project='';})),projectPicker(workspace,local)]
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
   if(section=='currencies'){final v=row['code'];for(final t in ['wallets','expenses','budgets'])await guard('SELECT 1 FROM $t WHERE currency=? LIMIT 1',[v]);await guard('SELECT 1 FROM exchange_rates WHERE base=? OR quote=? LIMIT 1',[v,v]);await guard("SELECT 1 FROM preferences WHERE key='default_currency' AND value=?",[v]);if(v=='USD')throw StateError('USD is the fallback currency');await tx.delete(section,where:'code=?',whereArgs:[v]);}
   else if(section=='people_types'){await guard('SELECT 1 FROM people WHERE role=? LIMIT 1',[row['name']]);await tx.delete(section,where:'name=?',whereArgs:[row['name']]);}
   else if(section=='exchange_rates'){await tx.delete(section,where:'base=? AND quote=? AND date=?',whereArgs:[row['base'],row['quote'],row['date']]);}
   else{if(section=='vendors')await guard('SELECT 1 FROM expenses WHERE vendor_id=? LIMIT 1',[row['id']]);if(section=='savings')await tx.rawUpdate('UPDATE wallets SET balance_minor=balance_minor+? WHERE id=?',[row['amount_minor'],row['wallet_id']]);await tx.delete(section,where:'id=?',whereArgs:[row['id']]);}
  });refresh();}catch(e){msg(e);}
 }
 Future<List<Map<String,Object?>>> load()async{
  if(section=='savings')return db.rawQuery('SELECT s.*,w.name AS wallet,w.currency,COALESCE(p.lifehub_title,p.name) AS project_title FROM savings s JOIN wallets w ON w.id=s.wallet_id LEFT JOIN projects p ON p.name=s.project WHERE (? IS NULL OR s.project=?) ORDER BY date DESC',[widget.projectFilter,widget.projectFilter]);
  final rows=await db.query(section,where:section=='budgets'&&widget.projectFilter!=null?'project=?':null,whereArgs:section=='budgets'&&widget.projectFilter!=null?[widget.projectFilter]:null,orderBy:section=='currencies'?'code':section=='exchange_rates'?'date DESC':'name');
  if(section!='budgets')return rows;
  final result=<Map<String,Object?>>[];
  for(final b in rows){final expenses=await db.query('expenses',where:"workspace=? AND date>=? AND date<=? AND (?='' OR project=?)",whereArgs:[b['workspace'],b['start_date'],b['end_date'],b['project'],b['project']]);double used=0;int missing=0;for(final e in expenses){final v=await widget.repo.convertMinor(e['amount_minor'] as int,e['currency'] as String,b['currency'] as String,e['date'] as String);if(v==null){missing++;}else{used+=v;}}result.add({...b,'used':used,'missing':missing});}return result;
 }
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:Text({'currencies':'Currencies','exchange_rates':'Exchange rates','people_types':'People types','vendors':'Vendors','budgets':'Budgets','savings':'Savings'}[section]!)),floatingActionButton:FloatingActionButton.extended(onPressed:()=>edit(),icon:const Icon(Icons.add),label:const Text('Add')),body:FutureBuilder<List<Map<String,Object?>>>(future:load(),builder:(c,s){if(s.hasError)return Center(child:Text('${s.error}'));if(!s.hasData)return const Center(child:CircularProgressIndicator());return ListView(padding:const EdgeInsets.fromLTRB(12,12,12,90),children:[if(section=='exchange_rates')const Text('Enter dated rates: 1 base = rate × quote. Reports use the latest available rate on or before each expense date.'),if(section=='savings')const Text('Savings reserve money from a wallet without recording an expense. Deleting a saving releases its funds.'),if(s.data!.isEmpty)const Text('No entries. Tap Add.'),for(final x in s.data!)Card(child:ListTile(title:Text(section=='exchange_rates'?'${x['base']} → ${x['quote']}':section=='currencies'?'${x['code']} · ${x['name']}':section=='vendors'?contactLabel(x):'${x['name']}'),subtitle:Text(section=='exchange_rates'?'${x['date']} · ${x['rate']}':section=='budgets'?'${x['currency']} ${fmt((x['amount_minor'] as int)/100)} limit · ${fmt(x['used'] as num)} spent\n${x['missing']} missing rates · ${x['project']??''} · ${x['start_date']} to ${x['end_date']}':section=='savings'?'${x['currency']} ${fmt((x['amount_minor'] as int)/100)} · ${x['wallet']} · ${x['project_title']??'No project'}':(x['details']??'').toString()),onTap:()=>edit(x),trailing:IconButton(icon:const Icon(Icons.delete_outline),onPressed:()=>remove(x))))]);}));
}
class AnalyticsPage extends StatefulWidget{
 final SqliteRepository repo;final String? workspace;final int? reportId;final bool embedded;
 const AnalyticsPage(this.repo,{super.key,this.workspace,this.reportId,this.embedded=false});
 @override State<AnalyticsPage> createState()=>_AnalyticsPageState();
}
class _AnalyticsPageState extends State<AnalyticsPage>{
 String currency='USD',group='Category',from='2000-01-01',to=today(),workspaceFilter='';List<String> currencies=['USD'];bool ready=false;
 @override void initState(){super.initState();init();}
 Future<void> init()async{final db=widget.repo.db;final cs=(await db.query('currencies',orderBy:'code')).map((x)=>x['code'] as String).toList();final pref=await db.query('preferences',where:"key='default_currency'");if(mounted)setState((){currencies=cs.isEmpty?['USD']:cs;final d=pref.isEmpty?'USD':pref.first['value'] as String;currency=currencies.contains(d)?d:currencies.first;ready=true;});}
 Future<({Map<String,double> totals,int missing,int count})> load()async{
 final rows=await widget.repo.db.rawQuery("SELECT e.*,c.name AS company,w.name AS wallet,COALESCE(v.peoplehub_name,v.name) AS vendor FROM expenses e LEFT JOIN projects p ON p.name=e.project LEFT JOIN companies c ON c.id=p.company_id LEFT JOIN wallets w ON w.id=e.wallet_id LEFT JOIN vendors v ON v.id=e.vendor_id WHERE e.date>=? AND e.date<=? AND (? IS NULL OR e.workspace=?) AND (? IS NULL OR e.report_id=?)",[from,to,widget.workspace??(workspaceFilter.isEmpty?null:workspaceFilter),widget.workspace??(workspaceFilter.isEmpty?null:workspaceFilter),widget.reportId,widget.reportId]);
 final totals=<String,double>{};int missing=0;for(final e in rows){final amount=await widget.repo.convertMinor(e['amount_minor'] as int,e['currency'] as String,currency,e['date'] as String);if(amount==null){missing++;continue;}final key=(group=='Month'?(e['date'] as String).substring(0,7):group=='Company'?e['company']:group=='Project'?e['project']:group=='Wallet'?e['wallet']:group=='Vendor'?e['vendor']:e['category'])?.toString()??'Unassigned';totals.update(key.isEmpty?'Unassigned':key,(v)=>v+amount,ifAbsent:()=>amount);}return (totals:totals,missing:missing,count:rows.length);
 }
 Future<void> printChart(Map<String,double> data,int missing)async{final doc=pw.Document();final max=data.values.fold<double>(1,(a,b)=>a>b?a:b);doc.addPage(pw.MultiPage(build:(_)=>[pw.Text('ExpenseHub analytics',style:pw.TextStyle(fontSize:22,fontWeight:pw.FontWeight.bold)),pw.Text('$from to $to | $group | $currency'),pw.Text('Missing rates: $missing (excluded)'),pw.Divider(),for(final e in data.entries)pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[pw.Text('${e.key}: ${fmt(e.value)} $currency'),pw.Container(height:10,width:350*e.value/max,color:PdfColors.teal),pw.SizedBox(height:8)])]));await Printing.layoutPdf(onLayout:(_)=>doc.save(),name:'ExpenseHub-analytics.pdf');}
 @override Widget build(BuildContext context)=>Scaffold(appBar:widget.embedded?null:AppBar(title:const Text('Expense analytics')),body:!ready?const Center(child:CircularProgressIndicator()):ListView(padding:const EdgeInsets.all(16),children:[if(widget.workspace==null)DropdownButtonFormField<String>(value:workspaceFilter,decoration:const InputDecoration(labelText:'Workspace'),items:const [DropdownMenuItem(value:'',child:Text('All workspaces')),DropdownMenuItem(value:'work',child:Text('Work')),DropdownMenuItem(value:'personal',child:Text('Personal'))],onChanged:(v)=>setState(()=>workspaceFilter=v??'')),Wrap(spacing:8,children:[for(final days in [7,30,90,365])ActionChip(label:Text('Last $days days'),onPressed:()=>setState((){final now=DateTime.now();to=today();from=now.subtract(Duration(days:days-1)).toIso8601String().substring(0,10);}))]),DropdownButtonFormField<String>(value:currency,decoration:const InputDecoration(labelText:'Reporting currency'),items:[for(final c in currencies)DropdownMenuItem(value:c,child:Text(c))],onChanged:(v)=>setState(()=>currency=v!)),DropdownButtonFormField<String>(value:group,decoration:const InputDecoration(labelText:'Group by'),items:[for(final c in ['Category','Month','Company','Project','Wallet','Vendor'])DropdownMenuItem(value:c,child:Text(c))],onChanged:(v)=>setState(()=>group=v!)),ListTile(title:Text('$from — $to'),trailing:const Icon(Icons.date_range),onTap:()async{final d=await showDateRangePicker(context:context,firstDate:DateTime(2000),lastDate:DateTime(2100));if(d!=null&&mounted)setState((){from=d.start.toIso8601String().substring(0,10);to=d.end.toIso8601String().substring(0,10);});}),FutureBuilder<({Map<String,double> totals,int missing,int count})>(future:load(),builder:(context,s){if(s.hasError)return Text('${s.error}');if(!s.hasData)return const Center(child:CircularProgressIndicator());final d=s.data!,max=d.totals.values.fold<double>(1,(a,b)=>a>b?a:b);return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text('Total: $currency ${fmt(d.totals.values.fold<double>(0,(a,b)=>a+b))}',style:Theme.of(context).textTheme.headlineSmall),Text('${d.count} expenses · ${d.missing} missing rates (excluded)'),for(final e in d.totals.entries)...[const SizedBox(height:12),Text('${e.key}: ${fmt(e.value)}'),LinearProgressIndicator(value:e.value/max)],const SizedBox(height:20),FilledButton.icon(onPressed:()=>printChart(d.totals,d.missing),icon:const Icon(Icons.print),label:const Text('Print / save PDF'))]);})]));
}
