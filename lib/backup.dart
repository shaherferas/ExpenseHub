import 'monthly_budget.dart';
import 'assistant_snapshot.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'ivy_theme.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'store.dart';
import 'lifehub_bridge.dart';
import 'connect_settings.dart';
import 'backup_restore.dart';
import 'ai_report.dart';
import 'ai_report_page.dart';

Future<SecretKey> backupKey(String password,List<int> salt)=>Pbkdf2(macAlgorithm:Hmac.sha256(),iterations:210000,bits:256).deriveKey(secretKey:SecretKey(utf8.encode(password)),nonce:salt);
Future<Uint8List> encryptBackup(Map<String,Object?> args) async {
 final random=Random.secure();final salt=List<int>.generate(16,(_)=>random.nextInt(256));
 final algorithm=AesGcm.with256bits();final key=await backupKey(args['password'] as String,salt);
 final box=await algorithm.encrypt(utf8.encode(args['payload'] as String),secretKey:key);
 return Uint8List.fromList(utf8.encode(jsonEncode({'format':'ExpenseHub.encrypted','version':1,'salt':base64Encode(salt),'nonce':base64Encode(box.nonce),'ciphertext':base64Encode(box.cipherText),'mac':base64Encode(box.mac.bytes)})));
}
Future<String> decryptBackup(Map<String,Object?> args) async {
 final outer=jsonDecode(utf8.decode(args['bytes'] as Uint8List)) as Map;
 if(outer['format']!='ExpenseHub.encrypted'||outer['version']!=1)throw const FormatException('Unsupported backup format');
 final salt=base64Decode(outer['salt'] as String),nonce=base64Decode(outer['nonce'] as String),mac=base64Decode(outer['mac'] as String);
 if(salt.length!=16||nonce.length!=12||mac.length!=16)throw const FormatException('Invalid backup header');
 final key=await backupKey(args['password'] as String,salt);
 final plain=await AesGcm.with256bits().decrypt(SecretBox(base64Decode(outer['ciphertext'] as String),nonce:nonce,mac:Mac(mac)),secretKey:key);
 return utf8.decode(plain);
}
class BackupPage extends StatefulWidget {
 final SqliteRepository repo;
 const BackupPage(this.repo,{super.key});
 @override State<BackupPage> createState()=>_BackupPageState();
}
class _BackupPageState extends State<BackupPage>{
 bool busy=false;String status='';
 void update(String s){if(mounted)setState(()=>status=s);}
 Future<String?> password(bool exporting) async {
  String first='',second='';String? error;
  return showDialog<String>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,local)=>AlertDialog(scrollable:true,title:Text(exporting?'Protect your backup':'Unlock backup'),content:Column(mainAxisSize:MainAxisSize.min,children:[
   const Text('This is a separate backup password. Keep it safe; it cannot be recovered.'),
   IvyField(TextField(onTapOutside:(_)=>FocusManager.instance.primaryFocus?.unfocus(),obscureText:true,onChanged:(v)=>first=v,decoration:const InputDecoration(labelText:'Backup password'))),
   if(exporting)IvyField(TextField(onTapOutside:(_)=>FocusManager.instance.primaryFocus?.unfocus(),obscureText:true,onChanged:(v)=>second=v,decoration:const InputDecoration(labelText:'Confirm password'))),
   if(error!=null)Text(error!,style:TextStyle(color:Theme.of(ctx).colorScheme.error))
  ]),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),FilledButton(onPressed:(){if(first.isEmpty||(exporting&&(first.length<8||first!=second))){local(()=>error='Use at least 8 characters and matching passwords.');return;}Navigator.pop(ctx,first);},child:const Text('Continue'))])));
 }
 Future<void> run(Future<void> Function() task) async {
  if(busy)return;setState((){busy=true;status='Preparing…';});
  try{await task();}catch(e){update(e is SecretBoxAuthenticationError?'Wrong backup password or damaged backup.':e is FormatException?e.message:'Operation failed: $e');}finally{if(mounted)setState(()=>busy=false);}
 }
 Future<void> exportData() async {
  final pass=await password(true);if(pass==null||!mounted)return;
  await run(()async{
   final db=widget.repo.db;
   final tables=await db.transaction((tx)async{final result=<String,List<Map<String,Object?>>>{};for(final t in backupTables){result[t]=(await tx.query(t)).map((r)=>Map<String,Object?>.from(r)).toList();}return result;});
   final doc=await getApplicationDocumentsDirectory();final root=p.normalize(doc.path);
   final files=<String,Map<String,String>>{};final paths=<String,String>{};int total=0;
   Future<String> add(String path) async {
    if(paths.containsKey(path))return paths[path]!;
    if(!p.isWithin(root,p.normalize(path)))throw const FormatException('Attachment is outside the app storage directory.');
    final f=File(path);if(!await f.exists())throw FormatException('Missing attachment: ${p.basename(path)}');
    final n=await f.length();total+=n;if(total>maxBackupBytes)throw const FormatException('Attachments exceed the 100 MB backup limit.');
    final id='file_${files.length}';files[id]={'name':p.basename(path),'data':base64Encode(await f.readAsBytes())};paths[path]=id;return id;
   }
   for(final e in tables['expenses']!){final ids=<String>[];for(final path in (jsonDecode(e['attachments'] as String) as List)){ids.add(await add(path as String));}e['attachments']=jsonEncode(ids);}
   for(final w in tables['wallets']!){final cover=w['cover'] as String?;if(cover!=null)w['cover']=await add(cover);}
   update('Encrypting backup…');
   final payload=jsonEncode({'format':'ExpenseHub.data','schema':12,'created':DateTime.now().toUtc().toIso8601String(),'tables':tables,'files':files});
   final bytes=await compute(encryptBackup,{'payload':payload,'password':pass});
   if(bytes.length>maxBackupBytes)throw const FormatException('Backup exceeds the 100 MB file limit.');
   update('Choose where to save your backup.');
   final path=await FilePicker.platform.saveFile(dialogTitle:'Save ExpenseHub backup',fileName:'ExpenseHub-${DateTime.now().toIso8601String().substring(0,10)}.ehbackup',type:FileType.custom,allowedExtensions:['ehbackup'],bytes:bytes);
   update(path==null?'Export cancelled.':'Encrypted backup exported successfully.');
  });
 }
 Future<void> importData() async {
  final picked=await FilePicker.platform.pickFiles(type:FileType.any,withData:false);if(picked==null||!mounted)return;
  final file=picked.files.single;final path=file.path;if(path==null){update('Could not access selected file.');return;}if(file.size>maxBackupBytes){update('Backup exceeds the 100 MB file limit.');return;}
  final pass=await password(false);if(pass==null||!mounted)return;
  final confirmed=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(title:const Text('Replace all local financial data?'),content:const Text('Import replaces expenses, wallets, companies, reports, settings and attachments. It does not merge records. Export your current data first if you need to keep it. Your current login and device security settings stay unchanged.'),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Replace data'))]));
  if(confirmed!=true||!mounted)return;
  await run(()async{
   update('Verifying encrypted backup…');
   final input=File(path);if(await input.length()>maxBackupBytes)throw const FormatException('Backup exceeds the 100 MB file limit.');
   final text=await compute(decryptBackup,{'bytes':await input.readAsBytes(),'password':pass});
   final counts=await restoreExpenseBackup(widget.repo.db,text,await getApplicationDocumentsDirectory(),onProgress:update);
   update('Restore completed: ${counts.expenses} expenses, ${counts.wallets} wallets and ${counts.files} files. Return to Home to refresh.');
  });
 }
 Future<void> exportLifeHub() async {
  final scope=await showDialog<String>(context:context,builder:(c)=>SimpleDialog(title:const Text('Choose LifeHub workspace'),children:[
   for(final name in ['personal','work','all'])SimpleDialogOption(onPressed:()=>Navigator.pop(c,name),child:Text(name=='all'?'Both work and personal':name=='work'?'Work only':'Personal only'))]));
  if(scope==null||!mounted)return;
  final pass=await password(true);if(pass==null||!mounted)return;
  await run(()async{
   final source=await widget.repo.db.transaction((tx)async{
    final selected=<String,List<Map<String,Object?>>>{};
    final columns=<String,List<String>>{
     'expenses':['owner_id','workspace','currency','amount_minor','date','category','project'],
     'wallets':['id','name','currency','balance_minor','company_id'],
     'budgets':['name','workspace','currency','amount_minor','start_date','end_date','project'],
     'savings':['wallet_id','amount_minor','project'],
     'projects':['name','company_id','lifehub_id','lifehub_title','lifehub_scope','lifehub_status'],
     'pocket_money':['wallet_id','threshold_minor','enabled'],
     'planned_transactions':['enabled','workspace','name','direction','currency','amount_minor','due_date','recurrence'],
    };
    for(final e in columns.entries){selected[e.key]=await tx.query(e.key,columns:e.value);}
    return selected;
   });
   final now=DateTime.now();final snapshot=buildLifeHubSnapshot(source,scope,now.toUtc().toIso8601String());
   snapshot['monthly_budget']=await currentMonthlyBudgetProjections(widget.repo,now,scope:scope);
   final bytes=await compute(encryptBackup,{'payload':jsonEncode(snapshot),'password':pass});
   if(bytes.length>maxBackupBytes)throw const FormatException('Summary exceeds the file limit.');
   final path=await FilePicker.platform.saveFile(dialogTitle:'Save LifeHub summary',fileName:'ExpenseHub-LifeHub-$scope.lhfinance',type:FileType.custom,allowedExtensions:['lhfinance'],bytes:bytes);
   update(path==null?'Export cancelled.':'LifeHub financial summary exported. Import it from LifeHub.');
  });
 }
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Backup & restore')),body:ListView(padding:const EdgeInsets.all(20),children:[
 const Text('Full local data backup',style:TextStyle(fontSize:22,fontWeight:FontWeight.bold)),const SizedBox(height:8),
 const Text('Includes expenses, wallets, balance adjustments and funding, companies, projects, people, vendors, reports, currencies, exchange rates, budgets, savings, profile data, automations, notification history, pocket money, daily spending limits, monthly category budgets and calendars, planned transactions, conversation history, receipt attachments and wallet covers. Passwords, PINs, biometric settings and login tokens are not exported.'),
 const SizedBox(height:20),FilledButton.icon(onPressed:busy?null:exportData,icon:const Icon(Icons.file_upload_outlined),label:const Text('Export full backup')),OutlinedButton.icon(onPressed:busy?null:importData,icon:const Icon(Icons.file_download_outlined),label:const Text('Import full backup')),OutlinedButton.icon(onPressed:busy?null:()=>Navigator.push(context,MaterialPageRoute(builder:(_)=>AiReportPage(app:'ExpenseHub',details:'Include ledger descriptions, notes, people/vendor names, project and wallet labels, budget and planned transaction details.',buildReport:(full)=>expenseAiReport(widget.repo,full),buildContextSnapshot:()=>expenseAssistantSnapshot(widget.repo)))),icon:const Icon(Icons.auto_awesome_outlined),label:const Text('Export for ChatGPT / AI')),const Divider(),const Text('LifeHub integration (read-only summary)'),FilledButton.icon(onPressed:busy?null:()=>Navigator.push(context,MaterialPageRoute(builder:(_)=>const LifeHubSharingPage())),icon:const Icon(Icons.sync),label:const Text('LifeHub Connect · automatic sync')),OutlinedButton.icon(onPressed:busy?null:exportLifeHub,icon:const Icon(Icons.sync_alt),label:const Text('Export LifeHub summary')),if(busy)const LinearProgressIndicator(),if(status.isNotEmpty)Padding(padding:const EdgeInsets.only(top:16),child:Text(status)),const SizedBox(height:16),const Text('Backups are password-encrypted. Restore replaces current records; keep a separate backup before importing. Maximum backup file size: 100 MB.')
 ]));
}
