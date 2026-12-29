import 'package:flutter/material.dart';
import 'ivy_theme.dart';
import 'monthly_budget.dart';
import 'planner_service.dart';
import 'store.dart';
import 'advanced.dart';

const _weekdays=['Mon','Tue','Wed','Thu','Fri','Sat','Sun'];
const _allocation={'all':'Every day','work':'Workdays only','off':'Days off & holidays'};

class MonthlyBudgetPage extends StatefulWidget {
  final SqliteRepository repo;
  final String initialScope;
  final DateTime? initialDate;
  final int? focusCategory;
  const MonthlyBudgetPage(this.repo,{super.key,this.initialScope='personal',this.initialDate,this.focusCategory});
  @override State<MonthlyBudgetPage> createState()=>_MonthlyBudgetPageState();
}

class _MonthlyBudgetPageState extends State<MonthlyBudgetPage> {
  late final service=MonthlyBudgetService(widget.repo);
  late String scope=widget.initialScope=='work'?'work':'personal';
  late DateTime selected=calendarDay(widget.initialDate??DateTime.now());
  DateTime get month=>budgetMonthStart(selected);
  late Future<MonthlyBudgetSnapshot?> data=service.load(scope,month);
  bool busy=false;
  void refresh(){if(mounted)setState(()=>data=service.load(scope,month));}
  void message(Object value){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('$value')));}
  Future<void> run(Future<void> Function() action)async{
    if(busy)return;
    setState(()=>busy=true);
    try{await action();refresh();}catch(e){message(e);}finally{if(mounted)setState(()=>busy=false);}
  }
  void changeMonth(int delta){
    final next=DateTime(month.year,month.month+delta);
    if(next.year<2000||next.year>2100)return;
    setState(()=>selected=budgetMonth(next)==budgetMonth(DateTime.now())?calendarDay(DateTime.now()):next);refresh();
  }
  Future<void> settings(MonthlyBudgetSnapshot? b)async{
    final currencies=(await widget.repo.db.query('currencies',orderBy:'code')).map((r)=>r['code'] as String).toList();
    final prefs=await widget.repo.db.query('preferences',where:"key='default_currency'");
    if(!mounted)return;
    if(currencies.isEmpty){message('Add a currency in Settings first.');return;}
    final fallback=prefs.isEmpty?'USD':prefs.single['value'] as String;
    String currency=b?.currency??(currencies.contains(fallback)?fallback:currencies.first);
    if(!currencies.contains(currency))currencies.add(currency);
    int mask=b?.mask??31,week=b?.weekStart??1,warning=b?.warning??80;
    bool alerts=b?.alerts??true;
    final result=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(builder:(c,set)=>AlertDialog(
      scrollable:true,title:Text(b==null?'Create monthly budget':'Budget settings'),
      content:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text('${scope=='personal'?'Personal':'Work'} · ${MaterialLocalizations.of(context).formatMonthYear(month)}'),
        IvyField(DropdownButtonFormField<String>(isExpanded:true,value:currency,decoration:const InputDecoration(labelText:'Budget currency'),items:[for(final v in currencies)DropdownMenuItem(value:v,child:Text(v))],onChanged:b!=null&&b.categories.isNotEmpty?null:(v)=>set(()=>currency=v!))),
        const Text('Regular workdays',style:TextStyle(fontWeight:FontWeight.bold)),const SizedBox(height:8),
        Wrap(spacing:6,runSpacing:4,children:[for(var i=0;i<7;i++)FilterChip(label:Text(_weekdays[i]),selected:(mask&(1<<i))!=0,onSelected:(yes)=>set(()=>mask=yes?mask|(1<<i):mask&~(1<<i)))]),
        const SizedBox(height:12),const Text('Unselected weekdays are days off. Tap individual dates in the calendar to override.'),
        IvyField(DropdownButtonFormField<int>(isExpanded:true,value:week,decoration:const InputDecoration(labelText:'Week starts on'),items:[for(var i=1;i<=7;i++)DropdownMenuItem(value:i,child:Text(_weekdays[i-1]))],onChanged:(v)=>set(()=>week=v!))),
        SwitchListTile(contentPadding:EdgeInsets.zero,value:alerts,onChanged:(v)=>set(()=>alerts=v),title:const Text('Daily, weekly and monthly alerts')),
        if(alerts)...[Text('Early warning at $warning%'),Slider(value:warning.toDouble(),min:10,max:95,divisions:17,label:'$warning%',onChanged:(v)=>set(()=>warning=v.round()))],
      ]),
      actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Save'))],
    )));
    if(result==true&&mounted)await run(()=>service.savePlan(scope,month,currency,mask,week,warning,alerts,id:b?.id));
  }
  Future<void> editCategory(MonthlyBudgetSnapshot b,[MonthlyCategory? line])async{
    final types=(await widget.repo.db.query('expense_types',where:'workspace=?',whereArgs:[b.workspace],orderBy:'name COLLATE NOCASE')).map((r)=>r['name'] as String).toList();
    if(!mounted)return;
    final taken=b.categories.where((c)=>c.id!=line?.id).map((c)=>c.category).toSet();
    final available=types.where((t)=>!taken.contains(t)).toList();
    String? category=line?.category;
    String query='',amount=line==null?'':moneyText(line.amount),allocation=line?.allocation??'all';
    bool createType=false,more=false;
    final result=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(builder:(c,set){
      final matches=available.where((t)=>t.toLowerCase().contains(query.trim().toLowerCase())).toList();
      final validNew=query.trim().isNotEmpty&&query.trim().length<=100&&!types.any((t)=>t.toLowerCase()==query.trim().toLowerCase());
      final value=moneyMinor(amount);
      return AlertDialog(scrollable:true,title:Text(line==null?'Add category budget':'Edit category budget'),content:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
        IvyField(TextFormField(initialValue:'',onTapOutside:(_)=>FocusManager.instance.primaryFocus?.unfocus(),onChanged:(v)=>set((){query=v;more=false;}),decoration:const InputDecoration(labelText:'Search categories',prefixIcon:Icon(Icons.search)))),
        if(category!=null)ListTile(contentPadding:EdgeInsets.zero,leading:const Icon(Icons.check_circle),title:Text(category!),subtitle:Text(createType?'New expense category':'Selected category')),
        for(final name in matches.take(more?matches.length:5))RadioListTile<String>(contentPadding:EdgeInsets.zero,value:name,groupValue:createType?null:category,title:Text(name),onChanged:(v)=>set((){category=v;createType=false;})),
        if(matches.length>5&&!more)TextButton(onPressed:()=>set(()=>more=true),child:Text('Show all ${matches.length}')),
        if(validNew)TextButton.icon(onPressed:()=>set((){category=query.trim();createType=true;}),icon:const Icon(Icons.add),label:Text('Create "${query.trim()}"')),
        if(matches.isEmpty&&!validNew)const Text('No matching unused categories.'),
        IvyField(TextFormField(initialValue:amount,onTapOutside:(_)=>FocusManager.instance.primaryFocus?.unfocus(),keyboardType:const TextInputType.numberWithOptions(decimal:true),onChanged:(v)=>set(()=>amount=v),decoration:InputDecoration(labelText:'Monthly amount (${b.currency})'))),
        IvyField(DropdownButtonFormField<String>(isExpanded:true,value:allocation,decoration:const InputDecoration(labelText:'Allocate to'),items:[for(final entry in _allocation.entries)DropdownMenuItem(value:entry.key,child:Text(entry.value))],onChanged:(v)=>set(()=>allocation=v!))),
        if(value!=null&&value>0)Builder(builder:(_){final count=allocateBudget(month,value,allocation,b.mask,b.overrides).length;return Text(count==0?'No eligible days. This amount stays unallocated until the calendar is changed.':'$count eligible days · about ${b.currency} ${moneyText(value/count)} per eligible day.');}),
      ]),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Cancel')),FilledButton(onPressed:category==null||value==null||value<=0?null:()=>Navigator.pop(c,true),child:const Text('Save'))]);
    }));
    if(result==true&&mounted)await run(()=>service.saveCategory(b,category!,moneyMinor(amount)!,allocation,id:line?.id,createType:createType));
  }
  Future<void> remove(MonthlyBudgetSnapshot b,[MonthlyCategory? c])async{
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:Text(c==null?'Delete this month’s budget?':'Remove ${c.category}?'),content:const Text('Only budget rules are removed. Recorded expenses, planned payments and wallet balances are unchanged.'),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Delete'))]));
    if(ok==true&&mounted)await run(()=>c==null?service.removePlan(b):service.removeCategory(b,c.id));
  }
  Future<void> daySettings(MonthlyBudgetSnapshot b)async{
    final day=selected;
    final choice=await showModalBottomSheet<String>(context:context,builder:(c)=>SafeArea(child:Column(mainAxisSize:MainAxisSize.min,children:[
      ListTile(title:Text(planDate(day)),subtitle:const Text('Change this date only')),
      for(final v in ['work','off','holiday','default'])ListTile(leading:Icon(v=='work'?Icons.work_outline:v=='holiday'?Icons.celebration_outlined:v=='off'?Icons.weekend_outlined:Icons.restore),title:Text(v=='work'?'Workday':v=='off'?'Day off':v=='holiday'?'Holiday':'Use regular schedule'),onTap:()=>Navigator.pop(c,v)),
    ])));
    if(choice!=null&&mounted)await run(()=>service.setDay(b,day,choice=='default'?null:choice));
  }
  String money(MonthlyBudgetSnapshot b,int n)=>'${b.currency} ${moneyText(n)}';
  Widget metric(String name,String value,{Color? color})=>Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(name,style:Theme.of(context).textTheme.labelMedium),const SizedBox(height:4),Text(value,style:Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight:FontWeight.w800,color:color))]));
  Widget progress(BudgetAmounts value){
    final c=Theme.of(context).colorScheme;
    return ClipRRect(borderRadius:BorderRadius.circular(9),child:LinearProgressIndicator(minHeight:7,value:value.limit>0?(value.spent/value.limit).clamp(0,1).toDouble():value.spent>0?1:0,color:value.spent>value.limit?c.error:c.primary));
  }
  Widget periodCard(MonthlyBudgetSnapshot b,String title,String subtitle,BudgetAmounts value){
    final cs=Theme.of(context).colorScheme;
    return Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text(title,style:Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight:FontWeight.bold)),Text(subtitle,style:Theme.of(context).textTheme.bodySmall),const SizedBox(height:12),
      Row(crossAxisAlignment:CrossAxisAlignment.start,children:[metric('Expected',money(b,value.limit)),const SizedBox(width:8),metric('Recorded',money(b,value.spent))]),
      const SizedBox(height:9),progress(value),const SizedBox(height:9),
      Row(crossAxisAlignment:CrossAxisAlignment.start,children:[metric('Remaining',money(b,value.remaining),color:value.remaining<0?cs.error:cs.primary),const SizedBox(width:8),metric('After plans',money(b,value.afterPlans),color:value.afterPlans<0?cs.error:null)]),
      if(value.pending>0)Padding(padding:const EdgeInsets.only(top:6),child:Text('Pending spending: ${money(b,value.pending)}',style:Theme.of(context).textTheme.bodySmall)),
      if(!value.complete)Text('${value.missing} recorded and ${value.missingPending} pending items lack exchange rates. Totals are incomplete.',style:TextStyle(color:cs.error)),
    ])));
  }
  Widget calendar(MonthlyBudgetSnapshot b){
    final cs=Theme.of(context).colorScheme;
    final count=DateTime(month.year,month.month+1,0).day,leading=(month.weekday-b.weekStart+7)%7;
    const dayLabel={'work':'Workday','off':'Day off','holiday':'Holiday'};
    return Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Row(children:[Expanded(child:Text('Budget calendar',style:Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight:FontWeight.bold))),IconButton(tooltip:'Change selected day type',onPressed:busy?null:()=>daySettings(b),icon:const Icon(Icons.edit_calendar_outlined))]),
      Wrap(spacing:12,runSpacing:6,children:[for(final k in ['work','off','holiday'])Row(mainAxisSize:MainAxisSize.min,children:[Icon(k=='work'?Icons.work_outline:k=='off'?Icons.weekend_outlined:Icons.celebration_outlined,size:16,color:k=='work'?cs.primary:k=='off'?cs.tertiary:cs.secondary),const SizedBox(width:4),Text(dayLabel[k]!,style:Theme.of(context).textTheme.bodySmall)])]),
      const SizedBox(height:10),
      Row(children:[for(var i=0;i<7;i++)Expanded(child:Text(_weekdays[(b.weekStart-1+i)%7],textAlign:TextAlign.center,style:Theme.of(context).textTheme.labelSmall))]),
      const SizedBox(height:5),
      GridView.builder(shrinkWrap:true,physics:const NeverScrollableScrollPhysics(),itemCount:leading+count,gridDelegate:const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount:7,mainAxisSpacing:3,crossAxisSpacing:3,mainAxisExtent:44),itemBuilder:(c,index){
        final n=index-leading+1;if(n<1)return const SizedBox.shrink();
        final date=DateTime(month.year,month.month,n),kind=b.kind(date),v=b.day(date),active=n==selected.day;
        final tone=v.spent>v.limit?cs.error:kind=='work'?cs.primary:kind=='off'?cs.tertiary:cs.secondary;
        return Semantics(button:true,selected:active,label:'${planDate(date)}, ${dayLabel[kind]}, ${money(b,v.limit)} expected',child:InkWell(onTap:()=>setState(()=>selected=date),onLongPress:busy?null:(){setState(()=>selected=date);daySettings(b);},borderRadius:BorderRadius.circular(9),child:Container(decoration:BoxDecoration(color:active?tone:tone.withOpacity(.10),borderRadius:BorderRadius.circular(9),border:b.overrides.containsKey(planDate(date))&&!active?Border.all(color:tone):null),child:Column(mainAxisAlignment:MainAxisAlignment.center,children:[Text('$n',style:TextStyle(color:active?cs.surface:tone,fontWeight:FontWeight.bold)),Icon(v.spent>v.limit?Icons.warning_amber:kind=='work'?Icons.work_outline:kind=='off'?Icons.weekend_outlined:Icons.celebration_outlined,size:13,color:active?cs.surface:tone)]))));
      }),
      const SizedBox(height:8),
      ListTile(contentPadding:EdgeInsets.zero,title:Text('${planDate(selected)} · ${dayLabel[b.kind(selected)]}'),subtitle:const Text('Tap a date to view its budget. Long press to change its type.'),trailing:IconButton(tooltip:'Set day type',icon:const Icon(Icons.tune),onPressed:busy?null:()=>daySettings(b))),
    ])));
  }
  Widget lineCard(MonthlyBudgetSnapshot b,MonthlyCategory c){
    final cs=Theme.of(context).colorScheme;
    final all=c.between(b.first,b.last),d=c.between(planDate(selected),planDate(selected)),w=b.week(selected),weekly=c.between(w.$1,w.$2);
    final stat=BudgetAmounts(limit:c.amount,spent:all.spent,pending:all.pending,missing:all.missing,missingPending:all.missingPending);
    final pace=budgetMonth(DateTime.now())==budgetMonth(b.month)?b.pace(c,calendarDay(DateTime.now())):null;
    return Card(shape:widget.focusCategory==c.id?RoundedRectangleBorder(borderRadius:BorderRadius.circular(18),side:BorderSide(color:cs.primary,width:2)):null,child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Row(children:[Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(c.category,style:Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight:FontWeight.bold)),Text('${_allocation[c.allocation]} · ${c.targets.length} days',style:Theme.of(context).textTheme.bodySmall)])),PopupMenuButton<String>(enabled:!busy,onSelected:(v)=>v=='edit'?editCategory(b,c):remove(b,c),itemBuilder:(_)=>const [PopupMenuItem(value:'edit',child:Text('Edit')),PopupMenuItem(value:'delete',child:Text('Delete'))])]),
      Text('${money(b,stat.spent)} / ${money(b,c.amount)}',style:Theme.of(context).textTheme.titleSmall),const SizedBox(height:8),progress(stat),const SizedBox(height:8),
      Row(crossAxisAlignment:CrossAxisAlignment.start,children:[metric('Selected day',money(b,d.limit)),const SizedBox(width:8),metric('Selected week',money(b,weekly.limit))]),
      Text('Day spent ${money(b,d.spent)} · Week spent ${money(b,weekly.spent)}',style:Theme.of(context).textTheme.bodySmall),
      const SizedBox(height:4),Text('Month remaining: ${money(b,stat.remaining)}${all.pending>0?' · After plans: ${money(b,stat.afterPlans)}':''}',style:TextStyle(color:stat.remaining<0?cs.error:cs.onSurface)),
      if(pace!=null)Text('Suggested remaining pace: ${money(b,pace)} / eligible day',style:Theme.of(context).textTheme.bodySmall),
      if(c.targets.isEmpty)Text('No eligible days. Change allocation or work calendar.',style:TextStyle(color:cs.error)),
      if(!stat.complete)Text('Some amounts lack exchange rates.',style:TextStyle(color:cs.error)),
    ])));
  }

  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Monthly budget'),actions:[IconButton(tooltip:'Project and traditional budgets',icon:const Icon(Icons.account_tree_outlined),onPressed:()=>Navigator.push(context,MaterialPageRoute(builder:(_)=>FinancePage(widget.repo,'budgets',showMonthlyLink:false))))]),body:FutureBuilder<MonthlyBudgetSnapshot?>(future:data,builder:(context,s){
    if(s.connectionState!=ConnectionState.done)return const Center(child:CircularProgressIndicator());
    if(s.hasError)return Center(child:Padding(padding:const EdgeInsets.all(16),child:Column(mainAxisSize:MainAxisSize.min,children:[Text('Could not load budget: ${s.error}'),TextButton(onPressed:refresh,child:const Text('Retry'))])));
    final b=s.data;
    return RefreshIndicator(onRefresh:()async{refresh();await data;},child:ListView(physics:const AlwaysScrollableScrollPhysics(),padding:const EdgeInsets.fromLTRB(14,8,14,32),children:[
      SegmentedButton<String>(segments:const [ButtonSegment(value:'personal',label:Text('Personal')),ButtonSegment(value:'work',label:Text('Work'))],selected:{scope},onSelectionChanged:busy?null:(v){setState(()=>scope=v.first);refresh();}),
      const SizedBox(height:8),
      Row(children:[IconButton(tooltip:'Previous month',onPressed:busy?null:()=>changeMonth(-1),icon:const Icon(Icons.chevron_left)),Expanded(child:Text(MaterialLocalizations.of(context).formatMonthYear(month),textAlign:TextAlign.center,style:Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight:FontWeight.bold))),IconButton(tooltip:'Next month',onPressed:busy?null:()=>changeMonth(1),icon:const Icon(Icons.chevron_right))]),
      if(busy)const LinearProgressIndicator(),
      if(b==null)...[
        Card(child:Padding(padding:const EdgeInsets.all(20),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Icon(Icons.calendar_month,size:42,color:Theme.of(context).colorScheme.primary),const SizedBox(height:12),Text('Plan your month',style:Theme.of(context).textTheme.headlineSmall),const SizedBox(height:8),const Text('Set category amounts, then allocate them over your workdays and days off. Recorded expenses automatically count toward your budget.'),const SizedBox(height:16),FilledButton.icon(onPressed:busy?null:()=>settings(null),icon:const Icon(Icons.add),label:const Text('Create monthly budget')),OutlinedButton.icon(onPressed:busy?null:()=>run(()=>service.copyPrevious(scope,month)),icon:const Icon(Icons.copy_all),label:const Text('Copy previous month'))]))),
      ]else...[
        Container(padding:const EdgeInsets.all(18),decoration:BoxDecoration(gradient:LinearGradient(colors:[Theme.of(context).colorScheme.primaryContainer,Theme.of(context).colorScheme.surfaceContainerHighest]),borderRadius:BorderRadius.circular(22)),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Row(children:[const Expanded(child:Text('Monthly allowance',style:TextStyle(fontWeight:FontWeight.w700))),IconButton(tooltip:'Budget settings',onPressed:busy?null:()=>settings(b),icon:const Icon(Icons.settings_outlined))]),
          Text(money(b,b.totalLimit),style:Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight:FontWeight.w800)),const SizedBox(height:10),progress(b.total),const SizedBox(height:12),
          Row(crossAxisAlignment:CrossAxisAlignment.start,children:[metric('Recorded',money(b,b.total.spent)),const SizedBox(width:8),metric('Remaining',money(b,b.total.remaining),color:b.total.remaining<0?Theme.of(context).colorScheme.error:null)]),
          const SizedBox(height:8),Text('After upcoming plans: ${money(b,b.total.afterPlans)}'),
          if(b.unallocated>0)Text('${money(b,b.unallocated)} not allocated to dates.'),
          if(!b.total.complete)Text('Missing exchange rates: ${b.total.missing} expenses, ${b.total.missingPending} plans. Totals are incomplete.',style:TextStyle(color:Theme.of(context).colorScheme.error)),
        ])),
        const SizedBox(height:8),
        calendar(b),
        periodCard(b,'Daily budget',planDate(selected),b.day(selected)),
        periodCard(b,'Weekly budget','${b.week(selected).$1} to ${b.week(selected).$2} · within this month',b.weekAmounts(selected)),
        Row(children:[Expanded(child:Text('Categories',style:Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight:FontWeight.bold))),TextButton.icon(onPressed:busy?null:()=>editCategory(b),icon:const Icon(Icons.add),label:const Text('Add'))]),
        if(b.categories.isEmpty)const Padding(padding:EdgeInsets.symmetric(vertical:12),child:Text('Add Food, Transport, Entertainment or any expense category.')),
        for(final c in b.categories)lineCard(b,c),
        if(b.other(b.first,b.last).spent>0||b.other(b.first,b.last).pending>0||!b.other(b.first,b.last).complete)
          periodCard(b,'Unbudgeted spending','Other categories count toward your overall allowance.',b.other(b.first,b.last)),
        const SizedBox(height:6),
        const Text('Pending includes only the next unresolved spending occurrence per recurring plan in this month. Recorded amounts use the existing dated exchange rates. Daily and weekly targets are fixed allocations; the suggested pace does not automatically change the rules.'),
        TextButton.icon(onPressed:busy?null:()=>remove(b),icon:const Icon(Icons.delete_outline),label:const Text('Delete month budget')),
      ],
    ]));
  }));
}
