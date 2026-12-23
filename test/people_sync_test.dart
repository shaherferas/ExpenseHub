import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:expensehub/people_link.dart';
import 'package:expensehub/people_sync.dart';
import 'backup_restore_test.dart' show databaseAt;

void main(){
 sqfliteFfiInit();
 test('legacy IDs, duplicate names, archived selections and per-contact deduplication',()async{
   final db=await databaseAt(10);
   try{
     await db.insert('people',{'id':7,'name':'Old contact','role':'Other'});
     await db.insert('vendors',{'id':9,'name':'Supplier'});
     const a='12345678-1234-4234-8234-123456789abc',b='22345678-1234-4234-8234-123456789abc';
     final c=SharedContact(a,'Supplier',['Vendor'],false,'2026-12-22T00:00:00Z','ExpenseHub:people:7');
     final d=SharedContact(b,'Supplier',['Vendor'],false,'2026-12-22T00:00:00Z','ExpenseHub:vendors:9');
     await applyPeopleCatalog(db,[c,d]);await applyPeopleCatalog(db,[c,d]);
     expect((await db.query('people',where:'id=7')).single['peoplehub_id'],a);
     expect((await db.query('vendors',where:'id=9')).single['peoplehub_id'],b);
     final v=(await db.query('vendors',where:'peoplehub_id=?',whereArgs:[a])).single;
     await db.insert('expenses',{'id':'expense','workspace':'personal','description':'Material','amount_minor':400,'currency':'USD','category':'Other','project':'','source':'Cash','date':'2026-12-22','notes':'','updated_at':'2026-12-22','person_id':7,'vendor_id':v['id']});
     final summary=await contactFinanceSummary(db);
     final items=summary['totals'] as List;
     expect(items.single['amount_minor'],400);expect(items.single['count'],1);
     expect(summary.containsKey('expenses'),isFalse);
     final detailed=await contactFinanceSummary(db,includeExpenses:true);
     final item=(detailed['expenses'] as List).single as Map;
     expect(item['id'],'expense');expect(item['person_id'],a);expect(item['vendor_id'],a);
     expect(item.containsKey('notes'),isFalse);expect(item.containsKey('wallet_id'),isFalse);
     await applyPeopleCatalog(db,[SharedContact(a,'Renamed supplier',['Vendor'],true,'2026-12-23T00:00:00Z',c.legacy)]);
     expect((await db.query('people',where:'id=7')).single['peoplehub_archived'],1);
     expect((await db.query('expenses')).single['person_id'],7);
     expect(await db.query('vendors'),hasLength(2));
   }finally{await db.close();}
 });
}
