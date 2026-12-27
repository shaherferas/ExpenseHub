import 'package:flutter/material.dart';
import 'ivy_theme.dart';
import 'store.dart';
import 'auth.dart';

String minorText(int value)=>(value/100).toStringAsFixed(2);
int? signedMinor(String text) {
  final m=RegExp(r'^(-?)([0-9]{1,12})(?:\.([0-9]{1,2}))?$').firstMatch(text.trim());
  if(m==null)return null;
  final amount=int.parse(m[2]!)*100+int.parse((m[3]??'').padRight(2,'0'));
  return m[1]=='-'?-amount:amount;
}
Future<void> showRebalance(BuildContext context,SqliteRepository repo,Map<String,Object?> wallet) async {
  final before=wallet['balance_minor'] as int, currency=wallet['currency'] as String;
  String value=minorText(before),note='';
  final target=await showDialog<int>(context:context,builder:(c)=>StatefulBuilder(builder:(c,set)=>AlertDialog(
    title:Text('Rebalance ${wallet['name']}'),
    content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text('Recorded balance: $currency ${minorText(before)}'),
      const SizedBox(height:16),
      IvyField(TextFormField(initialValue:value,keyboardType:const TextInputType.numberWithOptions(signed:true,decimal:true),onChanged:(v)=>set(()=>value=v),decoration:const InputDecoration(labelText:'Actual balance'))),
      const SizedBox(height:12),
      IvyField(TextFormField(onChanged:(v)=>note=v,decoration:const InputDecoration(labelText:'Reason / note (optional)'))),
      const SizedBox(height:16),
      Text(signedMinor(value)==null?'Enter a signed amount with up to two decimals.':'Adjustment: $currency ${minorText(signedMinor(value)!-before)}',style:Theme.of(c).textTheme.titleMedium),
      const Text('This corrects the balance without recording income or an expense. A reversible history entry will be saved.')
    ])),actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('Cancel')),FilledButton(onPressed:signedMinor(value)==null||signedMinor(value)==before?null:()=>Navigator.pop(c,signedMinor(value)),child:const Text('Confirm balance'))])));
  if(target==null||!context.mounted||!auth.signedIn||auth.locked)return;
  try{await repo.rebalance(wallet['id'] as int,before,target,currency,note);if(context.mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Balance reconciled.')));}
  catch(e){if(context.mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('$e')));}
}

class WalletHistory extends StatefulWidget{
  final SqliteRepository repo;final int walletId;
  const WalletHistory(this.repo,this.walletId,{super.key});
  @override State<WalletHistory> createState()=>_WalletHistoryState();
}
class _WalletHistoryState extends State<WalletHistory>{
  late Future<List<Map<String,Object?>>> rows=load();bool busy=false;
  Future<List<Map<String,Object?>>> load()=>widget.repo.db.rawQuery("SELECT a.*,EXISTS(SELECT 1 FROM wallet_adjustments r WHERE r.reversal_of=a.id) AS reversed FROM wallet_adjustments a WHERE a.wallet_id=? ORDER BY a.id DESC",[widget.walletId]);
  Future<void> reverse(int id)async{
    if(busy)return;
    final ok=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(title:const Text('Reverse adjustment?'),content:const Text('A compensating adjustment will be added to the current balance. Later expenses and credits remain unchanged.'),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Reverse'))]));
    if(ok!=true||!mounted||!auth.signedIn||auth.locked)return;
    setState(()=>busy=true);
    try{await widget.repo.reverseAdjustment(id);}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('$e')));}
    finally{if(mounted)setState((){busy=false;rows=load();});}
  }
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Balance history')),body:FutureBuilder<List<Map<String,Object?>>>(future:rows,builder:(context,s){
    if(s.hasError)return Center(child:Text('${s.error}'));
    if(!s.hasData)return const Center(child:CircularProgressIndicator());
    if(s.data!.isEmpty)return const Center(child:Text('No balance adjustments yet.'));
    return ListView(padding:const EdgeInsets.all(16),children:[for(final r in s.data!)Card(child:ListTile(leading:const Icon(Icons.balance),title:Text("${r['currency']} ${minorText(r['delta_minor'] as int)}"),subtitle:Text("${minorText(r['before_minor'] as int)} → ${minorText(r['after_minor'] as int)}\n${r['date']}\n${r['note']}"),trailing:r['reversal_of']==null&&r['reversed']==0?TextButton(onPressed:busy?null:()=>reverse(r['id'] as int),child:const Text('Reverse')):const Icon(Icons.check_circle_outline)))]);
  }));
}
