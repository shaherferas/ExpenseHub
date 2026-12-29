import 'package:flutter/material.dart';
import 'store.dart';
import 'management.dart';
import 'wallet_adjustments.dart';
import 'auth.dart';

class WalletDashboard extends StatefulWidget{
 final SqliteRepository repo;final Future<void> Function() manage;final Future<void> Function(Map<String,Object?>) openExpense;
 const WalletDashboard(this.repo,{super.key,required this.manage,required this.openExpense});
 @override State<WalletDashboard> createState()=>_WalletDashboardState();
}
class _WalletDashboardState extends State<WalletDashboard>{
 late Future<List<Map<String,Object?>>> rows=load();
 bool compact=false,hidden=false,busy=false;
 Future<List<Map<String,Object?>>> load()=>widget.repo.db.rawQuery('SELECT w.*,c.name AS company FROM wallets w LEFT JOIN companies c ON c.id=w.company_id ORDER BY w.sort_order,w.name,w.id');
 void refresh(){if(mounted)setState(()=>rows=load());}
 Future<void> action(Future<void> Function() fn)async{if(busy||!auth.signedIn||auth.locked)return;setState(()=>busy=true);try{await fn();}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('$e')));}finally{if(mounted)setState((){busy=false;rows=load();});}}
 Future<void> showWallet(Map<String,Object?> w)async{
   await Navigator.push(context,MaterialPageRoute(builder:(_)=>WalletDetail(widget.repo,w['id'] as int,onExpense:widget.openExpense)));refresh();
 }
 @override Widget build(BuildContext context)=>FutureBuilder<List<Map<String,Object?>>>(future:rows,builder:(context,s){
  if(s.hasError)return Center(child:Text('${s.error}'));
  if(!s.hasData)return const Center(child:CircularProgressIndicator());
  final data=s.data!,totals=<String,int>{};
  for(final w in data.where((w)=>w['excluded']==0)){totals.update(w['currency'] as String,(v)=>v+(w['balance_minor'] as int),ifAbsent:()=>w['balance_minor'] as int);}
  return ReorderableListView.builder(padding:const EdgeInsets.fromLTRB(20,12,20,108),buildDefaultDragHandles:true,header:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Row(children:[Text('Wallets',style:Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight:FontWeight.w800)),const Spacer(),IconButton(onPressed:()=>setState(()=>hidden=!hidden),tooltip:'Hide balances',icon:Icon(hidden?Icons.visibility_off:Icons.visibility)),IconButton(onPressed:()=>setState(()=>compact=!compact),tooltip:'Compact view',icon:Icon(compact?Icons.view_agenda:Icons.view_list)),IconButton(onPressed:()async{await widget.manage();refresh();},tooltip:'Manage wallets',icon:const Icon(Icons.settings_outlined))]),
    const SizedBox(height:14),const Text('Included wallet balances'),
    if(totals.isEmpty)const Text('No included wallets'),
    for(final t in totals.entries)Text(hidden?'••••': '${t.key} ${minorText(t.value)}',style:Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight:FontWeight.w700)),
    const SizedBox(height:18),
    if(data.isEmpty)FilledButton.icon(onPressed:()async{await widget.manage();refresh();},icon:const Icon(Icons.add),label:const Text('Create wallet')),
    if(data.isNotEmpty)const Text('Hold a wallet to reorder. Tap to view details.'),const SizedBox(height:8)
  ]),itemCount:data.length,itemBuilder:(c,i){final w=data[i];return Padding(key:ValueKey(w['id']),padding:const EdgeInsets.symmetric(vertical:8),child:Column(children:[
    InkWell(onTap:()=>showWallet(w),borderRadius:BorderRadius.circular(24),child:compact?Card(child:ListTile(leading:CircleAvatar(backgroundColor:Color(w['color'] as int),child:const Icon(Icons.wallet,color:Colors.white)),title:Text('${w['name']}'),subtitle:Text('${w['company']??'Personal / unassigned'}'),trailing:Text(hidden?'••••':'${w['currency']} ${minorText(w['balance_minor'] as int)}'))):WalletFace(row:w,hideBalance:hidden)),
    Row(children:[TextButton.icon(onPressed:busy?null:()=>action(()=>showRebalance(context,widget.repo,w)),icon:const Icon(Icons.balance),label:const Text('Rebalance')),const Spacer(),TextButton.icon(onPressed:busy?null:()=>action(()async{await widget.repo.db.update('wallets',{'excluded':w['excluded']==1?0:1},where:'id=?',whereArgs:[w['id']]);}),icon:Icon(w['excluded']==1?Icons.visibility_off:Icons.check_circle_outline),label:Text(w['excluded']==1?'Excluded':'Included'))])
  ]));},onReorder:(old,newIndex){if(busy)return;final ordered=[...data];if(newIndex>old)newIndex--;ordered.insert(newIndex,ordered.removeAt(old));action(()=>widget.repo.db.transaction((tx)async{for(var i=0;i<ordered.length;i++){await tx.update('wallets',{'sort_order':i},where:'id=?',whereArgs:[ordered[i]['id']]);}}));});
 });
}
class WalletDetail extends StatefulWidget{
 final SqliteRepository repo;final int id;final Future<void> Function(Map<String,Object?>)? onExpense;
 const WalletDetail(this.repo,this.id,{super.key,this.onExpense});
 @override State<WalletDetail> createState()=>_WalletDetailState();
}
class _WalletDetailState extends State<WalletDetail>{
 late Future<({Map<String,Object?>? wallet,List<Map<String,Object?>> expenses,List<Map<String,Object?>> activity})> data=load();
 Future<({Map<String,Object?>? wallet,List<Map<String,Object?>> expenses,List<Map<String,Object?>> activity})> load()async{
  final db=widget.repo.db;
  final w=await db.rawQuery('SELECT w.*,c.name AS company FROM wallets w LEFT JOIN companies c ON c.id=w.company_id WHERE w.id=?',[widget.id]);
  final e=await db.query('expenses',where:'wallet_id=? AND owner_id=?',whereArgs:[widget.id,'local'],orderBy:'date DESC,updated_at DESC');
  final a=await db.rawQuery("""SELECT date,amount_minor AS amount,'Wallet credit' AS label FROM wallet_funds WHERE wallet_id=? UNION ALL SELECT date,delta_minor AS amount,'Balance adjustment' AS label FROM wallet_adjustments WHERE wallet_id=? UNION ALL SELECT date,-debit_minor AS amount,'Transfer out' AS label FROM wallet_transfers WHERE from_wallet=? UNION ALL SELECT date,credit_minor AS amount,'Transfer in' AS label FROM wallet_transfers WHERE to_wallet=? UNION ALL SELECT date,-amount_minor AS amount,'Saving' AS label FROM savings WHERE wallet_id=? ORDER BY date DESC""",List.filled(5,widget.id));
  return (wallet:w.isEmpty?null:w.first,expenses:e,activity:a);
 }
 void refresh(){if(mounted)setState(()=>data=load());}
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Wallet details')),body:FutureBuilder(future:data,builder:(context,s){
   if(s.hasError)return Center(child:Text('${s.error}'));if(!s.hasData)return const Center(child:CircularProgressIndicator());final d=s.data!,w=d.wallet;if(w==null)return const Center(child:Text('Wallet no longer exists.'));
   return ListView(padding:const EdgeInsets.all(20),children:[WalletFace(row:w),const SizedBox(height:12),Wrap(spacing:8,children:[FilledButton.icon(onPressed:()async{await showRebalance(context,widget.repo,w);refresh();},icon:const Icon(Icons.balance),label:const Text('Rebalance')),OutlinedButton.icon(onPressed:()async{await Navigator.push(context,MaterialPageRoute(builder:(_)=>WalletHistory(widget.repo,widget.id)));refresh();},icon:const Icon(Icons.history),label:const Text('Adjustments'))]),const SizedBox(height:16),Text('Expenses',style:Theme.of(context).textTheme.titleLarge),if(d.expenses.isEmpty)const Text('No expenses'),for(final e in d.expenses)ListTile(leading:const Icon(Icons.receipt_long),title:Text('${e['description']}'),subtitle:Text("${e['date']} · ${e['category']}"),trailing:Text("-${e['currency']} ${minorText(e['amount_minor'] as int)}"),onTap:widget.onExpense==null?null:()async{await widget.onExpense!(e);refresh();}),const Divider(),Text('Other wallet activity',style:Theme.of(context).textTheme.titleLarge),for(final a in d.activity)ListTile(title:Text('${a['label']}'),subtitle:Text('${a['date']}'),trailing:Text(minorText(a['amount'] as int)))]);
 }));
}
