import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

String projectWorkspace(Map<String,Object?> p) => (p['lifehub_scope'] as String?) ?? (p['company_id']==null?'personal':'work');
String projectLabel(Map<String,Object?> p) => (p['lifehub_title'] as String?) ?? p['name'] as String;
bool projectActive(Map<String,Object?> p) => p['lifehub_status']==null||p['lifehub_status']==0;
abstract interface class ExpenseRepository {
  Future<List<Map<String,Object?>>> list(String workspace);
  Future<void> save(Map<String,Object?> expense);
  Future<void> remove(String id);
  Future<List<String>> projects();
  Future<void> addProject(String name);
}
abstract interface class ErpAdapter {
  Future<void> exportExpense(Map<String,Object?> expense);
}
class SqliteRepository implements ExpenseRepository {
  final Database db;
  SqliteRepository(this.db);
  static Future<SqliteRepository> open() async {
    if (Platform.isWindows || Platform.isLinux) { sqfliteFfiInit(); databaseFactory = databaseFactoryFfi; }
    final db = await openDatabase(p.join(await getDatabasesPath(),'expensehub.db'), version:12,onUpgrade:(db,old,v) async { if(old<2) await upgrade(db); if(old<3) await upgrade3(db); if(old<4) await upgrade4(db); if(old<5) await upgrade5(db); if(old<6) await upgrade6(db); if(old<7) await upgrade7(db); if(old<8) await upgrade8(db); if(old<9) await upgrade9(db); if(old<10) await upgrade10(db); if(old<11) await upgrade11(db); if(old<12) await upgrade12(db); },onCreate:(db,v) async {
      await db.execute("CREATE TABLE expenses(id TEXT PRIMARY KEY, workspace TEXT NOT NULL, owner_id TEXT NOT NULL DEFAULT 'local', description TEXT NOT NULL, amount_minor INTEGER NOT NULL CHECK(amount_minor > 0), currency TEXT NOT NULL, category TEXT NOT NULL, project TEXT NOT NULL, source TEXT NOT NULL, date TEXT NOT NULL, notes TEXT NOT NULL, updated_at TEXT NOT NULL)");
      await db.execute('CREATE TABLE projects(name TEXT PRIMARY KEY)');
      await db.execute('CREATE INDEX expense_workspace_date ON expenses(workspace,date)'); await upgrade(db); await upgrade3(db); await upgrade4(db); await upgrade5(db); await upgrade6(db); await upgrade7(db); await upgrade8(db); await upgrade9(db); await upgrade10(db); await upgrade11(db); await upgrade12(db);
    });
    return SqliteRepository(db);
  }
  static Future<void> upgrade(Database db) async {
    await db.execute("CREATE TABLE wallets(id INTEGER PRIMARY KEY, name TEXT NOT NULL, currency TEXT NOT NULL, balance_minor INTEGER NOT NULL DEFAULT 0)");
    await db.execute("CREATE TABLE wallet_funds(id INTEGER PRIMARY KEY, wallet_id INTEGER NOT NULL, amount_minor INTEGER NOT NULL, date TEXT NOT NULL)");
    await db.execute("CREATE TABLE people(id INTEGER PRIMARY KEY, name TEXT NOT NULL, role TEXT NOT NULL)");
    await db.execute("CREATE TABLE expense_types(name TEXT NOT NULL, workspace TEXT NOT NULL, PRIMARY KEY(name,workspace))");
    await db.execute("CREATE TABLE project_people(project TEXT NOT NULL, person_id INTEGER NOT NULL, PRIMARY KEY(project,person_id))");
    await db.execute("ALTER TABLE expenses ADD COLUMN wallet_id INTEGER");
    await db.execute("ALTER TABLE expenses ADD COLUMN person_id INTEGER");
    await db.execute("ALTER TABLE expenses ADD COLUMN attachments TEXT NOT NULL DEFAULT '[]'");
  }
  static Future<void> upgrade3(Database db) async {
    await db.execute("CREATE TABLE companies(id INTEGER PRIMARY KEY, name TEXT NOT NULL UNIQUE)");
    await db.execute("CREATE TABLE profile_companies(company_id INTEGER PRIMARY KEY)");
    await db.execute("CREATE TABLE preferences(key TEXT PRIMARY KEY, value TEXT NOT NULL)");
    await db.execute("CREATE TABLE exchange_rates(base TEXT NOT NULL, quote TEXT NOT NULL, date TEXT NOT NULL, rate REAL NOT NULL CHECK(rate>0), PRIMARY KEY(base,quote,date))");
    await db.execute("CREATE TABLE reports(id INTEGER PRIMARY KEY, name TEXT NOT NULL, project TEXT NOT NULL)");
    await db.execute("ALTER TABLE projects ADD COLUMN company_id INTEGER");
    await db.execute("ALTER TABLE expenses ADD COLUMN report_id INTEGER");
    await db.execute("ALTER TABLE wallets ADD COLUMN cover TEXT");
    await db.execute("ALTER TABLE wallets ADD COLUMN details TEXT NOT NULL DEFAULT ''");
    await db.execute("ALTER TABLE wallets ADD COLUMN color INTEGER NOT NULL DEFAULT 4279778137");
  }
  static Future<void> upgrade4(Database db) async {
    await db.execute("ALTER TABLE wallets ADD COLUMN company_id INTEGER REFERENCES companies(id)");
  }
  static Future<void> upgrade5(Database db) async {
    await db.execute("CREATE TABLE currencies(code TEXT PRIMARY KEY, name TEXT NOT NULL)");
    for(final c in ['USD','SYP','EUR','TRY','AED']){await db.insert('currencies',{'code':c,'name':c});}
    await db.execute("INSERT OR IGNORE INTO currencies(code,name) SELECT DISTINCT currency,currency FROM wallets");
    await db.execute("INSERT OR IGNORE INTO currencies(code,name) SELECT DISTINCT currency,currency FROM expenses");
    await db.execute("INSERT OR IGNORE INTO currencies(code,name) SELECT value,value FROM preferences WHERE key='default_currency'");
    await db.execute("CREATE TABLE people_types(name TEXT PRIMARY KEY)");
    for(final t in ['Employee','Supplier','Contractor','Client','Other']){await db.insert('people_types',{'name':t});}
    await db.execute("INSERT OR IGNORE INTO people_types(name) SELECT DISTINCT role FROM people");
    await db.execute("CREATE TABLE vendors(id INTEGER PRIMARY KEY,name TEXT NOT NULL UNIQUE,details TEXT NOT NULL DEFAULT '')");
    await db.execute("ALTER TABLE expenses ADD COLUMN vendor_id INTEGER");
    await db.execute("CREATE TABLE budgets(id INTEGER PRIMARY KEY,name TEXT NOT NULL,workspace TEXT NOT NULL,currency TEXT NOT NULL,amount_minor INTEGER NOT NULL CHECK(amount_minor>0),start_date TEXT NOT NULL,end_date TEXT NOT NULL,project TEXT NOT NULL DEFAULT '')");
    await db.execute("CREATE TABLE savings(id INTEGER PRIMARY KEY,name TEXT NOT NULL,wallet_id INTEGER NOT NULL,amount_minor INTEGER NOT NULL CHECK(amount_minor>0),date TEXT NOT NULL)");
    for(final e in {'work':['Materials','Civil works','Transport','Labor','Equipment','Food','Other'],'personal':['Food','Transport','Bills','Shopping','Health','Other']}.entries){for(final n in e.value){await db.insert('expense_types',{'name':n,'workspace':e.key},conflictAlgorithm:ConflictAlgorithm.ignore);}}
    await db.execute("INSERT OR IGNORE INTO expense_types(name,workspace) SELECT DISTINCT category,workspace FROM expenses");
  }
  static Future<void> upgrade6(Database db) async {
    await db.execute("CREATE TABLE wallet_transfers(id INTEGER PRIMARY KEY, from_wallet INTEGER NOT NULL REFERENCES wallets(id), to_wallet INTEGER NOT NULL REFERENCES wallets(id), debit_minor INTEGER NOT NULL CHECK(debit_minor>0), credit_minor INTEGER NOT NULL CHECK(credit_minor>0), date TEXT NOT NULL, notes TEXT NOT NULL DEFAULT '', CHECK(from_wallet<>to_wallet))");
  }
  static Future<void> upgrade7(Database db) async {
    await db.execute("CREATE TABLE automation_rules(id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, kind TEXT NOT NULL CHECK(kind IN ('daily','weekly','monthly','wallet_low','budget_threshold')), target_id INTEGER, threshold INTEGER NOT NULL DEFAULT 0, day INTEGER NOT NULL DEFAULT 1, message TEXT NOT NULL DEFAULT '', enabled INTEGER NOT NULL DEFAULT 1 CHECK(enabled IN (0,1)))");
    await db.execute("CREATE TABLE smart_notifications(id INTEGER PRIMARY KEY AUTOINCREMENT, event_key TEXT NOT NULL UNIQUE, title TEXT NOT NULL, body TEXT NOT NULL, created_at TEXT NOT NULL, read INTEGER NOT NULL DEFAULT 0 CHECK(read IN (0,1)), archived INTEGER NOT NULL DEFAULT 0 CHECK(archived IN (0,1)))");
    await db.execute('CREATE INDEX smart_notifications_unread ON smart_notifications(archived,read,created_at)');
  }
  static Future<void> upgrade8(Database db) async {
    await db.execute("CREATE TABLE pocket_money(wallet_id INTEGER PRIMARY KEY,threshold_minor INTEGER NOT NULL CHECK(threshold_minor>=0),enabled INTEGER NOT NULL DEFAULT 1 CHECK(enabled IN (0,1)))");
    await db.execute("CREATE TABLE planned_transactions(id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, direction TEXT NOT NULL CHECK(direction IN ('spend','receive')), workspace TEXT NOT NULL CHECK(workspace IN ('work','personal')), wallet_id INTEGER NOT NULL, currency TEXT NOT NULL, amount_minor INTEGER NOT NULL CHECK(amount_minor>0), category TEXT NOT NULL DEFAULT 'Other', due_date TEXT NOT NULL, anchor_day INTEGER NOT NULL CHECK(anchor_day BETWEEN 1 AND 31), recurrence TEXT NOT NULL CHECK(recurrence IN ('once','daily','weekly','monthly','yearly')), reminder_days INTEGER NOT NULL DEFAULT 3 CHECK(reminder_days BETWEEN 0 AND 30), notes TEXT NOT NULL DEFAULT '', enabled INTEGER NOT NULL DEFAULT 1 CHECK(enabled IN (0,1)))");
    await db.execute("CREATE TABLE planned_history(id INTEGER PRIMARY KEY AUTOINCREMENT, plan_id INTEGER NOT NULL, name TEXT NOT NULL, direction TEXT NOT NULL, currency TEXT NOT NULL, amount_minor INTEGER NOT NULL, due_date TEXT NOT NULL, resolved_at TEXT NOT NULL, status TEXT NOT NULL CHECK(status IN ('recorded','skipped')), expense_id TEXT, fund_id INTEGER, UNIQUE(plan_id,due_date))");
    await db.execute("CREATE TABLE assistant_messages(id INTEGER PRIMARY KEY AUTOINCREMENT,workspace TEXT NOT NULL CHECK(workspace IN ('work','personal')),role TEXT NOT NULL CHECK(role IN ('user','assistant')),content TEXT NOT NULL,created_at TEXT NOT NULL)");
    await db.execute('CREATE INDEX planned_due ON planned_transactions(enabled,due_date)');
    await db.execute('CREATE INDEX assistant_workspace ON assistant_messages(workspace,id)');
    await db.execute("CREATE TRIGGER remove_pocket_wallet AFTER DELETE ON wallets BEGIN DELETE FROM pocket_money WHERE wallet_id=OLD.id; UPDATE automation_rules SET enabled=0,target_id=NULL WHERE kind='wallet_low' AND target_id=OLD.id; END");
    await db.execute("CREATE TRIGGER disable_deleted_budget_rules AFTER DELETE ON budgets BEGIN UPDATE automation_rules SET enabled=0,target_id=NULL WHERE kind='budget_threshold' AND target_id=OLD.id; END");
  }
  static Future<void> upgrade9(Database db) async {
    await db.execute("ALTER TABLE projects ADD COLUMN lifehub_id TEXT");
    await db.execute("ALTER TABLE projects ADD COLUMN lifehub_title TEXT");
    await db.execute("ALTER TABLE projects ADD COLUMN lifehub_scope TEXT");
    await db.execute("ALTER TABLE projects ADD COLUMN lifehub_due TEXT");
    await db.execute("ALTER TABLE projects ADD COLUMN lifehub_status INTEGER NOT NULL DEFAULT 0");
    await db.execute("CREATE UNIQUE INDEX project_lifehub_id ON projects(lifehub_id)");
    await db.execute("ALTER TABLE savings ADD COLUMN project TEXT NOT NULL DEFAULT ''");
    await db.execute("CREATE INDEX saving_project ON savings(project)");
  }
  static Future<void> upgrade10(Database db) async {
    for(final table in ['people','vendors']){
      await db.execute("ALTER TABLE $table ADD COLUMN peoplehub_id TEXT");
      await db.execute("ALTER TABLE $table ADD COLUMN peoplehub_name TEXT");
      await db.execute("ALTER TABLE $table ADD COLUMN peoplehub_archived INTEGER NOT NULL DEFAULT 0");
      await db.execute("CREATE UNIQUE INDEX ${table}_peoplehub_id ON $table(peoplehub_id)");
    }
  }
  static Future<void> upgrade11(Database db) async {
    await db.execute("ALTER TABLE wallets ADD COLUMN excluded INTEGER NOT NULL DEFAULT 0 CHECK(excluded IN (0,1))");
    await db.execute("ALTER TABLE wallets ADD COLUMN sort_order INTEGER NOT NULL DEFAULT 0");
    await db.execute("CREATE TABLE wallet_adjustments(id INTEGER PRIMARY KEY AUTOINCREMENT, wallet_id INTEGER NOT NULL REFERENCES wallets(id), currency TEXT NOT NULL, before_minor INTEGER NOT NULL, after_minor INTEGER NOT NULL, delta_minor INTEGER NOT NULL CHECK(delta_minor<>0), date TEXT NOT NULL, note TEXT NOT NULL DEFAULT '', reversal_of INTEGER UNIQUE, CHECK(after_minor-before_minor=delta_minor))");
    await db.execute("CREATE INDEX adjustment_wallet ON wallet_adjustments(wallet_id,date)");
    await db.execute("CREATE TABLE daily_limits(workspace TEXT NOT NULL CHECK(workspace IN ('work','personal')), currency TEXT NOT NULL, day TEXT NOT NULL, amount_minor INTEGER NOT NULL CHECK(amount_minor>=0), PRIMARY KEY(workspace,currency,day))");
  }
  static Future<void> upgrade12(Database db) async {
    await db.execute("CREATE TABLE monthly_plans(id INTEGER PRIMARY KEY AUTOINCREMENT, workspace TEXT NOT NULL CHECK(workspace IN ('personal','work')), month TEXT NOT NULL, currency TEXT NOT NULL, work_mask INTEGER NOT NULL DEFAULT 31 CHECK(work_mask BETWEEN 0 AND 127), week_start INTEGER NOT NULL DEFAULT 1 CHECK(week_start BETWEEN 1 AND 7), warning_percent INTEGER NOT NULL DEFAULT 80 CHECK(warning_percent BETWEEN 1 AND 99), alerts INTEGER NOT NULL DEFAULT 1 CHECK(alerts IN (0,1)), UNIQUE(workspace,month))");
    await db.execute("CREATE TABLE monthly_categories(id INTEGER PRIMARY KEY AUTOINCREMENT, plan_id INTEGER NOT NULL REFERENCES monthly_plans(id), category TEXT NOT NULL, amount_minor INTEGER NOT NULL CHECK(amount_minor>0), allocation TEXT NOT NULL CHECK(allocation IN ('all','work','off')), UNIQUE(plan_id,category))");
    await db.execute("CREATE TABLE monthly_days(plan_id INTEGER NOT NULL REFERENCES monthly_plans(id), day TEXT NOT NULL, kind TEXT NOT NULL CHECK(kind IN ('work','off','holiday')), PRIMARY KEY(plan_id,day))");
    await db.execute("CREATE TRIGGER monthly_plan_cleanup AFTER DELETE ON monthly_plans BEGIN DELETE FROM monthly_categories WHERE plan_id=OLD.id; DELETE FROM monthly_days WHERE plan_id=OLD.id; END");
  }
  /// Reconciliation is not an expense or wallet credit. Verify the displayed
  /// balance and currency in the same transaction before writing the audit row.
  Future<void> rebalance(int walletId,int expected,int target,String currency,String note) async {
    if(target.abs()>100000000000000)throw StateError('Balance is outside the supported range.');
    await db.transaction((tx) async {
      final rows=await tx.query('wallets',where:'id=?',whereArgs:[walletId]);
      if(rows.isEmpty||rows.single['currency']!=currency||rows.single['balance_minor']!=expected)throw StateError('Wallet changed. Refresh and review the new balance.');
      final delta=target-expected;
      if(delta==0)return;
      await tx.insert('wallet_adjustments',{'wallet_id':walletId,'currency':currency,'before_minor':expected,'after_minor':target,'delta_minor':delta,'date':DateTime.now().toIso8601String(),'note':note.trim()});
      await tx.update('wallets',{'balance_minor':target},where:'id=?',whereArgs:[walletId]);
    });
  }
  Future<void> reverseAdjustment(int id) async {
    await db.transaction((tx) async {
      final records=await tx.query('wallet_adjustments',where:'id=?',whereArgs:[id]);
      if(records.isEmpty||records.single['reversal_of']!=null)throw StateError('Adjustment is unavailable.');
      final r=records.single;
      if((await tx.query('wallet_adjustments',where:'reversal_of=?',whereArgs:[id])).isNotEmpty)throw StateError('Adjustment was already reversed.');
      final wallets=await tx.query('wallets',where:'id=?',whereArgs:[r['wallet_id']]);
      if(wallets.isEmpty||wallets.single['currency']!=r['currency'])throw StateError('Wallet is unavailable.');
      final before=wallets.single['balance_minor'] as int, delta=-(r['delta_minor'] as int);
      final after=before+delta;
      if(after.abs()>100000000000000)throw StateError('Balance is outside the supported range.');
      await tx.insert('wallet_adjustments',{'wallet_id':r['wallet_id'],'currency':r['currency'],'before_minor':before,'after_minor':after,'delta_minor':delta,'date':DateTime.now().toIso8601String(),'note':'Reversal','reversal_of':id});
      await tx.update('wallets',{'balance_minor':after},where:'id=?',whereArgs:[r['wallet_id']]);
    });
  }
  Future<void> changeTransfer(Map<String,Object?> value,{int? id}) async {
    await db.transaction((tx) async {
      final from=value['from_wallet'] as int,to=value['to_wallet'] as int,debit=value['debit_minor'] as int,credit=value['credit_minor'] as int;
      if(from==to||debit<=0||credit<=0)throw StateError('Select different wallets and positive amounts');
      final wallets=await tx.query('wallets',where:'id IN (?,?)',whereArgs:[from,to]);
      if(wallets.length!=2)throw StateError('A wallet no longer exists');
      if(wallets[0]['currency']==wallets[1]['currency']&&debit!=credit)throw StateError('Same-currency transfers must use equal amounts');
      if(id!=null){
        final old=await tx.query('wallet_transfers',where:'id=?',whereArgs:[id]);
        if(old.isEmpty)throw StateError('Transfer no longer exists');
        final t=old.first;
        await tx.rawUpdate('UPDATE wallets SET balance_minor=balance_minor+? WHERE id=?',[t['debit_minor'],t['from_wallet']]);
        await tx.rawUpdate('UPDATE wallets SET balance_minor=balance_minor-? WHERE id=?',[t['credit_minor'],t['to_wallet']]);
      }
      await tx.rawUpdate('UPDATE wallets SET balance_minor=balance_minor-? WHERE id=?',[debit,from]);
      await tx.rawUpdate('UPDATE wallets SET balance_minor=balance_minor+? WHERE id=?',[credit,to]);
      if(id==null){await tx.insert('wallet_transfers',value);}else{await tx.update('wallet_transfers',value,where:'id=?',whereArgs:[id]);}
    });
  }
  Future<void> deleteTransfer(int id) async {
    await db.transaction((tx) async {
      final rows=await tx.query('wallet_transfers',where:'id=?',whereArgs:[id]);
      if(rows.isEmpty)return;final t=rows.first;
      await tx.rawUpdate('UPDATE wallets SET balance_minor=balance_minor+? WHERE id=?',[t['debit_minor'],t['from_wallet']]);
      await tx.rawUpdate('UPDATE wallets SET balance_minor=balance_minor-? WHERE id=?',[t['credit_minor'],t['to_wallet']]);
      await tx.delete('wallet_transfers',where:'id=?',whereArgs:[id]);
    });
  }
  Future<double?> convertMinor(int minor,String from,String to,String date) async {
    if(from==to)return minor/100;
    final direct=await db.query('exchange_rates',where:'base=? AND quote=? AND date<=?',whereArgs:[from,to,date],orderBy:'date DESC',limit:1);
    final reverse=await db.query('exchange_rates',where:'base=? AND quote=? AND date<=?',whereArgs:[to,from,date],orderBy:'date DESC',limit:1);
    if(direct.isNotEmpty&&(reverse.isEmpty||(direct.first['date'] as String).compareTo(reverse.first['date'] as String)>=0))return minor/100*(direct.first['rate'] as num);
    if(reverse.isNotEmpty)return minor/100/(reverse.first['rate'] as num);
    if(from!='USD'&&to!='USD'){
      final first=await convertMinor(minor,from,'USD',date);
      if(first!=null){
        final unit=await convertMinor(100,'USD',to,date);
        if(unit!=null)return first*unit;
      }
    }
    return null;
  }
  @override Future<List<Map<String,Object?>>> list(String workspace) => db.query('expenses',where:'workspace = ? AND owner_id = ?',whereArgs:[workspace,'local'],orderBy:'date DESC, updated_at DESC');
  @override Future<void> save(Map<String,Object?> expense) async { await db.transaction((tx) async {
    final old=await tx.query('expenses',where:'id=?',whereArgs:[expense['id']]);
    if(old.isNotEmpty && old.first['wallet_id']!=null) await tx.rawUpdate('UPDATE wallets SET balance_minor=balance_minor+? WHERE id=?',[old.first['amount_minor'],old.first['wallet_id']]);
    for(final link in {'people':'person_id','vendors':'vendor_id'}.entries){
      final id=expense[link.value];
      if(id!=null&&(old.isEmpty||old.first[link.value]!=id)){
        final rows=await tx.query(link.key,where:'id=? AND peoplehub_archived=0',whereArgs:[id]);
        if(rows.isEmpty)throw StateError('Choose an active contact.');
      }
    }
    final report=expense['report_id'];
    if(report!=null){final rr=await tx.query('reports',where:'id=? AND project=?',whereArgs:[report,expense['project']]);if(rr.isEmpty)throw StateError('Report must belong to the expense project');}
    final wallet=expense['wallet_id'];
    if(wallet!=null){final w=await tx.query('wallets',where:'id=?',whereArgs:[wallet]);if(w.isEmpty||w.first['currency']!=expense['currency'])throw StateError('Wallet currency must match expense currency');final project=expense['project'];
    if(project!=null&&project!=''){final pp=await tx.query('projects',where:'name=?',whereArgs:[project]);if(pp.isNotEmpty&&pp.first['lifehub_id']!=null&&projectWorkspace(pp.first)!=expense['workspace'])throw StateError('Project must belong to this workspace');if(pp.isNotEmpty&&pp.first['lifehub_id']!=null&&pp.first['lifehub_status']!=0&&(old.isEmpty||old.first['project']!=project))throw StateError('Choose an active project');if(pp.isNotEmpty&&pp.first['company_id']!=null&&w.first['company_id']!=pp.first['company_id'])throw StateError('Choose a wallet belonging to the project company');}
    await tx.rawUpdate('UPDATE wallets SET balance_minor=balance_minor-? WHERE id=?',[expense['amount_minor'],wallet]);}
    await tx.insert('expenses',expense,conflictAlgorithm:ConflictAlgorithm.replace);
  }); }
  @override Future<void> remove(String id) async { await db.transaction((tx) async {final rows=await tx.query('expenses',where:'id=? AND owner_id=?',whereArgs:[id,'local']);if(rows.isNotEmpty&&rows.first['wallet_id']!=null)await tx.rawUpdate('UPDATE wallets SET balance_minor=balance_minor+? WHERE id=?',[rows.first['amount_minor'],rows.first['wallet_id']]);await tx.delete('expenses',where:'id=? AND owner_id=?',whereArgs:[id,'local']);}); }
  @override Future<List<String>> projects() async => (await db.query('projects',orderBy:'name')).map((r)=>r['name'] as String).toList();
  @override Future<void> addProject(String name) async { await db.insert('projects',{'name':name},conflictAlgorithm:ConflictAlgorithm.ignore); }
}
