import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:sqflite/sqflite.dart';
import 'store.dart';

/// Each explicit link identifies a *single* occurrence, not a series. Preferences
/// are included in existing full backups, so no database migration is needed.
class LifeHubSchedule {
  static const channel=MethodChannel('expensehub/lifehub_schedule');
  static const prefix='lifehub_schedule:';
  static String key(Map<String,Object?> row,{bool actual=false}) =>
    '$prefix${jsonEncode([actual?'expense':'plan',row['id'].toString(),row[actual?'date':'due_date'],row['workspace']])}';
  static String token(){
    final random=Random.secure(),bytes=List<int>.generate(16,(_)=>random.nextInt(256));
    bytes[6]=(bytes[6]&15)|64;bytes[8]=(bytes[8]&63)|128;
    final s=bytes.map((b)=>b.toRadixString(16).padLeft(2,'0')).join();
    return '${s.substring(0,8)}-${s.substring(8,12)}-${s.substring(12,16)}-${s.substring(16,20)}-${s.substring(20)}';
  }
  static Future<String> request(SqliteRepository repo,Map<String,Object?> row,{bool actual=false}) =>
    repo.db.transaction((tx)async{
      final k=key(row,actual:actual);
      final existing=await tx.query('preferences',where:'key=?',whereArgs:[k]);
      if(existing.isNotEmpty)return existing.single['value'] as String;
      final id=token();
      await tx.insert('preferences',{'key':k,'value':id},conflictAlgorithm:ConflictAlgorithm.abort);
      return id;
    });
  static Future<bool> open(SqliteRepository repo,Map<String,Object?> row,{bool actual=false})async{
    final id=await request(repo,row,actual:actual);
    return await channel.invokeMethod<bool>('open',{'token':id,'scope':row['workspace']})??false;
  }
  static Future<Set<String>> linked(SqliteRepository repo)async{
    try{
      final raw=await channel.invokeMethod<String>('links');
      if(raw==null)return {};
      final payload=jsonDecode(raw) as Map;
      if(payload['format']!='LifeHub.expenseSchedule'||payload['version']!=1)return {};
      final tokens=(payload['tokens'] as List).whereType<String>().toSet();
      final rows=await repo.db.query('preferences',where:'key LIKE ?',whereArgs:['$prefix%']);
      return {for(final r in rows)if(tokens.contains(r['value']))r['key'] as String};
    }catch(_){return {};}
  }
  static Future<Map<String,Object?>?> incoming(SqliteRepository repo)async{
    final id=await channel.invokeMethod<String>('takeExpenseSchedule');
    if(id==null)return null;
    final rows=await repo.db.query('preferences',where:'key LIKE ? AND value=?',whereArgs:['$prefix%',id],limit:1);
    if(rows.isEmpty)return null;
    final a=jsonDecode((rows.single['key'] as String).substring(prefix.length)) as List;
    if(a.length!=4)return null;
    final actual=a[0]=='expense';
    final table=actual?'expenses':'planned_transactions',dateColumn=actual?'date':'due_date';
    final found=await repo.db.query(table,where:'id=? AND $dateColumn=? AND workspace=?',whereArgs:[a[1],a[2],a[3]],limit:1);
    if(found.isNotEmpty)return {'kind':a[0],'id':a[1],'day':a[2],'scope':a[3],'currency':found.single['currency']};
    if(!actual){
      final history=await repo.db.rawQuery("SELECT e.id,e.date,e.currency FROM planned_history h JOIN expenses e ON e.id=h.expense_id WHERE h.plan_id=? AND h.due_date=? AND e.workspace=?",[a[1],a[2],a[3]]);
      if(history.isNotEmpty)return {'kind':'expense','id':history.single['id'],'day':history.single['date'],'scope':a[3],'currency':history.single['currency']};
    }
    return {'kind':a[0],'id':a[1],'day':a[2],'scope':a[3]};
  }
}

Future<void> openExpenseSchedule(BuildContext context,SqliteRepository repo,Map<String,Object?> row,{bool actual=false})async{
  try{
    if(await LifeHubSchedule.open(repo,row,actual:actual))return;
    if(context.mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Plan saved. Install/update LifeHub and approve the matching workspace in Connected apps, then try linking again.')));
  }catch(_){
    if(context.mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Expense remains saved. LifeHub could not be opened; check companion authorization and try again.')));
  }
}
