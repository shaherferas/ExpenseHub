import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'store.dart';
import 'lifehub_bridge.dart';
import 'connect_settings.dart';

// Stable, explicit whitelist. Auth secrets live separately in device secure storage.
const backupTables=['currencies','people_types','companies','people','vendors','expense_types','projects','wallets','profile_companies','preferences','project_people','reports','exchange_rates','budgets','wallet_funds','savings','expenses','wallet_transfers','automation_rules','smart_notifications','pocket_money','planned_transactions','planned_history','assistant_messages'];
const maxBackupBytes=100*1024*1024;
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
  return showDialog<String>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,local)=>AlertDialog(title:Text(exporting?'Protect your backup':'Unlock backup'),content:Column(mainAxisSize:MainAxisSize.min,children:[
   const Text('This is a separate backup password. Keep it safe; it cannot be recovered.'),
   TextField(onTapOutside:(_)=>FocusManager.instance.primaryFocus?.unfocus(),obscureText:true,onChanged:(v)=>first=v,decoration:const InputDecoration(labelText:'Backup password')),
   if(exporting)TextField(onTapOutside:(_)=>FocusManager.instance.primaryFocus?.unfocus(),obscureText:true,onChanged:(v)=>second=v,decoration:const InputDecoration(labelText:'Confirm password')),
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
   final payload=jsonEncode({'format':'ExpenseHub.data','schema':9,'created':DateTime.now().toUtc().toIso8601String(),'tables':tables,'files':files});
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
   final data=jsonDecode(text) as Map;
   if(data['format']!='ExpenseHub.data'||![5,6,7,8,9].contains(data['schema']))throw const FormatException('This backup requires a compatible ExpenseHub version.');
   final source=data['tables'] as Map,files=data['files'] as Map;
   if(data['schema']==5&&!source.containsKey('wallet_transfers'))source['wallet_transfers']=[];
   if(data['schema']==5||data['schema']==6){source['automation_rules']=[];source['smart_notifications']=[];}
   if((data['schema'] as int)<8){for(final t in ['pocket_money','planned_transactions','planned_history','assistant_messages']){source[t]=[];}}
   if((data['schema'] as int)<9){
     for(final row in source['projects'] as List){(row as Map).addAll({'lifehub_id':null,'lifehub_title':null,'lifehub_scope':null,'lifehub_due':null,'lifehub_status':0});}
     for(final row in source['savings'] as List){(row as Map)['project']='';}
   }
   if(source.length!=backupTables.length||!backupTables.every(source.containsKey))throw const FormatException('Backup is missing required tables.');
   final db=widget.repo.db;final tables=<String,List<Map<String,Object?>>>{};
   for(final t in backupTables){
    final cols=(await db.rawQuery('PRAGMA table_info($t)')).map((r)=>r['name'] as String).toSet();
    tables[t]=[for(final row in source[t] as List)Map<String,Object?>.from(row as Map)];
    for(final row in tables[t]!){if(row.keys.toSet().length!=cols.length||!cols.containsAll(row.keys)||row.values.any((v)=>v!=null&&v is! String&&v is! num))throw const FormatException('Invalid backup table structure.');}
   }
   final root=await getApplicationDocumentsDirectory();final dir=await Directory(p.join(root.path,'restored_${DateTime.now().microsecondsSinceEpoch}')).create();
   bool committed=false;
   try{
    final restored=<String,String>{};int total=0;
    for(final entry in files.entries){final id=entry.key as String;if(!RegExp(r'^file_[0-9]+$').hasMatch(id))throw const FormatException('Invalid attachment ID.');
     final f=entry.value as Map;final name=p.basename(f['name'] as String);if(name.isEmpty||name=='.'||name=='..')throw const FormatException('Invalid attachment name.');
     final bytes=base64Decode(f['data'] as String);total+=bytes.length;if(total>maxBackupBytes)throw const FormatException('Restored files exceed size limit.');
     final target=File(p.join(dir.path,'${id}_$name'));await target.writeAsBytes(bytes,flush:true);restored[id]=target.path;
    }
    String resolve(Object? id){final path=restored[id];if(path==null)throw const FormatException('Missing backup attachment.');return path;}
    for(final e in tables['expenses']!){e['attachments']=jsonEncode([for(final id in jsonDecode(e['attachments'] as String) as List)resolve(id)]);}
    for(final w in tables['wallets']!){if(w['cover']!=null)w['cover']=resolve(w['cover']);}
    update('Restoring database…');
    await db.transaction((tx)async{
     for(final t in backupTables.reversed){await tx.delete(t);}
     for(final t in backupTables){for(final row in tables[t]!){await tx.insert(t,row);}}
     final fk=await tx.rawQuery('PRAGMA foreign_key_check');if(fk.isNotEmpty)throw const FormatException('Backup contains invalid references.');
    });committed=true;
    update('Restore completed: ${tables['expenses']!.length} expenses, ${tables['wallets']!.length} wallets and ${files.length} files. Return to Home to refresh.');
   }finally{if(!committed&&await dir.exists())await dir.delete(recursive:true);}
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
   final snapshot=buildLifeHubSnapshot(source,scope,DateTime.now().toUtc().toIso8601String());
   final bytes=await compute(encryptBackup,{'payload':jsonEncode(snapshot),'password':pass});
   if(bytes.length>maxBackupBytes)throw const FormatException('Summary exceeds the file limit.');
   final path=await FilePicker.platform.saveFile(dialogTitle:'Save LifeHub summary',fileName:'ExpenseHub-LifeHub-$scope.lhfinance',type:FileType.custom,allowedExtensions:['lhfinance'],bytes:bytes);
   update(path==null?'Export cancelled.':'LifeHub financial summary exported. Import it from LifeHub.');
  });
 }
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Backup & restore')),body:ListView(padding:const EdgeInsets.all(20),children:[
 const Text('Full local data backup',style:TextStyle(fontSize:22,fontWeight:FontWeight.bold)),const SizedBox(height:8),
 const Text('Includes expenses, wallets and funding, companies, projects, people, vendors, reports, currencies, exchange rates, budgets, savings, profile data, automations, notification history, pocket money, planned transactions, conversation history, receipt attachments and wallet covers. Passwords, PINs, biometric settings and login tokens are not exported.'),
 const SizedBox(height:20),FilledButton.icon(onPressed:busy?null:exportData,icon:const Icon(Icons.file_upload_outlined),label:const Text('Export full backup')),OutlinedButton.icon(onPressed:busy?null:importData,icon:const Icon(Icons.file_download_outlined),label:const Text('Import full backup')),const Divider(),const Text('LifeHub integration (read-only summary)'),FilledButton.icon(onPressed:busy?null:()=>Navigator.push(context,MaterialPageRoute(builder:(_)=>const LifeHubSharingPage())),icon:const Icon(Icons.sync),label:const Text('LifeHub Connect · automatic sync')),OutlinedButton.icon(onPressed:busy?null:exportLifeHub,icon:const Icon(Icons.sync_alt),label:const Text('Export LifeHub summary')),if(busy)const LinearProgressIndicator(),if(status.isNotEmpty)Padding(padding:const EdgeInsets.only(top:16),child:Text(status)),const SizedBox(height:16),const Text('Backups are password-encrypted. Restore replaces current records; keep a separate backup before importing. Maximum backup file size: 100 MB.')
 ]));
}
