import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:expensehub/project_catalog.dart';
import 'package:expensehub/store.dart';

const id='12345678-1234-4234-8234-123456789abc';
const workId='22345678-1234-4234-8234-123456789abc';
String catalog(List<Map<String,Object?>> projects)=>jsonEncode({'format':'LifeHub.projects','version':1,'projects':projects});
Map<String,Object?> project(String id,String title,String scope,{String? legacy,bool done=false})=>{'id':id,'title':title,'scope':scope,'done':done,'due':'2027-01-31','legacy_name':legacy};
void main(){
  test('migration, explicit legacy adoption, rename, scope filtering and non-destructive deletion',()async{
    sqfliteFfiInit();
    final db=await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    try {
      await db.execute('CREATE TABLE projects(name TEXT PRIMARY KEY,company_id INTEGER)');
      await db.execute('CREATE TABLE savings(id INTEGER PRIMARY KEY,wallet_id INTEGER,amount_minor INTEGER)');
      await db.insert('projects',{'name':'Trip'});
      await db.insert('savings',{'wallet_id':1,'amount_minor':900});
      await SqliteRepository.upgrade9(db);
      expect((await db.query('savings')).single['project'],'');
      await db.update('savings',{'project':'Trip'});
      final initial=catalog([project(id,'Travel','personal',legacy:'Trip'),project(workId,'Site','work')]);
      expect(await ProjectCatalog.apply(db,initial,'personal'),1);
      expect((await db.query('projects')).single['lifehub_id'],id);
      expect((await db.query('projects')).single['name'],'Trip');
      expect(await ProjectCatalog.apply(db,initial,'all'),2);
      expect(await ProjectCatalog.apply(db,initial,'all'),2);
      expect(await db.query('projects'),hasLength(2));
      await ProjectCatalog.apply(db,catalog([project(id,'New travel name','personal',done:true)]),'personal');
      final rows=await db.query('projects',where:'lifehub_id=?',whereArgs:[id]);
      expect(rows.single['lifehub_title'],'New travel name');
      expect(rows.single['lifehub_status'],1);
      expect((await db.query('savings')).single['project'],'Trip');
      await ProjectCatalog.apply(db,catalog([]),'personal');
      expect((await db.query('projects',where:'lifehub_id=?',whereArgs:[id])).single['lifehub_status'],2);
      expect((await db.query('projects',where:'lifehub_id=?',whereArgs:[workId])).single['lifehub_status'],0);
      expect((await db.query('savings')).single['amount_minor'],900);
      await expectLater(ProjectCatalog.apply(db,catalog([project(id,'A','personal'),project(id,'B','personal')]),'all'),throwsFormatException);
      expect(await db.query('projects'),hasLength(2));
    }finally{await db.close();}
  });
}
