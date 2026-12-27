import 'package:flutter/material.dart';
import 'ivy_theme.dart';
import 'store.dart';

String transferMoney(Object? minor)=>((minor as num? ?? 0)/100).toStringAsFixed(2);
class TransferPage extends StatefulWidget {
 final SqliteRepository repo;
 const TransferPage(this.repo,{super.key});
 @override State<TransferPage> createState()=>_TransferPageState();
}
class _TransferPageState extends State<TransferPage>{
 bool busy=false;
 void msg(Object e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('$e')));}
 Future<List<Map<String,Object?>>> rows()=>widget.repo.db.rawQuery('SELECT t.*,a.name AS source,a.currency AS source_currency,b.name AS destination,b.currency AS destination_currency FROM wallet_transfers t JOIN wallets a ON a.id=t.from_wallet JOIN wallets b ON b.id=t.to_wallet ORDER BY t.date DESC,t.id DESC');
 int? minor(String s){final m=RegExp(r'^([0-9]{1,12})(?:\.([0-9]{1,2}))?$').firstMatch(s.trim());if(m==null)return null;return int.parse(m[1]!)*100+int.parse((m[2]??'').padRight(2,'0'));}
 Future<void> edit([Map<String,Object?>? row]) async {
  if(busy)return;
  final wallets=await widget.repo.db.query('wallets',orderBy:'name');
  if(!mounted)return;if(wallets.length<2){msg('Create at least two wallets first');return;}
  int from=row?['from_wallet'] as int? ?? wallets[0]['id'] as int,to=row?['to_wallet'] as int? ?? wallets[1]['id'] as int;
  String debit=row==null?'':transferMoney(row['debit_minor']),credit=row==null?'':transferMoney(row['credit_minor']),notes=row?['notes'] as String? ?? '',date=row?['date'] as String? ?? DateTime.now().toIso8601String().substring(0,10);
  String ccy(int id)=>wallets.firstWhere((w)=>w['id']==id)['currency'] as String;
  final ok=await showDialog<bool>(context:context,builder:(c)=>StatefulBuilder(builder:(c,local)=>AlertDialog(title:Text(row==null?'New wallet transfer':'Edit transfer'),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
    IvyField(DropdownButtonFormField<int>(value:from,isExpanded:true,decoration:const InputDecoration(labelText:'From wallet'),items:[for(final w in wallets)DropdownMenuItem(value:w['id'] as int,child:Text('${w['name']} · ${w['currency']}'))],onChanged:(v){if(v!=null)local(()=>from=v);})),
    IvyField(DropdownButtonFormField<int>(value:to,isExpanded:true,decoration:const InputDecoration(labelText:'To wallet'),items:[for(final w in wallets)DropdownMenuItem(value:w['id'] as int,child:Text('${w['name']} · ${w['currency']}'))],onChanged:(v){if(v!=null)local(()=>to=v);})),
    IvyField(TextFormField(initialValue:debit,onChanged:(v)=>debit=v,keyboardType:const TextInputType.numberWithOptions(decimal:true),textInputAction:TextInputAction.done,onEditingComplete:()=>FocusManager.instance.primaryFocus?.unfocus(),decoration:InputDecoration(labelText:'Sent (${ccy(from)})'))),
    if(ccy(from)!=ccy(to))IvyField(TextFormField(initialValue:credit,onChanged:(v)=>credit=v,keyboardType:const TextInputType.numberWithOptions(decimal:true),textInputAction:TextInputAction.done,onEditingComplete:()=>FocusManager.instance.primaryFocus?.unfocus(),decoration:InputDecoration(labelText:'Received (${ccy(to)})'))),
    if(ccy(from)!=ccy(to))const Text('Enter the actual received amount using the exchange rate agreed for this transfer.'),
    ListTile(title:Text('Date: $date'),trailing:const Icon(Icons.calendar_today),onTap:()async{final d=await showDatePicker(context:c,initialDate:DateTime.parse(date),firstDate:DateTime(2000),lastDate:DateTime(2100));if(d!=null&&c.mounted)local(()=>date=d.toIso8601String().substring(0,10));}),
    IvyField(TextFormField(initialValue:notes,onChanged:(v)=>notes=v,textInputAction:TextInputAction.done,onEditingComplete:()=>FocusManager.instance.primaryFocus?.unfocus(),decoration:const InputDecoration(labelText:'Notes (optional)'))),
    const Text('A transfer moves money between wallets. It is not an expense.')
   ])),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Save'))])));
   if(ok!=true||!mounted)return;final d=minor(debit),a=ccy(from)==ccy(to)?d:minor(credit);
   if(d==null||a==null||d<=0||a<=0||from==to){msg('Choose different wallets and enter positive amounts');return;}
   setState(()=>busy=true);
   try{await widget.repo.changeTransfer({'from_wallet':from,'to_wallet':to,'debit_minor':d,'credit_minor':a,'date':date,'notes':notes},id:row?['id'] as int?);msg('Transfer saved');}catch(e){msg(e);}finally{if(mounted)setState(()=>busy=false);}
 }
 Future<void> remove(Map<String,Object?> t) async {
  if(busy)return;
  final yes=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(title:const Text('Reverse and delete transfer?'),content:const Text('Both wallet balances will be corrected.'),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Delete'))]));
  if(yes!=true||!mounted)return;setState(()=>busy=true);try{await widget.repo.deleteTransfer(t['id'] as int);}catch(e){msg(e);}finally{if(mounted)setState(()=>busy=false);}
 }
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Wallet transfers')),floatingActionButton:FloatingActionButton.extended(onPressed:busy?null:()=>edit(),icon:const Icon(Icons.swap_horiz),label:const Text('Transfer')),body:FutureBuilder<List<Map<String,Object?>>>(future:rows(),builder:(context,s){if(s.hasError)return Center(child:Text('${s.error}'));if(!s.hasData)return const Center(child:CircularProgressIndicator());return ListView(padding:const EdgeInsets.fromLTRB(12,12,12,90),children:[if(s.data!.isEmpty)const Text('No transfers yet. Tap Transfer to move funds.'),for(final t in s.data!)Card(child:ListTile(leading:const Icon(Icons.swap_horiz),title:Text('${t['source']} → ${t['destination']}'),subtitle:Text('${t['date']} · −${transferMoney(t['debit_minor'])} ${t['source_currency']} / +${transferMoney(t['credit_minor'])} ${t['destination_currency']}\n${t['notes']}'),onTap:busy?null:()=>edit(t),trailing:IconButton(onPressed:busy?null:()=>remove(t),icon:const Icon(Icons.delete_outline))))]);}));
}
class CurrencyTotals extends StatelessWidget{
 final SqliteRepository repo;final List<Map<String,Object?>> rows;
 const CurrencyTotals({super.key,required this.repo,required this.rows});
 Future<List<String>> calculate()async{
  final pref=await repo.db.query('preferences',where:"key='default_currency'");
  final defaultCurrency=pref.isEmpty?'USD':pref.first['value'] as String;
  final result=<String>[];
  for(final target in {'USD',defaultCurrency}){
   double total=0;int missing=0;
   for(final row in rows){final value=await repo.convertMinor(row['amount_minor'] as int,row['currency'] as String,target,row['date'] as String);if(value==null){missing++;}else{total+=value;}}
   result.add(missing==0?'$target ${total.toStringAsFixed(2)}':'$target ${total.toStringAsFixed(2)} (partial; $missing missing rates)');
  }return result;
 }
 @override Widget build(BuildContext context)=>FutureBuilder<List<String>>(future:calculate(),builder:(context,s){if(s.hasError)return const Text('Currency conversion unavailable');if(!s.hasData)return const SizedBox(height:20);return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[for(final line in s.data!)Text(line,style:Theme.of(context).textTheme.titleMedium)]);});
}
