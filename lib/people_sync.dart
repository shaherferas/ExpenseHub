import 'dart:convert';
import 'package:sqflite/sqflite.dart';
import 'people_link.dart';
import 'store.dart';

bool contactActive(Map<String,Object?> row)=>row['peoplehub_archived']!=1;
String contactLabel(Map<String,Object?> row)=>'${row['peoplehub_name']??row['name']}${contactActive(row)?'':' (archived)'}';
bool isManagedContact(Map<String,Object?>? row)=>row?['peoplehub_id']!=null;
Future<bool> pairedPeople()async{try{return (await peopleStatus())['enabled']==true;}catch(_){return false;}}

int? legacyId(SharedContact contact,String table){
  final prefix='ExpenseHub:$table:';
  return contact.legacy?.startsWith(prefix)==true?int.tryParse(contact.legacy!.substring(prefix.length)):null;
}
Future<String> uniqueVendorName(DatabaseExecutor tx,String wanted,String id,int? localId)async{
  var name=wanted;var seq=0;
  while((await tx.query('vendors',where:'name=? AND (? IS NULL OR id<>?)',whereArgs:[name,localId,localId],limit:1)).isNotEmpty){
    name='$wanted [PH-${id.substring(0,8)}${seq==0?'':'-$seq'}]';seq++;
  }
  return name;
}
Future<void> applyPeopleCatalog(Database db,List<SharedContact> contacts)async{
  await db.transaction((tx)async{
    // Mark previously managed rows unavailable first, without deleting local IDs.
    for(final table in ['people','vendors'])await tx.update(table,{'peoplehub_archived':1},where:'peoplehub_id IS NOT NULL');
    for(final contact in contacts){
      for(final table in ['people','vendors']){
        final mapped=await tx.query(table,where:'peoplehub_id=?',whereArgs:[contact.id],limit:1);
        Map<String,Object?>? row=mapped.firstOrNull;
        final legacy=legacyId(contact,table);
        if(row==null&&legacy!=null){
          final existing=await tx.query(table,where:'id=? AND peoplehub_id IS NULL',whereArgs:[legacy],limit:1);
          row=existing.firstOrNull;
        }
        final allowed=table=='people'||contact.vendor;
        if(row==null&&(!allowed||contact.archived))continue;
        final inactive=contact.archived||!allowed;
        final localId=row?['id'] as int?;
        final role=contact.roles.where((r)=>r!='Person').firstOrNull??'Person';
        final data=<String,Object?>{'peoplehub_id':contact.id,'peoplehub_name':contact.name,'peoplehub_archived':inactive?1:0};
        if(table=='people'){
          data['name']=contact.name;data['role']=role;
          await tx.insert('people_types',{'name':role},conflictAlgorithm:ConflictAlgorithm.ignore);
        }else{
          // Vendor names have a legacy UNIQUE constraint. Keep a unique local alias
          // while displaying the authoritative PeopleHub name.
          data['name']=await uniqueVendorName(tx,contact.name,contact.id,localId);
        }
        if(localId==null){await tx.insert(table,data);}
        else{await tx.update(table,data,where:'id=?',whereArgs:[localId]);}
      }
    }
  });
}
Future<Map<String,Object?>> contactFinanceSummary(Database db,{bool includeExpenses=false})async{
 final rows=await db.rawQuery("""SELECT x.peoplehub_id AS contact_id,e.workspace,e.currency,SUM(e.amount_minor) AS amount_minor,COUNT(*) AS count
 FROM expenses e JOIN (
 SELECT ep.id AS expense_id,p.peoplehub_id AS peoplehub_id FROM expenses ep JOIN people p ON ep.person_id=p.id WHERE p.peoplehub_id IS NOT NULL
 UNION
 SELECT ev.id AS expense_id,v.peoplehub_id AS peoplehub_id FROM expenses ev JOIN vendors v ON ev.vendor_id=v.id WHERE v.peoplehub_id IS NOT NULL
 ) x ON x.expense_id=e.id WHERE e.owner_id='local' GROUP BY x.peoplehub_id,e.workspace,e.currency""");
 final expenses=includeExpenses?await db.rawQuery("""SELECT e.id,e.description,e.date,e.workspace,e.currency,e.amount_minor,
   p.peoplehub_id AS person_id,v.peoplehub_id AS vendor_id,
   (SELECT lifehub_id FROM projects WHERE name=e.project LIMIT 1) AS project_id
   FROM expenses e LEFT JOIN people p ON p.id=e.person_id LEFT JOIN vendors v ON v.id=e.vendor_id
   WHERE e.owner_id='local' ORDER BY e.date DESC,e.updated_at DESC LIMIT 5000"""):const <Map<String,Object?>>[];
 final payload=<String,Object?>{'format':'ExpenseHub.contactFinance','version':1,'generatedAt':DateTime.now().toUtc().toIso8601String(),'totals':rows};
 if(includeExpenses){
   final items=<Map<String,Object?>>[];
   var budget=3*1024*1024-utf8.encode(jsonEncode(payload)).length-128;
   bool goodId(Object? id)=>id is String&&RegExp(r'^[a-zA-Z0-9_-]{1,100}$').hasMatch(id);
   for(final row in expenses){
     if(!goodId(row['id'])||!['personal','work'].contains(row['workspace'])||DateTime.tryParse(row['date'].toString())==null||
       !RegExp(r'^[A-Z]{3}$').hasMatch(row['currency'].toString())||(row['amount_minor'] as int)<0)continue;
     final description=row['description'].toString();
     final item=<String,Object?>{...row,'description':String.fromCharCodes(description.runes.take(150)),
       for(final key in ['person_id','vendor_id','project_id'])key:goodId(row[key])?row[key]:null};
     final size=utf8.encode(jsonEncode(item)).length+1;
     if(size>budget)break;
     items.add(item);budget-=size;
   }
   payload['expenses']=items;
 }
 return payload;
}
bool syncingPeople=false;
Future<int?> syncExpensePeople(SqliteRepository repo)async{
 if(syncingPeople)return null;syncingPeople=true;
 try{
  final status=await peopleStatus();if(status['enabled']!=true)return null;
  if(status['share']==true){try{await publishPeopleSummary(await contactFinanceSummary(repo.db,includeExpenses:status['shareExpenses']==true));}catch(_){}}
  final contacts=await pullPeople();if(contacts==null)return null;
  await applyPeopleCatalog(repo.db,contacts);
  if(status['share']==true){try{await publishPeopleSummary(await contactFinanceSummary(repo.db,includeExpenses:status['shareExpenses']==true));}catch(_){}}
  return contacts.length;
 }finally{syncingPeople=false;}
}
