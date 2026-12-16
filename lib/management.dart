import 'package:flutter/material.dart';
import 'store.dart';

class Management extends StatefulWidget {
  final SqliteRepository repo;
  final String initialSection;
  const Management(this.repo,{super.key,this.initialSection='wallets'});
  @override State<Management> createState()=>_ManagementState();
}
class _ManagementState extends State<Management> {
  late String section;
  @override void initState(){super.initState();section=widget.initialSection;}
  Future<void> add() async {
    String name='', detail=section=='wallets'?'USD':section=='people'?'Employee':'work';
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:Text('Add ${section=='wallets'?'wallet':section=='people'?'person':'expense type'}'),content:Column(mainAxisSize:MainAxisSize.min,children:[
      TextField(onChanged:(v)=>name=v,decoration:const InputDecoration(labelText:'Name')),
      TextFormField(initialValue:detail,onChanged:(v)=>detail=v,decoration:InputDecoration(labelText:section=='wallets'?'Currency':section=='people'?'Role':'Workspace (work/personal)'))
    ]),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Save'))]));
    if(ok!=true||name.trim().isEmpty||detail.trim().isEmpty||!mounted)return;
    try {
      if(section=='wallets') {await widget.repo.db.insert('wallets',{'name':name.trim(),'currency':detail.trim().toUpperCase()});}
      else if(section=='people') {await widget.repo.db.insert('people',{'name':name.trim(),'role':detail.trim()});}
      else {if(!['work','personal'].contains(detail.trim()))throw Exception('Use work or personal');await widget.repo.db.insert('expense_types',{'name':name.trim(),'workspace':detail.trim()});}
      if(mounted)setState((){});
    }catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('$e')));}
  }
  Future<void> fund(Map<String,Object?> wallet) async {
    String value='';
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:Text('Add balance · ${wallet['currency']}'),content:TextField(onChanged:(v)=>value=v,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Amount')),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Add'))]));
    if(ok!=true||!mounted)return;
    final n=double.tryParse(value);
    if(n==null||!n.isFinite||n<=0||n>1e12)return;
    final minor=(n*100).round();
    if(minor<=0)return;
    await widget.repo.db.transaction((tx) async {
      await tx.insert('wallet_funds',{'wallet_id':wallet['id'],'amount_minor':minor,'date':DateTime.now().toIso8601String()});
      await tx.rawUpdate('UPDATE wallets SET balance_minor=balance_minor+? WHERE id=?',[minor,wallet['id']]);
    });
    if(mounted)setState((){});
  }
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Settings')),floatingActionButton:FloatingActionButton(onPressed:add,child:const Icon(Icons.add)),body:Column(children:[
    SegmentedButton<String>(segments:const [ButtonSegment(value:'wallets',label:Text('Wallets')),ButtonSegment(value:'people',label:Text('People')),ButtonSegment(value:'expense_types',label:Text('Types'))],selected:{section},onSelectionChanged:(v)=>setState(()=>section=v.first)),
    Expanded(child:FutureBuilder<List<Map<String,Object?>>>(future:widget.repo.db.query(section,orderBy:'name'),builder:(context,s){
      if(s.hasError)return Center(child:Text('${s.error}'));
      if(!s.hasData)return const Center(child:CircularProgressIndicator());
      return ListView(children:[for(final row in s.data!) Card(child:ListTile(title:Text('${row['name']}'),subtitle:Text('${row['currency']??row['role']??row['workspace']}'),trailing:section=='wallets'?TextButton(onPressed:()=>fund(row),child:Text('+ ${((row['balance_minor'] as int)/100).toStringAsFixed(2)}')):null))]);
    }))
  ]));
}
