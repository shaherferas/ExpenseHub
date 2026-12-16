import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'store.dart';

const sections=<String,String>{'profile':'My profile','companies':'Companies','wallets':'Wallets','projects':'Projects','reports':'Reports','people':'People','expense_types':'Expense types','currency':'Currency settings'};
String cash(Object? n)=>((n as num? ?? 0)/100).toStringAsFixed(2);
class Management extends StatefulWidget {
 final SqliteRepository repo;
 final String initialSection;
 const Management(this.repo,{super.key,this.initialSection='settings'});
 @override State<Management> createState()=>_ManagementState();
}
class _ManagementState extends State<Management> {
 late String section;
 Database get db=>widget.repo.db;
 @override void initState(){super.initState();section=widget.initialSection;}
 void refresh(){if(mounted)setState((){});}
 void msg(Object e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('$e')));}
 Future<void> go(String s) async {await Navigator.push(context,MaterialPageRoute(builder:(_)=>Management(widget.repo,initialSection:s)));refresh();}
 Future<String?> ask(String title,String label,{String initial='',bool number=false}) async {
  String v=initial;
  return showDialog<String>(context:context,builder:(c)=>AlertDialog(title:Text(title),content:TextFormField(initialValue:initial,autofocus:true,onChanged:(s)=>v=s,keyboardType:number?const TextInputType.numberWithOptions(decimal:true):TextInputType.text,decoration:InputDecoration(labelText:label)),actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(c,v.trim()),child:const Text('Save'))]));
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
  if(!mounted)return;
  String name=row?['name'] as String? ?? '', currency=row?['currency'] as String? ?? 'USD', details=row?['details'] as String? ?? '';
  int? company=row?['company_id'] as int?;
  String? cover=row?['cover'] as String?;
  int color=row?['color'] as int? ?? 0xff183b59;
  final ok=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,local)=>AlertDialog(title:Text(row==null?'Create wallet':'Design / edit wallet'),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
   TextFormField(initialValue:name,onChanged:(v)=>name=v,decoration:const InputDecoration(labelText:'Wallet name')),
   TextFormField(initialValue:currency,readOnly:row!=null,onChanged:(v)=>currency=v,decoration:const InputDecoration(labelText:'Currency (ISO code)')),
   DropdownButtonFormField<int>(value:company??0,decoration:const InputDecoration(labelText:'Company'),items:[const DropdownMenuItem(value:0,child:Text('Personal / no company')),for(final c in companies)DropdownMenuItem(value:c['id'] as int,child:Text(c['name'] as String))],onChanged:(v)=>local(()=>company=v==0?null:v)),
   TextFormField(initialValue:details,onChanged:(v)=>details=v,decoration:const InputDecoration(labelText:'Card details (no full card number)')),
   Wrap(children:[for(final c in [0xff183b59,0xff17665e,0xff604574,0xffa64c19])IconButton(onPressed:()=>local(()=>color=c),icon:Icon(color==c?Icons.check_circle:Icons.circle,color:Color(c)))]),
   if(cover!=null)Text(p.basename(cover!)),
   OutlinedButton.icon(onPressed:() async {try{final img=await ImagePicker().pickImage(source:ImageSource.gallery,maxWidth:1200);if(img==null)return;final dir=await getApplicationDocumentsDirectory();final path=await File(img.path).copy(p.join(dir.path,'wallet_${DateTime.now().microsecondsSinceEpoch}_${p.basename(img.path)}'));if(ctx.mounted)local(()=>cover=path.path);}catch(e){msg(e);}},icon:const Icon(Icons.image),label:const Text('Choose cover image')),
   if(cover!=null)TextButton(onPressed:()=>local(()=>cover=null),child:const Text('Remove cover'))
  ])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Save'))])));
  if(ok!=true)return;currency=currency.trim().toUpperCase();if(name.trim().isEmpty||!RegExp(r'^[A-Z]{3}$').hasMatch(currency)){msg('Enter a name and a 3-letter currency code');return;}
  final data={'name':name.trim(),'currency':currency,'details':details.trim(),'company_id':company,'color':color,'cover':cover};
  try{if(row==null){await db.insert('wallets',data);}else{await db.update('wallets',data,where:'id=?',whereArgs:[row['id']]);}refresh();}catch(e){msg(e);}
 }
 Future<void> project([Map<String,Object?>? row]) async {
  final companies=await db.query('companies');final people=await db.query('people');
  final links=row==null?<Map<String,Object?>>[]:await db.query('project_people',where:'project=?',whereArgs:[row['name']]);
  if(!mounted)return;
  if(companies.isEmpty||people.isEmpty){msg('Create a company and at least one person first');return;}
  String name=row?['name'] as String? ?? '';int? company=row?['company_id'] as int?;
  final selected=links.map((x)=>x['person_id'] as int).toSet();
  final ok=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,local)=>AlertDialog(title:Text(row==null?'Create project':'Assign company and people'),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[TextFormField(initialValue:name,readOnly:row!=null,onChanged:(v)=>name=v,decoration:const InputDecoration(labelText:'Project name')),DropdownButtonFormField<int>(value:company,decoration:const InputDecoration(labelText:'Company'),items:[for(final c in companies)DropdownMenuItem(value:c['id'] as int,child:Text(c['name'] as String))],onChanged:(v)=>local(()=>company=v)),const Text('Assign at least one person'),for(final x in people)CheckboxListTile(value:selected.contains(x['id']),title:Text(x['name'] as String),onChanged:(v)=>local((){if(v==true){selected.add(x['id'] as int);}else{selected.remove(x['id']);}}))])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Save'))])));
  if(ok!=true)return;if(name.trim().isEmpty||company==null||selected.isEmpty){msg('Name, company and at least one person are required');return;}name=name.trim();
  try{await db.transaction((tx) async {if(row==null){await tx.insert('projects',{'name':name,'company_id':company});}else{await tx.update('projects',{'company_id':company},where:'name=?',whereArgs:[name]);}await tx.delete('project_people',where:'project=?',whereArgs:[name]);for(final id in selected){await tx.insert('project_people',{'project':name,'person_id':id});}});refresh();}catch(e){msg(e);}
 }
 Future<void> report() async {
  final projects=await db.query('projects',orderBy:'name');if(!mounted)return;if(projects.isEmpty){msg('Create a project first');return;}
  String name='',project=projects.first['name'] as String;
  final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Create report'),content:Column(mainAxisSize:MainAxisSize.min,children:[TextField(onChanged:(v)=>name=v,decoration:const InputDecoration(labelText:'Report name')),DropdownButtonFormField<String>(value:project,decoration:const InputDecoration(labelText:'Project'),items:[for(final x in projects)DropdownMenuItem(value:x['name'] as String,child:Text(x['name'] as String))],onChanged:(v){if(v!=null)project=v;})]),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Create'))]));
  if(ok==true&&name.trim().isNotEmpty){try{await db.insert('reports',{'name':name.trim(),'project':project});refresh();}catch(e){msg(e);}}
 }
 Future<void> reportView(Map<String,Object?> row) async {
  final rows=await db.query('expenses',where:'report_id=?',whereArgs:[row['id']],orderBy:'date DESC');if(!mounted)return;
  final totals=<String,int>{};for(final x in rows){final c=x['currency'] as String;totals.update(c,(v)=>v+(x['amount_minor'] as int),ifAbsent:()=>x['amount_minor'] as int);}
  await Navigator.push(context,MaterialPageRoute(builder:(_)=>Scaffold(appBar:AppBar(title:Text(row['name'] as String)),body:ListView(padding:const EdgeInsets.all(16),children:[Text('Project: ${row['project']}'),for(final e in totals.entries)ListTile(title:Text(e.key),trailing:Text(cash(e.value))),if(rows.isEmpty)const Text('No expenses linked yet. Select this report in the expense editor.'),for(final x in rows)ListTile(title:Text(x['description'] as String),subtitle:Text(x['date'] as String),trailing:Text('${x['currency']} ${cash(x['amount_minor'])}'))]))));
 }
 Future<void> profile() async {
  final prefs={for(final x in await db.query('preferences'))x['key'] as String:x['value'] as String};final companies=await db.query('companies');final links=await db.query('profile_companies');
  if(!mounted)return;String name=prefs['profile_name']??'',email=prefs['profile_email']??'',phone=prefs['profile_phone']??'';final selected=links.map((x)=>x['company_id'] as int).toSet();
  final ok=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,local)=>AlertDialog(title:const Text('Create / edit profile'),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[TextFormField(initialValue:name,onChanged:(v)=>name=v,decoration:const InputDecoration(labelText:'Full name')),TextFormField(initialValue:email,onChanged:(v)=>email=v,keyboardType:TextInputType.emailAddress,decoration:const InputDecoration(labelText:'Email')),TextFormField(initialValue:phone,onChanged:(v)=>phone=v,keyboardType:TextInputType.phone,decoration:const InputDecoration(labelText:'Phone')),const Text('Companies (multiple selection)'),if(companies.isEmpty)const Text('Add companies in Settings first.'),for(final c in companies)CheckboxListTile(title:Text(c['name'] as String),value:selected.contains(c['id']),onChanged:(v)=>local((){if(v==true){selected.add(c['id'] as int);}else{selected.remove(c['id']);}}))])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Save'))])));
  if(ok!=true)return;if(name.trim().isEmpty){msg('Name is required');return;}
  try{await db.transaction((tx) async {for(final e in {'profile_name':name.trim(),'profile_email':email.trim(),'profile_phone':phone.trim()}.entries){await tx.insert('preferences',{'key':e.key,'value':e.value},conflictAlgorithm:ConflictAlgorithm.replace);}await tx.delete('profile_companies');for(final id in selected){await tx.insert('profile_companies',{'company_id':id});}});refresh();}catch(e){msg(e);}
 }
 Future<void> add() async {
  try{switch(section){case 'wallets':await wallet();return;case 'projects':await project();return;case 'reports':await report();return;case 'profile':await profile();return;}
  final name=await ask('Add ${sections[section]}','Name');if(name==null||name.isEmpty)return;
  if(section=='companies'){await db.insert(section,{'name':name});}
  if(section=='people'){final role=await ask('Person role','Role',initial:'Employee');if(role==null)return;await db.insert(section,{'name':name,'role':role});}
  if(section=='expense_types'){final ws=await ask('Workspace','work or personal',initial:'work');if(ws==null)return;if(!['work','personal'].contains(ws)){msg('Use work or personal');return;}await db.insert(section,{'name':name,'workspace':ws});}refresh();
  }catch(e){msg(e);}
 }
 Future<List<Map<String,Object?>>> rows() async {
  if(section=='wallets')return db.rawQuery('SELECT w.*,c.name AS company FROM wallets w LEFT JOIN companies c ON c.id=w.company_id ORDER BY w.name');
  if(section=='projects')return db.rawQuery('SELECT p.*,c.name AS company,(SELECT COUNT(*) FROM project_people pp WHERE pp.project=p.name) AS people_count FROM projects p LEFT JOIN companies c ON c.id=p.company_id ORDER BY p.name');
  if(section=='profile')return db.query('preferences',where:"key LIKE 'profile_%'");
  if(section=='currency')return db.query('preferences',where:"key='default_currency'");
  return db.query(section,orderBy:'name');
 }
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:Text(sections[section]??'Settings')),floatingActionButton:section=='settings'||section=='currency'?null:FloatingActionButton.extended(onPressed:add,icon:Icon(section=='profile'?Icons.edit:Icons.add),label:Text(section=='profile'?'Edit profile':'Add')),body:section=='settings'?ListView(children:[for(final e in sections.entries)ListTile(leading:Icon(e.key=='profile'?Icons.person:e.key=='wallets'?Icons.wallet:e.key=='reports'?Icons.summarize:Icons.settings_outlined),title:Text(e.value),trailing:const Icon(Icons.chevron_right),onTap:()=>go(e.key))]):FutureBuilder<List<Map<String,Object?>>>(future:rows(),builder:(ctx,s){
  if(s.hasError)return Center(child:Text('${s.error}'));if(!s.hasData)return const Center(child:CircularProgressIndicator());final data=s.data!;
  return ListView(padding:const EdgeInsets.fromLTRB(12,12,12,90),children:[
   if(section=='profile')...[for(final x in data)ListTile(title:Text((x['key'] as String).replaceFirst('profile_','')),subtitle:Text(x['value'] as String)),FilledButton.icon(onPressed:profile,icon:const Icon(Icons.person),label:Text(data.isEmpty?'Create profile':'Edit profile and companies'))]
   else if(section=='currency')...[ListTile(title:const Text('Default currency'),subtitle:Text(data.isEmpty?'USD':data.first['value'] as String),onTap:() async {final v=await ask('Default currency','ISO currency code',initial:data.isEmpty?'USD':data.first['value'] as String);if(v!=null&&RegExp(r'^[A-Za-z]{3}$').hasMatch(v)){await pref('default_currency',v.toUpperCase());refresh();}}),const Text('Exchange rate editing and conversion are not yet available.')]
   else ...[if(data.isEmpty)Text('No ${sections[section]?.toLowerCase()??section} yet. Tap Add to create one.'),for(final x in data)if(section=='wallets')...[
    WalletFace(row:x),Row(children:[Expanded(child:FilledButton.icon(onPressed:()=>fund(x),icon:const Icon(Icons.add),label:const Text('Add credit'))),const SizedBox(width:8),OutlinedButton.icon(onPressed:()=>wallet(x),icon:const Icon(Icons.edit),label:const Text('Edit'))]),const SizedBox(height:16)
   ]else Card(child:ListTile(title:Text('${x['name']}'),subtitle:Text(section=='projects'?'${x['company']??'No company'} · ${x['people_count']} people':'${x['project']??x['role']??x['workspace']??''}'),onTap:section=='projects'?()=>project(x):section=='reports'?()=>reportView(x):null,trailing:section=='projects'||section=='reports'?const Icon(Icons.chevron_right):null))]
  ]);
 }));
}
class WalletFace extends StatelessWidget {
 final Map<String,Object?> row;
 const WalletFace({super.key,required this.row});
 @override Widget build(BuildContext context){final cover=row['cover'] as String?;return Container(height:170,decoration:BoxDecoration(color:Color(row['color'] as int? ?? 0xff183b59),borderRadius:BorderRadius.circular(20),image:cover!=null&&File(cover).existsSync()?DecorationImage(image:FileImage(File(cover)),fit:BoxFit.cover,colorFilter:const ColorFilter.mode(Colors.black45,BlendMode.darken)):null),padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Row(children:[Expanded(child:Text('${row['name']} (${row['currency']})',maxLines:2,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white,fontSize:17))),const Icon(Icons.credit_card,color:Colors.white)]),Text('${row['company']??'Personal / unassigned'} · ${row['details']??''}',maxLines:2,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white70)),const Spacer(),Text(cash(row['balance_minor']),style:const TextStyle(fontSize:29,color:Colors.white,fontWeight:FontWeight.w600))]));}
}
class WalletStrip extends StatelessWidget {
 final SqliteRepository repo;final VoidCallback onOpen;
 const WalletStrip({super.key,required this.repo,required this.onOpen});
 @override Widget build(BuildContext context)=>FutureBuilder<List<Map<String,Object?>>>(future:repo.db.rawQuery('SELECT w.*,c.name AS company FROM wallets w LEFT JOIN companies c ON c.id=w.company_id ORDER BY w.name'),builder:(context,s){final data=s.data??[];return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Row(children:[const Expanded(child:Text('My wallets',style:TextStyle(fontSize:20,fontWeight:FontWeight.bold))),TextButton(onPressed:onOpen,child:const Text('Show all'))]),if(data.isEmpty)OutlinedButton.icon(onPressed:onOpen,icon:const Icon(Icons.add),label:const Text('Create wallet'))else SizedBox(height:170,child:ListView.separated(scrollDirection:Axis.horizontal,itemCount:data.length,separatorBuilder:(_,i)=>const SizedBox(width:12),itemBuilder:(_,i)=>SizedBox(width:270,child:GestureDetector(onTap:onOpen,child:WalletFace(row:data[i])))))]);});
}
