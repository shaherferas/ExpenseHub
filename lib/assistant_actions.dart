import 'dart:convert';
import 'dart:async';
import 'package:flutter/material.dart';
import 'ivy_theme.dart';
import 'auth.dart';
import 'intelligence_engine.dart';
import 'planner_service.dart';
import 'planner.dart';

const assistantActions={'expense':'Record expense','receive':'Record wallet credit','transfer':'Transfer between wallets','saving':'Allocate savings','budget':'Create budget','planned_spend':'Plan upcoming spending','planned_receive':'Plan upcoming receiving','pocket':'Configure pocket money','reminder':'Create reminder'};
class ActionDraft {
  final String type;final Map<String,dynamic> fields;
  const ActionDraft(this.type,[this.fields=const {}]);
  static ActionDraft? parse(String text){
    if(!text.trimLeft().startsWith('ACTION '))return null;
    try{final raw=jsonDecode(text.trim().substring(7).trim());if(raw is! Map<String,dynamic>||raw['action'] is! String||!assistantActions.containsKey(raw['action']))return null;final fields=<String,dynamic>{};for(final k in ['name','amount','wallet','to_wallet','date','category','recurrence','currency']){final v=raw[k];if(v is String&&v.length<=200)fields[k]=v;else if(k=='amount'&&v is num&&v.isFinite)fields[k]=v.toString();}return ActionDraft(raw['action'] as String,fields);}catch(_){return null;}
  }
}
Future<bool?> reviewAssistantAction(BuildContext context,IntelligenceEngine engine,String workspace,ActionDraft draft){
  if(draft.type=='planned_spend'||draft.type=='planned_receive')return Navigator.push<bool>(context,MaterialPageRoute(builder:(_)=>PlanEditor(engine,workspace,direction:draft.type=='planned_receive'?'receive':'spend',draft:draft.fields)));
  return Navigator.push<bool>(context,MaterialPageRoute(builder:(_)=>AssistantActionReview(engine,workspace,draft)));
}
class AssistantActionReview extends StatefulWidget{
  final IntelligenceEngine engine;final String workspace;final ActionDraft draft;
  const AssistantActionReview(this.engine,this.workspace,this.draft,{super.key});
  @override State<AssistantActionReview> createState()=>_AssistantActionReviewState();
}
class _AssistantActionReviewState extends State<AssistantActionReview>{
  final form=GlobalKey<FormState>();late final TextEditingController name,amount,toAmount;late String date,end,category,currency,repeat;int? walletId,toId;int day=1;bool loaded=false,busy=false;String? error;List<Map<String,Object?>> wallets=[],categories=[],currencies=[];
  String get type=>widget.draft.type;
  bool get needsWallet=>!['budget','reminder'].contains(type);
  @override void initState(){super.initState();final d=widget.draft.fields;name=TextEditingController(text:d['name']?.toString()??'');amount=TextEditingController(text:d['amount']?.toString()??'');toAmount=TextEditingController();final now=DateTime.now(),proposed=d['date']?.toString()??'';date=validPlanDate(proposed)!=null?proposed:planDate(now);end=planDate(DateTime(DateTime.parse(date).year,DateTime.parse(date).month+1,0));category=d['category']?.toString()??'Other';currency=d['currency']?.toString()??'USD';repeat=['daily','weekly','monthly'].contains(d['recurrence'])?d['recurrence'].toString():'monthly';day=repeat=='weekly'?DateTime.parse(date).weekday:DateTime.parse(date).day;unawaited(load());}
  Future<void> load()async{try{final w=await widget.engine.db.query('wallets',orderBy:'name'),c=await widget.engine.db.query('expense_types',where:'workspace=?',whereArgs:[widget.workspace],orderBy:'name'),cu=await widget.engine.db.query('currencies',orderBy:'code');if(!mounted)return;int? match(String key){final v=widget.draft.fields[key]?.toString().toLowerCase(),m=w.where((x)=>x['name'].toString().toLowerCase()==v).toList();return m.length==1?m.single['id'] as int:null;}setState((){wallets=w;categories=c;currencies=cu;walletId=match('wallet')??(w.length==1?w.first['id'] as int:null);toId=match('to_wallet');if(!c.any((x)=>x['name']==category)&&c.isNotEmpty)category=c.first['name'] as String;if(!cu.any((x)=>x['code']==currency)&&cu.isNotEmpty)currency=cu.first['code'] as String;loaded=true;});}catch(e){if(mounted)setState(()=>error='$e');}}
  @override void dispose(){name.dispose();amount.dispose();toAmount.dispose();super.dispose();}
  Map<String,Object?>? findWallet(int? id){for(final w in wallets){if(w['id']==id)return w;}return null;}
  Map<String,Object?>? get from=>findWallet(walletId);
  Map<String,Object?>? get dest=>findWallet(toId);
  bool get cross=>from!=null&&dest!=null&&from!['currency']!=dest!['currency'];
  bool get needsName=>['expense','saving','budget','reminder'].contains(type);
  Future<void> chooseDate(bool ending)async{final d=await showDatePicker(context:context,initialDate:DateTime.parse(ending?end:date),firstDate:DateTime(2000),lastDate:DateTime(2100,12,31));if(d!=null&&mounted)setState((){if(ending){end=planDate(d);}else{date=planDate(d);if(end.compareTo(date)<0)end=planDate(DateTime(d.year,d.month+1,0));}});}
  String summary(){final a=type=='reminder'?'${name.text.trim()} · $repeat': '${needsWallet?(from?['currency']??''):currency} ${amount.text.trim()}${needsWallet?' · ${from?['name']??''}':''}';return '${assistantActions[type]}\n$a${type=='transfer'?' → ${dest?['name']} ${cross?'(${dest?['currency']} ${toAmount.text})':''}':''}\nWorkspace: ${widget.workspace}';}
  Future<void> save()async{
    if(busy||!auth.signedIn||auth.locked||!form.currentState!.validate())return;FocusManager.instance.primaryFocus?.unfocus();
    final ok=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(title:const Text('Confirm action'),content:Text('${summary()}\nThis will save the displayed action to your local records.'),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Confirm'))]));
    if(ok!=true||!mounted||!auth.signedIn||auth.locked)return;setState(()=>busy=true);
    try{
      final db=widget.engine.db,a=moneyMinor(amount.text)??0,n=name.text.trim(),id=walletId,code=from?['currency'] as String? ?? currency;
      await db.transaction((tx)async{
        if(type=='expense'){await PlannerService.expense(tx,walletId:id!,currency:code,amount:a,description:n,workspace:widget.workspace,category:category,date:date,notes:'Created with assistant review',id:'ai-${DateTime.now().microsecondsSinceEpoch}');}
        else if(type=='receive'){await PlannerService.credit(tx,id!,code,a,date);}
        else if(type=='transfer'){if(id==toId||toId==null)throw StateError('Choose two different wallets');final w=await PlannerService.wallet(tx,id!,currency:code),t=await PlannerService.wallet(tx,toId!,currency:dest!['currency'] as String);final receive=w['currency']==t['currency']?a:moneyMinor(toAmount.text)??0;PlannerService.positive(a);PlannerService.positive(receive);if((w['balance_minor'] as int)<a)throw StateError('Insufficient wallet funds');await tx.insert('wallet_transfers',{'from_wallet':id,'to_wallet':toId,'debit_minor':a,'credit_minor':receive,'date':date,'notes':'Confirmed assistant transfer'});await tx.rawUpdate('UPDATE wallets SET balance_minor=balance_minor-? WHERE id=?',[a,id]);await tx.rawUpdate('UPDATE wallets SET balance_minor=balance_minor+? WHERE id=?',[receive,toId]);}
        else if(type=='saving'){PlannerService.positive(a);final w=await PlannerService.wallet(tx,id!,currency:code);if((w['balance_minor'] as int)<a)throw StateError('Insufficient wallet funds');await tx.insert('savings',{'name':n,'wallet_id':id,'amount_minor':a,'date':date});await tx.rawUpdate('UPDATE wallets SET balance_minor=balance_minor-? WHERE id=?',[a,id]);}
        else if(type=='budget'){PlannerService.positive(a);if(end.compareTo(date)<0)throw StateError('End date must follow start date');if((await tx.query('currencies',where:'code=?',whereArgs:[currency])).isEmpty)throw StateError('Currency no longer exists');await tx.insert('budgets',{'name':n,'workspace':widget.workspace,'amount_minor':a,'currency':currency,'start_date':date,'end_date':end,'project':''});}
        else if(type=='pocket'){await PlannerService.wallet(tx,id!,currency:code);await tx.rawInsert('INSERT OR REPLACE INTO pocket_money(wallet_id,threshold_minor,enabled) VALUES(?,?,1)',[id,a]);}
        else if(type=='reminder'){await tx.insert('automation_rules',{'name':n,'kind':repeat,'day':day,'message':n,'enabled':1});}
        else{throw StateError('Unsupported action');}
      });
      try{await widget.engine.check();}catch(_){}if(mounted)Navigator.pop(context,true);
    }catch(e){if(mounted)setState(()=>error='$e');}finally{if(mounted)setState(()=>busy=false);}
  }
  Widget walletPicker(bool target)=>IvyField(DropdownButtonFormField<int>(value:wallets.any((w)=>w['id']==(target?toId:walletId))?(target?toId:walletId):null,isExpanded:true,decoration:InputDecoration(labelText:target?'Receiving wallet':'Wallet'),items:[for(final w in wallets)DropdownMenuItem(value:w['id'] as int,child:Text('${w['name']} · ${w['currency']}'))],onChanged:(v)=>setState((){if(target){toId=v;}else{walletId=v;}}),validator:(v)=>v==null?'Choose a wallet':target&&v==walletId?'Choose another wallet':null));
  Widget number(TextEditingController c,String label,{bool zero=false})=>IvyField(TextFormField(controller:c,onTapOutside:(_)=>FocusManager.instance.primaryFocus?.unfocus(),keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:InputDecoration(labelText:label),validator:(v){final n=moneyMinor(v??'');return n==null||(!zero&&n==0)?'Enter a valid amount':null;}));
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Review assistant action')),body:!loaded?Center(child:error==null?const CircularProgressIndicator():Text(error!)):Form(key:form,child:ListView(padding:const EdgeInsets.all(18),children:[Text(assistantActions[type]??type,style:Theme.of(context).textTheme.headlineSmall),const Text('Review and correct all fields. Nothing is saved until you confirm.'),if(needsName)IvyField(TextFormField(controller:name,onTapOutside:(_)=>FocusManager.instance.primaryFocus?.unfocus(),decoration:const InputDecoration(labelText:'Name / description'),maxLength:100,validator:(v)=>v==null||v.trim().isEmpty?'Enter a description':null)),if(needsWallet)walletPicker(false),if(type=='transfer')walletPicker(true),if(type=='budget')IvyField(DropdownButtonFormField<String>(isExpanded:true,value:currencies.any((r)=>r['code']==currency)?currency:null,decoration:const InputDecoration(labelText:'Currency'),items:[for(final c in currencies)DropdownMenuItem(value:c['code'] as String,child:Text(c['code'] as String))],onChanged:(v)=>setState(()=>currency=v??currency),validator:(v)=>v==null?'Choose currency':null)),if(type!='reminder')number(amount,type=='pocket'?'Minimum balance':'Amount (${needsWallet?(from?['currency']??'wallet currency'):currency})',zero:type=='pocket'),if(type=='transfer'&&cross)number(toAmount,'Amount received (${dest!['currency']})'),if(type=='expense')IvyField(DropdownButtonFormField<String>(isExpanded:true,value:categories.any((c)=>c['name']==category)?category:null,decoration:const InputDecoration(labelText:'Expense type'),items:[for(final c in categories)DropdownMenuItem(value:c['name'] as String,child:Text(c['name'] as String))],onChanged:(v)=>setState(()=>category=v??'Other'),validator:(v)=>v==null?'Choose expense type':null)),if(!['pocket','reminder'].contains(type))ListTile(contentPadding:EdgeInsets.zero,title:Text('${type=='budget'?'Start':'Date'}: $date'),trailing:const Icon(Icons.calendar_today),onTap:()=>chooseDate(false)),if(type=='budget')ListTile(contentPadding:EdgeInsets.zero,title:Text('End: $end'),trailing:const Icon(Icons.calendar_today),onTap:()=>chooseDate(true)),if(type=='reminder')...[IvyField(DropdownButtonFormField<String>(isExpanded:true,value:repeat,items:[for(final r in ['daily','weekly','monthly'])DropdownMenuItem(value:r,child:Text(r))],decoration:const InputDecoration(labelText:'Frequency'),onChanged:(v)=>setState((){repeat=v??'monthly';day=1;}))),if(repeat!='daily')IvyField(DropdownButtonFormField<int>(isExpanded:true,key:ValueKey(repeat),value:day,decoration:InputDecoration(labelText:repeat=='weekly'?'Weekday (1=Monday)':'Day of month'),items:[for(int i=1;i<=(repeat=='weekly'?7:31);i++)DropdownMenuItem(value:i,child:Text('$i'))],onChanged:(v)=>setState(()=>day=v??1)))],if(error!=null)Text(error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),const SizedBox(height:20),FilledButton(onPressed:busy?null:save,child:Text(busy?'Saving…':'Review and confirm'))])));
}
