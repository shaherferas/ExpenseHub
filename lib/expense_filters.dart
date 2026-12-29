import 'package:flutter/material.dart';
import 'ivy_theme.dart';
import 'store.dart';
import 'wallet_adjustments.dart';

/// Filters operate on recorded expenses. Amount bounds refer to each expense's
/// original currency, so a currency is required before filtering by amount.
class ExpenseFilter {
 final Map<String,Set<String>> values;
 final String keywords,exclude,attachment,minimum,maximum;
 const ExpenseFilter({this.values=const {},this.keywords='',this.exclude='',this.attachment='Any',this.minimum='',this.maximum=''});
 int get count=>values.values.where((v)=>v.isNotEmpty).length+(keywords.isNotEmpty?1:0)+(exclude.isNotEmpty?1:0)+(attachment!='Any'?1:0)+(minimum.isNotEmpty||maximum.isNotEmpty?1:0);
 bool matches(Map<String,Object?> r){
   for(final e in values.entries){if(e.value.isNotEmpty&&!e.value.contains(r[e.key]?.toString()??''))return false;}
   final text=[r['description'],r['notes'],r['category'],r['source']].join(' ').toLowerCase();
   if(keywords.trim().isNotEmpty&&!keywords.toLowerCase().trim().split(RegExp(r'\s+')).every(text.contains))return false;
   if(exclude.trim().isNotEmpty&&exclude.toLowerCase().trim().split(RegExp(r'\s+')).any(text.contains))return false;
   final has=(r['attachments'] as String? ?? '[]')!='[]';
   if(attachment=='With receipt'&&!has||attachment=='Without receipt'&&has)return false;
   final amount=r['amount_minor'] as int;
   final min=signedMinor(minimum),max=signedMinor(maximum);
   return (min==null||amount>=min)&&(max==null||amount<=max);
 }
}
Future<List<Map<String,Object?>>> joinedExpenses(SqliteRepository repo,{String? workspace,String? from,String? to,int? reportId})=>repo.db.rawQuery("""SELECT e.*, c.name AS company, COALESCE(p.lifehub_title,p.name,e.project) AS project_label,w.name AS wallet,COALESCE(v.peoplehub_name,v.name) AS vendor,COALESCE(pe.peoplehub_name,pe.name) AS person,r.name AS report,COALESCE(p.company_id,w.company_id) AS company_filter_id FROM expenses e LEFT JOIN projects p ON p.name=e.project LEFT JOIN wallets w ON w.id=e.wallet_id LEFT JOIN companies c ON c.id=COALESCE(p.company_id,w.company_id) LEFT JOIN people pe ON pe.id=e.person_id LEFT JOIN vendors v ON v.id=e.vendor_id LEFT JOIN reports r ON r.id=e.report_id WHERE e.owner_id='local' AND (? IS NULL OR e.workspace=?) AND (? IS NULL OR e.date>=?) AND (? IS NULL OR e.date<=?) AND (? IS NULL OR e.report_id=?) ORDER BY e.date DESC,e.updated_at DESC""",[workspace,workspace,from,from,to,to,reportId,reportId]);
Future<ExpenseFilter?> pickExpenseFilter(BuildContext context,SqliteRepository repo,ExpenseFilter initial)async{
 final data=await joinedExpenses(repo);
 if(!context.mounted)return null;
 final values=<String,Set<String>>{for(final e in initial.values.entries)e.key:{...e.value}};
 var keywords=initial.keywords,exclude=initial.exclude,attachment=initial.attachment,minimum=initial.minimum,maximum=initial.maximum;
 final options=<String,String>{'workspace':'Workspace','wallet_id':'Wallet','category':'Category','currency':'Original currency','company_filter_id':'Company','project':'Project','person_id':'Person','vendor_id':'Vendor','report_id':'Report'};
 const labels={'wallet_id':'wallet','company_filter_id':'company','project':'project_label','person_id':'person','vendor_id':'vendor','report_id':'report'};
 return showModalBottomSheet<ExpenseFilter>(context:context,isScrollControlled:true,builder:(c)=>StatefulBuilder(builder:(c,set){
  final rangeOK=(minimum.isEmpty||signedMinor(minimum)!=null&&signedMinor(minimum)!>=0)&&(maximum.isEmpty||signedMinor(maximum)!=null&&signedMinor(maximum)!>=0)&&(minimum.isEmpty||maximum.isEmpty||signedMinor(minimum)!=null&&signedMinor(maximum)!=null&&signedMinor(minimum)!<=signedMinor(maximum)!)&&((minimum.isEmpty&&maximum.isEmpty)||(values['currency']?.length==1));
  return SafeArea(child:SizedBox(height:MediaQuery.sizeOf(c).height*.82,child:Column(children:[
   Padding(padding:const EdgeInsets.symmetric(horizontal:20),child:Row(children:[Text('Filter expenses',style:Theme.of(c).textTheme.titleLarge),const Spacer(),TextButton(onPressed:()=>Navigator.pop(c,const ExpenseFilter()),child:const Text('Reset'))])),
   Expanded(child:ListView(padding:const EdgeInsets.all(18),children:[
     for(final e in options.entries)...[
       Text(e.value,style:Theme.of(c).textTheme.titleSmall),const SizedBox(height:8),
       Wrap(spacing:7,runSpacing:4,children:[for(final choice in ({for(final row in data)if(row[e.key]!=null&&row[e.key].toString().isNotEmpty)row[e.key].toString():row[labels[e.key]??e.key]?.toString()??row[e.key].toString()}).entries)FilterChip(label:Text(choice.value),selected:values[e.key]?.contains(choice.key)??false,onSelected:(yes)=>set((){final selected=values.putIfAbsent(e.key,()=>{});if(yes){selected.add(choice.key);}else{selected.remove(choice.key);}}))]),const SizedBox(height:14),
     ],
     IvyField(TextFormField(initialValue:keywords,onChanged:(v)=>keywords=v,decoration:const InputDecoration(labelText:'Include words'))),const SizedBox(height:8),
     IvyField(TextFormField(initialValue:exclude,onChanged:(v)=>exclude=v,decoration:const InputDecoration(labelText:'Exclude words'))),const SizedBox(height:8),
     IvyField(DropdownButtonFormField<String>(isExpanded:true,value:attachment,decoration:const InputDecoration(labelText:'Receipt attachment'),items:[for(final x in ['Any','With receipt','Without receipt'])DropdownMenuItem(value:x,child:Text(x))],onChanged:(x)=>set(()=>attachment=x!))),
     const SizedBox(height:12),const Text('Amount range · select exactly one original currency'),
     IvyField(TextFormField(initialValue:minimum,onChanged:(v)=>set(()=>minimum=v),keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Minimum'))),
     const SizedBox(height:8),IvyField(TextFormField(initialValue:maximum,onChanged:(v)=>set(()=>maximum=v),keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Maximum'))),
   ])),
   Padding(padding:const EdgeInsets.all(16),child:SizedBox(width:double.infinity,child:FilledButton(onPressed:rangeOK?()=>Navigator.pop(c,ExpenseFilter(values:values,keywords:keywords.trim(),exclude:exclude.trim(),attachment:attachment,minimum:minimum,maximum:maximum)):null,child:const Text('Apply filters'))))
  ])));
 }));
}
