import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const assistantChannel=MethodChannel('hub/assistant_context');
Future<void> _refreshTail=Future.value();
Future<void> refreshAssistantContext(Future<String> Function() build) {
  _refreshTail=_refreshTail.then((_)async{
  try {
    final status=await assistantChannel.invokeMapMethod<String,dynamic>('status');
    if(status?['enabled']==true)await assistantChannel.invokeMethod('publish',{'snapshot':await build()});
  }catch(_){/* local data remains authoritative; old snapshot timestamp remains visible */}
  });return _refreshTail;
}
class AssistantContextPanel extends StatefulWidget {
  const AssistantContextPanel({super.key,required this.buildSnapshot,required this.description});
  final Future<String> Function() buildSnapshot;
  final String description;
  @override State<AssistantContextPanel> createState()=>_AssistantContextPanelState();
}
class _AssistantContextPanelState extends State<AssistantContextPanel>{
  bool busy=false;String message='';
  Future<void> publish()async{
    if(busy)return;setState(()=>busy=true);
    try{
      final state=await assistantChannel.invokeMapMethod<String,dynamic>('status');
      final fp=state?['fingerprint'] as String?;
      if(!mounted)return;
      if(fp==null){setState(()=>message='Install AssistantHub first.');return;}
      final accepted=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(title:const Text('Approve AssistantHub context?'),content:Text('${widget.description}\n\nAssistantHub can read this snapshot and updates while approved, even when this app is locked. It cannot change your records. You choose whether to send the result to an external AI.\n\nInstalled certificate:\n$fp'),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Approve and publish'))]));
      if(accepted!=true||!mounted)return;
      await assistantChannel.invokeMethod('publish',{'snapshot':await widget.buildSnapshot(),'fingerprint':fp});
      if(mounted)setState(()=>message='Context published. Trust this app in AssistantHub, then select it for your question.');
    }catch(_){if(mounted)setState(()=>message='Could not publish context. Existing records are unchanged.');}
    finally{if(mounted)setState(()=>busy=false);}
  }
  Future<void> revoke()async{
    try{await assistantChannel.invokeMethod('revoke');if(mounted)setState(()=>message='AssistantHub access revoked. Previously exported copies are not erased.');}
    catch(_){if(mounted)setState(()=>message='Could not revoke access.');}
  }
  @override Widget build(BuildContext context)=>Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    const Text('AssistantHub context',style:TextStyle(fontWeight:FontWeight.bold)),
    Text(widget.description),
    FilledButton.icon(onPressed:busy?null:publish,icon:const Icon(Icons.sync),label:const Text('Approve / refresh AssistantHub context')),
    OutlinedButton(onPressed:busy?null:revoke,child:const Text('Revoke AssistantHub access')),
    if(busy)const LinearProgressIndicator(),
    if(message.isNotEmpty)Text(message),
  ]);
}
