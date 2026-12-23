import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:sqflite/sqflite.dart';
import 'store.dart';

/// LifeHub owns identity and metadata; local aliases remain stable foreign keys.
class ProjectCatalog {
  static const channel=MethodChannel('expensehub/project_catalog');
  static Future<int?>? _running;
  static Future<int?> sync(SqliteRepository repo) {
    final current=_running;
    if(current!=null)return current;
    final future=_sync(repo);
    _running=future;
    future.then<void>((_) {_running=null;},onError:(Object _,StackTrace __){_running=null;});
    return future;
  }
  static Future<int?> _sync(SqliteRepository repo) async {
    final response=await channel.invokeMapMethod<String,dynamic>('read');
    if(response==null)return null;
    return apply(repo.db,response['catalog'] as String,response['scope'] as String);
  }
  static Future<bool> openLifeHub([String? id,bool create=false]) async => await channel.invokeMethod<bool>('openLifeHub',{'projectId':id,'createProject':create})??false;
  static Future<String?> takeProject()=>channel.invokeMethod<String>('takeProject');
  static Future<int> apply(Database db,String raw,String scope) async {
    final payload=jsonDecode(raw) as Map;
    if(payload['format']!='LifeHub.projects'||payload['version']!=1||!['personal','work','all'].contains(scope))throw const FormatException('Unsupported project catalog');
    final source=payload['projects'];
    if(source is! List||source.length>10000)throw const FormatException('Invalid project catalog');
    final ids=<String>{};
    final incoming=<Map<String,dynamic>>[];
    for(final value in source){
      final p=Map<String,dynamic>.from(value as Map);
      final id=p['id'],title=p['title'],due=p['due'],legacy=p['legacy_name'];
      if(id is! String||!RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$').hasMatch(id)||!ids.add(id)||
         title is! String||title.trim().isEmpty||title.length>1000||!['personal','work'].contains(p['scope'])||p['done'] is! bool||
         (due!=null&&(due is! String||!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(due)||DateTime.tryParse(due)==null))||
         (legacy!=null&&(legacy is! String||legacy.length>1000)))throw const FormatException('Invalid project metadata');
      if(scope=='all'||p['scope']==scope)incoming.add(p);
    }
    return db.transaction((tx)async{
      final local=await tx.query('projects');
      final names=local.map((p)=>p['name'] as String).toSet();
      bool permitted(Map<String,Object?> p)=>scope=='all'||projectWorkspace(p)==scope;
      // Missing/deleted master projects retain all historical financial links.
      for(final p in local.where((p)=>p['lifehub_id']!=null&&permitted(p)&&!incoming.any((r)=>r['id']==p['lifehub_id']))){
        await tx.update('projects',{'lifehub_status':2},where:'name=?',whereArgs:[p['name']]);
      }
      final claimed=<String>{};
      for(final p in incoming){
        final id=p['id'] as String,title=(p['title'] as String).trim(),workspace=p['scope'] as String;
        final matches=local.where((r)=>r['lifehub_id']==id).toList();
        if(matches.isNotEmpty&&projectWorkspace(matches.single)!=workspace){
          // Never silently move a financial record between personal and work.
          await tx.update('projects',{'lifehub_status':3},where:'lifehub_id=?',whereArgs:[id]);continue;
        }
        final data=<String,Object?>{'lifehub_id':id,'lifehub_title':title,'lifehub_scope':workspace,'lifehub_due':p['due'],'lifehub_status':p['done']==true?1:0};
        // Only a user-selected legacy link can adopt a pre-existing financial project.
        final legacy=local.where((r)=>r['name']==p['legacy_name']&&r['lifehub_id']==null&&projectWorkspace(r)==workspace&&!claimed.contains(r['name'])).toList();
        if(matches.isNotEmpty){
          final current=matches.single;
          if(legacy.length==1 && current['name']!=legacy.single['name']){
            final alias=current['name'];
            bool used=false;
            for(final table in ['expenses','budgets','savings','reports','project_people']){
              if((await tx.query(table,where:'project=?',whereArgs:[alias],limit:1)).isNotEmpty){used=true;break;}
            }
            if(!used&&current['company_id']==null){
              await tx.delete('projects',where:'lifehub_id=?',whereArgs:[id]);
              final name=legacy.single['name'] as String;
              claimed.add(name);
              await tx.update('projects',data,where:'name=?',whereArgs:[name]);continue;
            }
          }
          await tx.update('projects',data,where:'lifehub_id=?',whereArgs:[id]);continue;
        }
        if(legacy.length==1){final name=legacy.single['name'] as String;claimed.add(name);await tx.update('projects',data,where:'name=?',whereArgs:[name]);continue;}
        var name=title;
        if(names.contains(name))name='$title · ${id.substring(0,8)}';
        for(var i=2;names.contains(name);i++){name='$title · ${id.substring(0,8)} ($i)';}
        names.add(name);
        await tx.insert('projects',{'name':name,...data});
      }
      return incoming.length;
    });
  }
}
