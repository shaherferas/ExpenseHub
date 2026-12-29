import 'dart:async';
import 'package:flutter/material.dart';
import 'ivy_theme.dart';
import 'auth.dart';
import 'intelligence_engine.dart';
import 'local_model.dart';
import 'assistant_actions.dart';
import 'planner_service.dart';

class AssistantPage extends StatefulWidget {
  final IntelligenceEngine engine;final String workspace;
  const AssistantPage(this.engine,this.workspace,{super.key});
  @override State<AssistantPage> createState()=>_AssistantPageState();
}
class _AssistantPageState extends State<AssistantPage> with WidgetsBindingObserver{
  final controller=TextEditingController(),scroll=ScrollController();final model=LocalConversation();
  final messages=<({bool user,String text})>[];late String workspace;bool busy=false,loading=true,modelAvailable=false,useModel=true,cancelled=false;String streaming='';ActionDraft? pending;
  @override void initState(){super.initState();workspace=widget.workspace;auth.addListener(authChanged);WidgetsBinding.instance.addObserver(this);unawaited(load());}
  @override void didChangeAppLifecycleState(AppLifecycleState state){if(state==AppLifecycleState.paused||state==AppLifecycleState.detached){cancel();}}
  void authChanged(){if(auth.locked||!auth.signedIn)cancel();if(!auth.signedIn&&mounted)setState(()=>messages.clear());}
  void cancel(){cancelled=true;unawaited(model.cancel());}
  @override void dispose(){WidgetsBinding.instance.removeObserver(this);auth.removeListener(authChanged);cancel();controller.dispose();scroll.dispose();super.dispose();}
  Future<void> load()async{if(mounted)setState(()=>loading=true);try{final available=await LocalModel.available();final scope=workspace;final rows=await widget.engine.db.query('assistant_messages',where:'workspace=?',whereArgs:[scope],orderBy:'id DESC',limit:80);if(mounted&&workspace==scope&&auth.signedIn)setState((){modelAvailable=available;messages.clear();messages.addAll(rows.reversed.map((r)=>(user:r['role']=='user',text:r['content'] as String)));});}catch(e){if(mounted)setState(()=>streaming='Could not load history: $e');}finally{if(mounted){setState(()=>loading=false);jump();}}}
  void jump(){WidgetsBinding.instance.addPostFrameCallback((_) {if(mounted&&scroll.hasClients)scroll.jumpTo(scroll.position.maxScrollExtent);});}
  Future<void> add(bool user,String content)async{if(!mounted||!auth.signedIn||auth.locked)return;await widget.engine.db.insert('assistant_messages',{'workspace':workspace,'role':user?'user':'assistant','content':content,'created_at':DateTime.now().toUtc().toIso8601String()});if(mounted&&auth.signedIn&&!auth.locked){setState(()=>messages.add((user:user,text:content)));jump();}}
  Future<void> clear()async{if(busy)return;final yes=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(title:const Text('Clear this conversation?'),content:const Text('Only chat history in the selected workspace is removed. Financial records stay unchanged.'),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Clear'))]));if(yes!=true||!mounted||auth.locked||!auth.signedIn)return;await widget.engine.db.delete('assistant_messages',where:'workspace=?',whereArgs:[workspace]);if(mounted)setState((){messages.clear();pending=null;streaming='';});}
  Future<void> modelSettings()async{await Navigator.push(context,MaterialPageRoute(builder:(_)=>const LocalModelSettings()));if(mounted)await load();}
  Future<String> facts(String request,List<({bool user,String text})> prior)async{
    final e=widget.engine,arabic=RegExp(r'[\u0600-\u06FF]').hasMatch(request);String? intent=e.localIntent(request);
    if(intent==null&&prior.isNotEmpty){for(final m in prior.reversed){if(m.user){intent=e.localIntent(m.text);if(intent!=null)break;}}}
    final sections=<String>[];
    if(intent!=null&&intent!='help'){sections.add(await e.reply(intent,workspace,arabic:arabic));}
    // The model receives only a bounded summary from the selected local workspace.
    if(intent!='month')sections.add(await e.reply('month',workspace,arabic:arabic));
    final wallets=await e.db.query('wallets',columns:['name','currency'],orderBy:'name',limit:12);sections.add('Wallet names (all wallets): ${wallets.map((w)=>'${w['name']} (${w['currency']})').join(', ')}');
    return sections.join('\n\n');
  }
  Future<void> ask([String? suggestion])async{
    if(busy||loading||!auth.signedIn||auth.locked)return;final q=(suggestion??controller.text).trim();if(q.isEmpty)return;
    FocusManager.instance.primaryFocus?.unfocus();controller.clear();final prior=List<({bool user,String text})>.of(messages);cancelled=false;setState((){busy=true;streaming='';pending=null;});
    try{
      await add(true,q);if(cancelled||!mounted||auth.locked||!auth.signedIn)return;
      final arabic=RegExp(r'[\u0600-\u06FF]').hasMatch(q),intent=widget.engine.localIntent(q);
      if(modelAvailable&&useModel){
        final localFacts=await facts(q,prior);if(cancelled||!mounted||auth.locked)return;
        String? response;
        try{response=await model.chat(question:q,history:prior,facts:localFacts,workspace:workspace,today:planDate(DateTime.now()),onText:(value){if(mounted&&!cancelled&&!auth.locked){setState(()=>streaming=value);jump();}});}catch(e){if(!cancelled&&mounted){await add(false,'Local model could not generate a response. Check your GGUF model or turn off the AI switch. You can still use the quick assistant and action menu.');}return;}
        if(cancelled||!mounted||auth.locked||!auth.signedIn)return;
        if(response==null||response.isEmpty){await add(false,'The local model returned no response. Try a shorter prompt or use Quick actions.');return;}
        final draft=ActionDraft.parse(response);
        if(draft!=null){setState(()=>pending=draft);await add(false,arabic?'أعددت مسودة ${assistantActions[draft.type]}. راجع التفاصيل وأكد العملية. لم يتم حفظ أي معاملة.':'I prepared a draft: ${assistantActions[draft.type]}. Review and confirm the details below. No transaction has been saved.');}
        else if(response.trimLeft().startsWith('ACTION')){await add(false,arabic?'لم أتمكن من تجهيز العملية. اختر إجراءً من القائمة.':'I could not prepare a valid action. Use Quick actions to enter the details safely.');}
        else{final verified=intent!=null&&intent!='help'?await widget.engine.reply(intent,workspace,arabic:arabic):null;await add(false,verified==null?response:'$response\n\n${arabic?'البيانات المسجلة':'Verified local records'}:\n$verified');}
      }else{final result=await widget.engine.reply(intent??'help',workspace,arabic:arabic);await add(false,result);}
    }catch(e){if(mounted&&!cancelled&&!auth.locked){try{await add(false,'Assistant error: $e');}catch(_){}}}
    finally{if(mounted){setState((){busy=false;streaming='';});jump();}}
  }
  Future<void> action(ActionDraft draft)async{if(busy||auth.locked||!auth.signedIn)return;final saved=await reviewAssistantAction(context,widget.engine,workspace,draft);if(saved==true&&mounted){setState(()=>pending=null);await add(false,'${assistantActions[draft.type]} saved after your confirmation.');}}
  Future<void> actions()async{final selection=await showModalBottomSheet<String>(context:context,builder:(c)=>SafeArea(child:ListView(shrinkWrap:true,children:[for(final e in assistantActions.entries)ListTile(leading:const Icon(Icons.arrow_forward_outlined),title:Text(e.value),onTap:()=>Navigator.pop(c,e.key))])));if(selection!=null&&mounted)await action(ActionDraft(selection));}
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('ExpenseHub Assistant'),actions:[IconButton(onPressed:busy?null:modelSettings,icon:const Icon(Icons.memory),tooltip:'Offline model settings'),IconButton(onPressed:busy?null:clear,icon:const Icon(Icons.delete_sweep_outlined),tooltip:'Clear conversation')]),body:SafeArea(child:Column(children:[ListTile(leading:Icon(modelAvailable&&useModel?Icons.auto_awesome:Icons.offline_bolt_outlined),title:Text(modelAvailable&&useModel?'Offline AI chat':'Quick assistant'),subtitle:Text(modelAvailable&&useModel?'Conversation and actions stay on this device.':'Import a GGUF model to enable natural conversation.'),trailing:modelAvailable?Switch(value:useModel,onChanged:busy?null:(v)=>setState(()=>useModel=v)):TextButton(onPressed:busy?null:modelSettings,child:const Text('Import model'))),Padding(padding:const EdgeInsets.symmetric(horizontal:12),child:SegmentedButton<String>(segments:const [ButtonSegment(value:'work',label:Text('Work')),ButtonSegment(value:'personal',label:Text('Personal'))],selected:{workspace},onSelectionChanged:busy||loading?null:(v){setState((){workspace=v.first;messages.clear();pending=null;streaming='';});unawaited(load());})),Expanded(child:loading?const Center(child:CircularProgressIndicator()):ListView(controller:scroll,padding:const EdgeInsets.all(12),children:[if(messages.isEmpty)Wrap(spacing:8,runSpacing:4,children:[for(final q in ['Hello!','This month','Upcoming spending','Expected receiving','Pocket money','Recurring transactions','مصروفات الشهر'])ActionChip(label:Text(q),onPressed:()=>ask(q))]),for(final m in messages)Align(alignment:m.user?Alignment.centerRight:Alignment.centerLeft,child:Card(color:m.user?Theme.of(context).colorScheme.primaryContainer:null,child:Padding(padding:const EdgeInsets.all(12),child:SelectableText(m.text)))),if(busy&&streaming.isNotEmpty)Align(alignment:Alignment.centerLeft,child:Card(child:Padding(padding:const EdgeInsets.all(12),child:Text(streaming)))),if(busy)const Padding(padding:EdgeInsets.all(8),child:LinearProgressIndicator()),if(pending!=null&&!busy)Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(assistantActions[pending!.type]??'',style:Theme.of(context).textTheme.titleMedium),if(pending!.fields['name']!=null)Text('${pending!.fields['name']}'),if(pending!.fields['amount']!=null)Text('Proposed amount: ${pending!.fields['amount']}'),Row(children:[Expanded(child:FilledButton(onPressed:()=>action(pending!),child:const Text('Review action'))),TextButton(onPressed:()=>setState(()=>pending=null),child:const Text('Dismiss'))])])))])),Padding(padding:const EdgeInsets.symmetric(horizontal:12),child:Row(children:[TextButton.icon(onPressed:busy?null:actions,icon:const Icon(Icons.bolt),label:const Text('Quick actions')),const Spacer(),if(busy)TextButton.icon(onPressed:cancel,icon:const Icon(Icons.stop),label:const Text('Stop'))])),Padding(padding:const EdgeInsets.fromLTRB(12,0,12,12),child:Row(children:[Expanded(child:IvyField(TextField(controller:controller,enabled:!busy&&!loading,maxLength:800,onTapOutside:(_)=>FocusManager.instance.primaryFocus?.unfocus(),textInputAction:TextInputAction.send,onSubmitted:(_)=>ask(),decoration:const InputDecoration(hintText:'Message ExpenseHub…',counterText:'')))),IconButton.filled(onPressed:busy||loading?null:()=>ask(),icon:const Icon(Icons.send))]))])));
}
