import 'package:flutter/material.dart';
import 'store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try { final repo = await SqliteRepository.open(); runApp(ExpenseApp(repo)); }
  catch(e) { runApp(MaterialApp(home:Scaffold(body:Center(child:Text('Database initialization failed: $e'))))); }
}
class ExpenseApp extends StatelessWidget {
  final ExpenseRepository repo;
  const ExpenseApp(this.repo,{super.key});
  @override Widget build(BuildContext context)=>MaterialApp(title:'ExpenseHub',theme:ThemeData(colorSchemeSeed:Colors.blue,brightness:Brightness.dark,useMaterial3:true),home:Home(repo));
}
String money(int minor)=> (minor/100).toStringAsFixed(2);
class Home extends StatefulWidget {
  final ExpenseRepository repo;
  const Home(this.repo,{super.key});
  @override State<Home> createState()=>_HomeState();
}
class _HomeState extends State<Home> {
  String workspace='work'; int tab=0; String search='';
  void refresh()=>setState((){});
  Future<void> edit([Map<String,Object?>? row]) async {
    final projects=await widget.repo.projects(); if(!mounted)return;
    final result=await Navigator.push<bool>(context,MaterialPageRoute(builder:(_)=>Editor(widget.repo,workspace,projects,row)));
    if(result==true && mounted)refresh();
  }
  Future<void> addProject() async {
    final c=TextEditingController();
    final name=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(title:const Text('New project'),content:TextField(controller:c,autofocus:true,decoration:const InputDecoration(labelText:'Project name')),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,c.text.trim()),child:const Text('Save'))]));
    c.dispose(); if(name!=null && name.isNotEmpty){await widget.repo.addProject(name);if(mounted)refresh();}
  }
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('ExpenseHub'),actions:[if(workspace=='work') IconButton(onPressed:addProject,icon:const Icon(Icons.create_new_folder_outlined),tooltip:'New project')]),floatingActionButton:FloatingActionButton.extended(onPressed:()=>edit(),icon:const Icon(Icons.add),label:const Text('Expense')),bottomNavigationBar:NavigationBar(selectedIndex:tab,onDestinationSelected:(i)=>setState(()=>tab=i),destinations:const [NavigationDestination(icon:Icon(Icons.dashboard_outlined),label:'Overview'),NavigationDestination(icon:Icon(Icons.receipt_long),label:'History'),NavigationDestination(icon:Icon(Icons.bar_chart),label:'Reports')]),body:SafeArea(child:Column(children:[Padding(padding:const EdgeInsets.all(12),child:SegmentedButton<String>(segments:const [ButtonSegment(value:'work',label:Text('Work'),icon:Icon(Icons.work_outline)),ButtonSegment(value:'personal',label:Text('Personal'),icon:Icon(Icons.person_outline))],selected:{workspace},onSelectionChanged:(v)=>setState((){workspace=v.first;search='';}))),Expanded(child:FutureBuilder<List<Map<String,Object?>>>(future:widget.repo.list(workspace),builder:(ctx,s){if(s.hasError)return Center(child:Text('Database error: ${s.error}'));if(!s.hasData)return const Center(child:CircularProgressIndicator());final rows=s.data!;final totals=<String,int>{};final groups=<String,int>{};for(final r in rows){final currency=r['currency'] as String;final amount=r['amount_minor'] as int;totals.update(currency,(v)=>v+amount,ifAbsent:()=>amount);final key='${r['category']} · $currency';groups.update(key,(v)=>v+amount,ifAbsent:()=>amount);}final filtered=rows.where((r)=>r.values.join(' ').toLowerCase().contains(search.toLowerCase())).toList();return ListView(padding:const EdgeInsets.fromLTRB(16,8,16,100),children:[if(tab==0)...[Card(child:Padding(padding:const EdgeInsets.all(20),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[const Text('Total recorded expenses'),if(totals.isEmpty)const Text('No expenses yet'),for(final e in totals.entries)Text('${e.key} ${money(e.value)}',style:Theme.of(context).textTheme.headlineMedium)]))),if(workspace=='work')OutlinedButton.icon(onPressed:addProject,icon:const Icon(Icons.add_business),label:const Text('Create project')),const Text('Recent expenses')],if(tab==1)TextField(key:ValueKey(workspace),onChanged:(v)=>setState(()=>search=v),decoration:const InputDecoration(prefixIcon:Icon(Icons.search),hintText:'Search expenses')),if(tab==2)...[const Text('All-time spending by category and currency'),for(final e in groups.entries)ListTile(title:Text(e.key),trailing:Text(money(e.value)))],if(tab!=2)for(final r in (tab==0?rows.take(5):filtered))Card(child:ListTile(onTap:()=>edit(r),leading:const Icon(Icons.receipt_outlined),title:Text(r['description'] as String),subtitle:Text('${r['category']} · ${r['project']}\n${r['date']} · ${r['source']}'),isThreeLine:true,trailing:Text('${r['currency']} ${money(r['amount_minor'] as int)}'))),if(rows.isEmpty)const Padding(padding:EdgeInsets.all(24),child:Text('Add your first expense to get started.'))]);}))])));
}
class Editor extends StatefulWidget {
 final ExpenseRepository repo;final String workspace;final List<String> projects;final Map<String,Object?>? row;
 const Editor(this.repo,this.workspace,this.projects,this.row,{super.key});
 @override State<Editor> createState()=>_EditorState();
}
class _EditorState extends State<Editor>{
 final form=GlobalKey<FormState>();late final TextEditingController description,amount,notes;late String currency,category,project,source,date;bool busy=false;
 List<String> get categories=>widget.workspace=='work'?['Materials','Civil works','Transport','Labor','Equipment','Food','Other']:['Food','Transport','Bills','Shopping','Health','Other'];
 List<String> get sources=>widget.workspace=='work'?['Company cash','Company card','Personal funds','Supplier credit']:['Cash','Bank','Card'];
 @override void initState(){super.initState();final r=widget.row;description=TextEditingController(text:r?['description'] as String?);amount=TextEditingController(text:r==null?'':money(r['amount_minor'] as int));notes=TextEditingController(text:r?['notes'] as String?);currency=r?['currency'] as String? ?? 'USD';category=r?['category'] as String? ?? categories.first;project=r?['project'] as String? ?? '';source=r?['source'] as String? ?? sources.first;date=r?['date'] as String? ?? DateTime.now().toIso8601String().substring(0,10);}
 @override void dispose(){description.dispose();amount.dispose();notes.dispose();super.dispose();}
 int? parseAmount(String s){final m=RegExp(r'^([0-9]{1,12})(?:\.([0-9]{1,2}))?$').firstMatch(s.trim());if(m==null)return null;return int.parse(m[1]!)*100+int.parse((m[2]??'').padRight(2,'0'));}
 Widget dropdown(String label,String value,List<String> options,ValueChanged<String> change)=>DropdownButtonFormField<String>(value:value,decoration:InputDecoration(labelText:label),items:options.map((v)=>DropdownMenuItem(value:v,child:Text(v.isEmpty?'No project':v))).toList(),onChanged:(v){if(v!=null)setState(()=>change(v));});
 Future<void> save()async{if(busy||!form.currentState!.validate())return;setState(()=>busy=true);try{await widget.repo.save({'id':widget.row?['id']??DateTime.now().microsecondsSinceEpoch.toString(),'workspace':widget.workspace,'description':description.text.trim(),'amount_minor':parseAmount(amount.text)!,'currency':currency,'category':category,'project':project,'source':source,'date':date,'notes':notes.text,'updated_at':DateTime.now().toUtc().toIso8601String()});if(mounted)Navigator.pop(context,true);}catch(e){if(mounted){setState(()=>busy=false);ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Save failed: $e')));}}}
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:Text(widget.row==null?'New expense':'Edit expense'),actions:[if(widget.row!=null)IconButton(icon:const Icon(Icons.delete_outline),onPressed:busy?null:()async{final yes=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(title:const Text('Delete expense?'),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Cancel')),TextButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Delete'))]));if(yes==true){await widget.repo.remove(widget.row!['id'] as String);if(mounted)Navigator.pop(context,true);}})]),body:Form(key:form,child:ListView(padding:const EdgeInsets.all(20),children:[TextFormField(controller:description,decoration:const InputDecoration(labelText:'Description'),validator:(v)=>v==null||v.trim().isEmpty?'Required':null),TextFormField(controller:amount,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Amount'),validator:(v)=>(parseAmount(v??'')??0)<=0?'Enter a positive amount (up to 2 decimals)':null),dropdown('Currency',currency,['USD','SYP','EUR','TRY','AED'],(v)=>currency=v),dropdown('Category',category,categories,(v)=>category=v),if(widget.workspace=='work')dropdown('Project',project,{'',...widget.projects,project}.toList(),(v)=>project=v),dropdown('Payment source',source,sources,(v)=>source=v),ListTile(contentPadding:EdgeInsets.zero,title:Text('Date: $date'),trailing:const Icon(Icons.calendar_today),onTap:()async{final d=await showDatePicker(context:context,initialDate:DateTime.parse(date),firstDate:DateTime(2000),lastDate:DateTime(2100));if(d!=null)setState(()=>date=d.toIso8601String().substring(0,10));}),TextFormField(controller:notes,decoration:const InputDecoration(labelText:'Notes'),maxLines:3),const SizedBox(height:24),FilledButton(onPressed:busy?null:save,child:const Text('Save expense'))])));
}
