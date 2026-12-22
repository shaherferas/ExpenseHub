import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

final peopleChannel=const MethodChannel('hub/people_connect');
bool validContactId(String id)=>RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$').hasMatch(id);
class SharedContact {
  const SharedContact(this.id,this.name,this.roles,this.archived,this.updatedAt,this.legacy);
  final String id,name,updatedAt;
  final List<String> roles;
  final bool archived;
  final String? legacy;
  bool get vendor=>roles.any((r)=>['vendor','supplier'].contains(r.toLowerCase()))||legacy?.startsWith('ExpenseHub:vendors:')==true;
  Map<String,Object?> toJson()=>{'id':id,'name':name,'roles':roles,'archived':archived,'updatedAt':updatedAt,if(legacy!=null)'legacyExpenseKey':legacy};
}
List<SharedContact> parsePeopleCatalog(String raw){
  if(raw.length>4*1024*1024)throw const FormatException('Catalog too large.');
  final obj=jsonDecode(raw) as Map<String,dynamic>;
  if(obj['format']!='PeopleHub.contacts'||obj['version']!=1||DateTime.tryParse(obj['generatedAt'] as String? ?? '')==null)throw const FormatException('Unsupported contact catalog.');
  final rows=obj['contacts'] as List;
  if(rows.length>10000)throw const FormatException('Too many contacts.');
  final ids=<String>{},legacyKeys=<String>{},result=<SharedContact>[];
  for(final row in rows){
    final m=Map<String,dynamic>.from(row as Map);
    final id=m['id'] as String,name=(m['name'] as String).trim(),roles=List<String>.from(m['roles'] as List);
    final time=m['updatedAt'] as String,archived=m['archived'] as bool,legacy=m['legacyExpenseKey'] as String?;
    if(!validContactId(id)||!ids.add(id)||name.isEmpty||name.length>300||roles.length>50||roles.any((r)=>r.trim().isEmpty||r.length>100)||
      DateTime.tryParse(time)==null||(legacy!=null&&(!RegExp(r'^ExpenseHub:(people|vendors):[1-9][0-9]*$').hasMatch(legacy)||!legacyKeys.add(legacy))))throw const FormatException('Invalid contact identity.');
    result.add(SharedContact(id,name,roles,archived,time,legacy));
  }
  return result;
}
Future<Map<String,dynamic>> peopleStatus()async=>Map<String,dynamic>.from(await peopleChannel.invokeMapMethod<String,dynamic>('status')??{});
Future<List<SharedContact>?> pullPeople()async{
  final status=await peopleStatus();
  if(status['enabled']!=true)return null;
  final raw=await peopleChannel.invokeMethod<String>('fetch');
  if(raw==null)throw const FormatException('Contact catalog not available.');
  return parsePeopleCatalog(raw);
}
Future<void> publishPeopleSummary(Map<String,Object?> payload)async{
  final state=await peopleStatus();
  if(state['share']==true)await peopleChannel.invokeMethod('publish',{'summary':jsonEncode(payload)});
}
Future<bool> openPeopleHub()async=>await peopleChannel.invokeMethod<bool>('open')??false;

class PeopleLinkPage extends StatefulWidget{
  const PeopleLinkPage({super.key,required this.description,required this.sync});
  final String description;final Future<int?> Function() sync;
  @override State<PeopleLinkPage> createState()=>_PeopleLinkPageState();
}
class _PeopleLinkPageState extends State<PeopleLinkPage>{
  Map<String,dynamic> info={};String message='';bool busy=false;
  @override void initState(){super.initState();load();}
  Future<void> load()async{try{final state=await peopleStatus();if(mounted)setState(()=>info=state);}catch(_){if(mounted)setState(()=>message='Install PeopleHub on Android first.');}}
  Future<void> run(Future<void> Function() task)async{
    if(busy)return;setState(()=>busy=true);
    try{await task();}catch(_){if(mounted)setState(()=>message='Check the pairing in both apps. Your local data is unchanged.');}
    finally{await load();if(mounted)setState(()=>busy=false);}
  }
  Future<void> refresh()async{
    final n=await widget.sync();if(mounted)setState(()=>message=n==null?'Pair with PeopleHub first.':'Synced $n contact identities.');
  }
  Future<void> pair()async{
    final fp=info['fingerprint'] as String?;if(fp==null)return;
    bool share=info['share']==true;
    bool shareExpenses=info['shareExpenses']==true;
    final ok=await showDialog<bool>(context:context,builder:(c)=>StatefulBuilder(builder:(c,local)=>AlertDialog(
      title:const Text('Approve installed PeopleHub?'),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
        const Text('Verify the installed signing certificate. This imports names, roles and stable IDs, not phone numbers, notes or files.'),
        const SizedBox(height:12),SelectableText(fp),
        CheckboxListTile(value:share,onChanged:(v)=>local((){share=v==true;if(!share)shareExpenses=false;}),title:const Text('Also share back to PeopleHub'),subtitle:Text(widget.description)),
        CheckboxListTile(value:shareExpenses,onChanged:share?(v)=>local(()=>shareExpenses=v==true):null,
          title:const Text('Share individual expenses for document linking'),
          subtitle:const Text('Shares expense IDs, descriptions, dates, amounts, currencies, workspace and linked project/contact IDs with PeopleHub. No notes, receipts or wallet data.')),
      ])),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Approve'))])));
    if(ok!=true||!mounted)return;
    await run(()async{
      await peopleChannel.invokeMethod('pair',{'fingerprint':fp,'share':share,'shareExpenses':shareExpenses});
      try{await refresh();}catch(_){if(mounted)setState(()=>message='Paired here. Authorize this app in PeopleHub, then sync again.');}
    });
  }
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('PeopleHub Connect')),body:ListView(padding:const EdgeInsets.all(20),children:[
    const Text('PeopleHub is the contact master.',style:TextStyle(fontSize:22,fontWeight:FontWeight.bold)),
    const SizedBox(height:8),const Text('Approve both apps. The catalog refreshes while this app is open and unlocked. Stable contact IDs preserve existing links. No network or cloud service is used.'),
    const SizedBox(height:12),ListTile(leading:Icon(info['enabled']==true?Icons.link:Icons.link_off),title:Text(info['enabled']==true?'Paired':'Not paired'),subtitle:Text(info['shareExpenses']==true?'Totals and individual expenses shared':info['share']==true?'Reverse summary shared':'Reverse summary not shared')),
    FilledButton.icon(onPressed:busy||info['fingerprint']==null?null:pair,icon:const Icon(Icons.verified_user_outlined),label:Text(info['enabled']==true?'Update authorization':'Authorize PeopleHub')),
    OutlinedButton.icon(onPressed:busy||info['enabled']!=true?null:()=>run(refresh),icon:const Icon(Icons.sync),label:const Text('Sync now')),
    OutlinedButton.icon(onPressed:busy?null:()=>run(()async{if(!await openPeopleHub()&&mounted)setState(()=>message='Install PeopleHub first.');}),icon:const Icon(Icons.open_in_new),label:const Text('Open PeopleHub')),
    if(info['enabled']==true)TextButton(onPressed:busy?null:()=>run(()async{await peopleChannel.invokeMethod('revoke');if(mounted)setState(()=>message='Disconnected. Previously imported identities remain to preserve references.');}),child:const Text('Disconnect')),
    if(busy)const LinearProgressIndicator(),if(message.isNotEmpty)Text(message),
  ]));
}
