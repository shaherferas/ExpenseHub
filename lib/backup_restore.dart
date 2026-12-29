import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

// Stable, explicit whitelist. Auth secrets live separately in device secure storage.
const backupTables=['currencies','people_types','companies','people','vendors','expense_types','projects','wallets','profile_companies','preferences','project_people','reports','exchange_rates','budgets','wallet_funds','savings','expenses','wallet_transfers','automation_rules','smart_notifications','pocket_money','planned_transactions','planned_history','assistant_messages','wallet_adjustments','daily_limits','monthly_plans','monthly_categories','monthly_days'];
const maxBackupBytes=100*1024*1024;
/// Normalize decrypted backup rows into explicitly typed maps BEFORE adding
/// migration defaults. A raw Map.addAll can otherwise fail at runtime when
/// Dart infers a Map<dynamic,dynamic> for a decoded Map<String,dynamic>.
Future<({int expenses,int wallets,int files})> restoreExpenseBackup(
 Database db,String plaintext,Directory root,{void Function(String)? onProgress}
) async {
 final decoded=jsonDecode(plaintext);
 if(decoded is! Map||decoded['format']!='ExpenseHub.data'||![5,6,7,8,9,10,11,12].contains(decoded['schema'])||decoded['schema'] is! int){
  throw const FormatException('This backup requires a compatible ExpenseHub version.');
 }
 final schema=decoded['schema'] as int;
 final source=decoded['tables'],files=decoded['files'];
 if(source is! Map||files is! Map)throw const FormatException('Invalid backup data.');
 final tables=<String,List<Map<String,Object?>>>{};
 for(final entry in source.entries){
  final name=entry.key,records=entry.value;
  if(name is! String||!backupTables.contains(name)||records is! List)throw const FormatException('Invalid backup table structure.');
  final typedRows=<Map<String,Object?>>[];
  for(final value in records){
   if(value is! Map||value.keys.any((key)=>key is! String))throw const FormatException('Invalid backup row.');
   final row=Map<String,Object?>.from(value);
   if(row.values.any((v)=>v!=null&&v is! String&&v is! num))throw const FormatException('Invalid backup row value.');
   typedRows.add(row);
  }
  tables[name]=typedRows;
 }
 // Only add tables/columns absent from the source schema. Never discard an
 // existing record, including data present in a partially forward-compatible backup.
 if(schema<6)tables.putIfAbsent('wallet_transfers',()=>[]);
 if(schema<7){
  for(final name in ['automation_rules','smart_notifications']){tables.putIfAbsent(name,()=>[]);}
 }
 if(schema<8){
  for(final name in ['pocket_money','planned_transactions','planned_history','assistant_messages']){tables.putIfAbsent(name,()=>[]);}
 }
 if(schema<9){
  for(final row in tables['projects']??<Map<String,Object?>>[]){
   row.putIfAbsent('lifehub_id',()=>null);
   row.putIfAbsent('lifehub_title',()=>null);
   row.putIfAbsent('lifehub_scope',()=>null);
   row.putIfAbsent('lifehub_due',()=>null);
   row.putIfAbsent('lifehub_status',()=>0);
  }
  for(final row in tables['savings']??<Map<String,Object?>>[]){row.putIfAbsent('project',()=>'');}
 }
 if(schema<10){for(final table in ['people','vendors']){for(final row in tables[table]??<Map<String,Object?>>[]){row.putIfAbsent('peoplehub_id',()=>null);row.putIfAbsent('peoplehub_name',()=>null);row.putIfAbsent('peoplehub_archived',()=>0);}}}
 if(schema<11){
  for(final name in ['wallet_adjustments','daily_limits']){tables.putIfAbsent(name,()=>[]);}
  for(final row in tables['wallets']??<Map<String,Object?>>[]){row.putIfAbsent('excluded',()=>0);row.putIfAbsent('sort_order',()=>0);}
 }
 if(schema<12){for(final name in ['monthly_plans','monthly_categories','monthly_days']){tables.putIfAbsent(name,()=>[]);}}
 if(tables.length!=backupTables.length||!backupTables.every(tables.containsKey))throw const FormatException('Backup is missing required tables.');
 for(final name in backupTables){
  final cols=(await db.rawQuery('PRAGMA table_info($name)')).map((r)=>r['name'] as String).toSet();
  for(final row in tables[name]!){
   if(row.length!=cols.length||!cols.containsAll(row.keys))throw FormatException('Invalid backup table structure: $name.');
  }
 }

 // Stage all attachment files before modifying the database. A failed
 // validation or transaction must leave the previous workspace intact.
 final dir=await Directory(p.join(root.path,'restored_${DateTime.now().microsecondsSinceEpoch}')).create();
 bool committed=false;
 try{
  final restored=<String,String>{};int total=0;
  for(final entry in files.entries){
   final id=entry.key,f=entry.value;
   if(id is! String||!RegExp(r'^file_[0-9]+$').hasMatch(id))throw const FormatException('Invalid attachment ID.');
   if(f is! Map||f['name'] is! String||f['data'] is! String)throw const FormatException('Invalid attachment data.');
   final name=p.basename(f['name'] as String);
   if(name.isEmpty||name=='.'||name=='..')throw const FormatException('Invalid attachment name.');
   final bytes=base64Decode(f['data'] as String);total+=bytes.length;
   if(total>maxBackupBytes)throw const FormatException('Restored files exceed size limit.');
   final target=File(p.join(dir.path,'${id}_$name'));
   await target.writeAsBytes(bytes,flush:true);restored[id]=target.path;
  }
  String resolve(Object? id){
   final path=restored[id];if(path==null)throw const FormatException('Missing backup attachment.');return path;
  }
  for(final e in tables['expenses']!){
   final attachments=e['attachments'];
   if(attachments is! String)throw const FormatException('Invalid expense attachments.');
   final ids=jsonDecode(attachments);
   if(ids is! List)throw const FormatException('Invalid expense attachments.');
   e['attachments']=jsonEncode([for(final id in ids)resolve(id)]);
  }
  for(final w in tables['wallets']!){if(w['cover']!=null)w['cover']=resolve(w['cover']);}
  onProgress?.call('Restoring database…');
  await db.transaction((tx)async{
   for(final name in backupTables.reversed){await tx.delete(name);}
   for(final name in backupTables){for(final row in tables[name]!){if(name=='preferences'&&row['key']=='monthly_budget_projection_v1')continue;await tx.insert(name,row);}}
   final fk=await tx.rawQuery('PRAGMA foreign_key_check');
   if(fk.isNotEmpty)throw const FormatException('Backup contains invalid references.');
  });
  committed=true;
  return (expenses:tables['expenses']!.length,wallets:tables['wallets']!.length,files:restored.length);
 }finally{if(!committed&&await dir.exists())await dir.delete(recursive:true);}
}
