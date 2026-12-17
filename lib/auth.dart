import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';

Future<String> deriveCredential(Map<String,String> args) async {
 final salt=base64Decode(args['salt']!);
 final key=await Pbkdf2(macAlgorithm:Hmac.sha256(),iterations:210000,bits:256).deriveKey(secretKey:SecretKey(utf8.encode(args['secret']!)),nonce:salt);
 return '${args['salt']}:${base64Encode(await key.extractBytes())}';
}
final auth=AuthState();
class AuthState extends ChangeNotifier {
 final storage=const FlutterSecureStorage();
 final biometrics=LocalAuthentication();
 bool ready=false, signedIn=false, locked=false, busy=false, biometric=false;
 String? email,pinHash,passwordHash,session;
 int failures=0; DateTime? retryAt;
 bool get registered=>passwordHash!=null;
 bool get pinEnabled=>pinHash!=null;
 bool get lockEnabled=>pinEnabled||biometric;
 Future<void> init() async {
  email=await storage.read(key:'account_email');
  passwordHash=await storage.read(key:'password_hash');
  pinHash=await storage.read(key:'pin_hash');
  biometric=await storage.read(key:'biometric')=='1';
  session=await storage.read(key:'session');
  signedIn=registered&&session=='1';locked=signedIn&&lockEnabled;
  ready=true;notifyListeners();
 }
 Future<String> hash(String secret,{String? salt}) async {
  final random=Random.secure();final bytes=salt==null?List<int>.generate(16,(_)=>random.nextInt(256)):base64Decode(salt);
  return compute(deriveCredential,{'secret':secret,'salt':base64Encode(bytes)});
 }
 Future<bool> matches(String secret,String? expected) async {
  if(expected==null)return false;final value=await hash(secret,salt:expected.split(':').first);if(value.length!=expected.length)return false;
  int diff=0;for(int i=0;i<value.length;i++){diff|=value.codeUnitAt(i)^expected.codeUnitAt(i);}return diff==0;
 }
 void checkDelay(){if(retryAt!=null&&DateTime.now().isBefore(retryAt!))throw StateError('Too many attempts. Try again in 30 seconds.');}
 void failure(){failures++;if(failures>=5){retryAt=DateTime.now().add(const Duration(seconds:30));failures=0;}}
 void success(){failures=0;retryAt=null;notifyListeners();}
 Future<void> register(String address,String password,bool remember) async {
  if(registered)throw StateError('An account already exists on this device');
  if(!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+throw StateError('Use a valid email and at least 8 password characters');
  final h=await hash(password);
  await storage.write(key:'account_email',value:address.trim().toLowerCase());await storage.write(key:'password_hash',value:h);
  email=address.trim().toLowerCase();passwordHash=h;await start(remember);
 }
 Future<void> login(String address,String password,bool remember) async {checkDelay();if(address.trim().toLowerCase()!=email||!await matches(password,passwordHash)){failure();throw StateError('Incorrect email or password');}await start(remember);}
 Future<void> start(bool remember) async {await storage.write(key:'session',value:remember?'1':'0');session=remember?'1':'0';signedIn=true;locked=false;success();}
 Future<void> logout() async {await storage.delete(key:'session');session=null;signedIn=false;locked=false;notifyListeners();}
 void lock(){if(signedIn&&lockEnabled&&!locked&&!busy){locked=true;notifyListeners();}}
 Future<void> unlock(String secret,{bool password=false}) async {checkDelay();if(!await matches(secret,password?passwordHash:pinHash)){failure();throw StateError('Incorrect credential');}locked=false;success();}
 Future<bool> bioPrompt() async {if(busy)return false;busy=true;try{return await biometrics.authenticate(localizedReason:'Unlock ExpenseHub',options:const AuthenticationOptions(biometricOnly:true,stickyAuth:true));}finally{busy=false;}}
 Future<void> unlockBio() async {if(!biometric)return;if(await bioPrompt()){locked=false;success();}}
 Future<void> changePin(String password,String pin) async {checkDelay();if(!await matches(password,passwordHash)){failure();throw StateError('Incorrect password');}if(pin.isNotEmpty&&!RegExp(r'^\d{6,12}$').hasMatch(pin))throw StateError('PIN must contain 6–12 digits');pinHash=pin.isEmpty?null:await hash(pin);if(pinHash==null){await storage.delete(key:'pin_hash');}else{await storage.write(key:'pin_hash',value:pinHash);}success();}
 Future<void> setBiometric(String password,bool enabled) async {checkDelay();if(!await matches(password,passwordHash)){failure();throw StateError('Incorrect password');}if(enabled&&!await bioPrompt())throw StateError('Biometric verification was not completed');await storage.write(key:'biometric',value:enabled?'1':'0');biometric=enabled;success();}
 Future<void> changePassword(String old,String next) async {checkDelay();if(!await matches(old,passwordHash)){failure();throw StateError('Incorrect password');}if(next.length<8)throw StateError('Use at least 8 characters');final h=await hash(next);await storage.write(key:'password_hash',value:h);passwordHash=h;success();}
}
class AuthGate extends StatefulWidget {
 final Widget child;
 const AuthGate({super.key,required this.child});
 @override State<AuthGate> createState()=>_AuthGateState();
}
class _AuthGateState extends State<AuthGate> with WidgetsBindingObserver {
 @override void initState(){super.initState();WidgetsBinding.instance.addObserver(this);}
 @override void dispose(){WidgetsBinding.instance.removeObserver(this);super.dispose();}
 @override void didChangeAppLifecycleState(AppLifecycleState state){if(state==AppLifecycleState.paused)auth.lock();}
 @override Widget build(BuildContext context)=>AnimatedBuilder(animation:auth,builder:(context,_){
  final blocked=!auth.signedIn||auth.locked;
  return Stack(fit:StackFit.expand,children:[ExcludeSemantics(excluding:blocked,child:ExcludeFocus(excluding:blocked,child:IgnorePointer(ignoring:blocked,child:widget.child))),if(blocked)Positioned.fill(child:HeroControllerScope.none(child:Navigator(key:ValueKey('auth:${auth.signedIn}:${auth.registered}:${auth.locked}'),onGenerateRoute:(_)=>MaterialPageRoute<void>(builder:(_)=>const Scaffold(body:SafeArea(child:UnlockForm()))))))]);
 });
}
class UnlockForm extends StatefulWidget {
 const UnlockForm({super.key});
 @override State<UnlockForm> createState()=>_UnlockFormState();
}
class _UnlockFormState extends State<UnlockForm> {
 String email='',secret='',error='';bool remember=true,working=false,usePassword=false;
 Future<void> run(Future<void> Function() action) async {if(working)return;FocusScope.of(context).unfocus();setState((){working=true;error='';});try{await action();}catch(e){if(mounted)setState(()=>error=e is StateError?e.message:e is PlatformException?'Secure storage / device authentication failed (${e.code}). Please retry.':'Authentication could not be completed. Please retry.');}finally{if(mounted)setState(()=>working=false);}}
 @override Widget build(BuildContext context){final lock=auth.signedIn&&auth.locked;final password=!lock||usePassword||!auth.pinEnabled;
 return Center(child:SingleChildScrollView(padding:const EdgeInsets.all(24),child:Column(mainAxisSize:MainAxisSize.min,children:[const Icon(Icons.lock_person,size:58),const Text('ExpenseHub',style:TextStyle(fontSize:30,fontWeight:FontWeight.bold)),Text(lock?'Unlock application':auth.registered?'Sign in':'Create your local account'),if(!lock&&!auth.registered)const Padding(padding:EdgeInsets.only(top:12),child:Text('Use a valid email address and a password of at least 8 characters. No internet connection is required.')),if(!lock)TextField(onChanged:(v)=>email=v,keyboardType:TextInputType.emailAddress,decoration:const InputDecoration(labelText:'Email')),TextField(key:ValueKey(password),onChanged:(v)=>secret=v,obscureText:true,keyboardType:password?TextInputType.text:TextInputType.number,decoration:InputDecoration(labelText:password?'Password':'PIN')),if(!lock)CheckboxListTile(value:remember,title:const Text('Remember login'),onChanged:(v)=>setState(()=>remember=v??true)),if(error.isNotEmpty)Text(error,style:TextStyle(color:Theme.of(context).colorScheme.error)),const SizedBox(height:16),FilledButton(onPressed:working?null:()=>run(()=>lock?auth.unlock(secret,password:password):auth.registered?auth.login(email,secret,remember):auth.register(email,secret,remember)),child:working?const Row(mainAxisSize:MainAxisSize.min,children:[SizedBox(width:18,height:18,child:CircularProgressIndicator(strokeWidth:2)),SizedBox(width:12),Text('Processing…')]):Text(lock?'Unlock':auth.registered?'Login':'Register')),if(lock&&auth.biometric)OutlinedButton.icon(onPressed:working?null:()=>run(auth.unlockBio),icon:const Icon(Icons.fingerprint),label:const Text('Use fingerprint / biometrics')),if(lock&&auth.pinEnabled)TextButton(onPressed:()=>setState((){usePassword=!usePassword;secret='';}),child:Text(usePassword?'Use PIN':'Use account password'))])));
 }
}
class SecurityPage extends StatefulWidget {
 const SecurityPage({super.key});
 @override State<SecurityPage> createState()=>_SecurityPageState();
}
class _SecurityPageState extends State<SecurityPage> {
 Future<void> prompt(String title,Future<void> Function(String,String) action,{String? second}) async {
  String password='',value='';
  final ok=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(title:Text(title),content:Column(mainAxisSize:MainAxisSize.min,children:[TextField(obscureText:true,onChanged:(v)=>password=v,decoration:const InputDecoration(labelText:'Current password')),if(second!=null)TextField(obscureText:true,onChanged:(v)=>value=v,decoration:InputDecoration(labelText:second))]),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Confirm'))]));
  if(ok!=true)return;try{await action(password,value);if(mounted)setState((){});}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e is StateError?e.message:'Authentication failed')));}
 }
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Security')),body:AnimatedBuilder(animation:auth,builder:(context,_)=>ListView(children:[ListTile(title:const Text('Account email'),subtitle:Text(auth.email??'')),ListTile(leading:const Icon(Icons.pin),title:Text(auth.pinEnabled?'Change PIN':'Set PIN'),subtitle:const Text('6–12 digits'),onTap:()=>prompt('Set PIN',auth.changePin,second:'New PIN')),if(auth.pinEnabled)ListTile(title:const Text('Remove PIN'),onTap:()=>prompt('Remove PIN',(p,_)=>auth.changePin(p,''))),SwitchListTile(secondary:const Icon(Icons.fingerprint),title:const Text('Fingerprint / biometric lock'),value:auth.biometric,onChanged:(v)=>prompt('Confirm biometric setting',(p,_)=>auth.setBiometric(p,v))),ListTile(title:const Text('Change password'),onTap:()=>prompt('Change password',auth.changePassword,second:'New password')),if(auth.lockEnabled)ListTile(title:const Text('Lock now'),onTap:auth.lock),ListTile(title:const Text('Logout'),onTap:() async {Navigator.of(context).popUntil((r)=>r.isFirst);await auth.logout();})])));
}
).hasMatch(address.trim())||password.length<8)throw StateError('Use a valid email and at least 8 password characters');
  final h=await hash(password);
  await storage.write(key:'account_email',value:address.trim().toLowerCase());await storage.write(key:'password_hash',value:h);
  email=address.trim().toLowerCase();passwordHash=h;await start(remember);
 }
 Future<void> login(String address,String password,bool remember) async {checkDelay();if(address.trim().toLowerCase()!=email||!await matches(password,passwordHash)){failure();throw StateError('Incorrect email or password');}await start(remember);}
 Future<void> start(bool remember) async {await storage.write(key:'session',value:remember?'1':'0');session=remember?'1':'0';signedIn=true;locked=false;success();}
 Future<void> logout() async {await storage.delete(key:'session');session=null;signedIn=false;locked=false;notifyListeners();}
 void lock(){if(signedIn&&lockEnabled&&!locked&&!busy){locked=true;notifyListeners();}}
 Future<void> unlock(String secret,{bool password=false}) async {checkDelay();if(!await matches(secret,password?passwordHash:pinHash)){failure();throw StateError('Incorrect credential');}locked=false;success();}
 Future<bool> bioPrompt() async {if(busy)return false;busy=true;try{return await biometrics.authenticate(localizedReason:'Unlock ExpenseHub',options:const AuthenticationOptions(biometricOnly:true,stickyAuth:true));}finally{busy=false;}}
 Future<void> unlockBio() async {if(!biometric)return;if(await bioPrompt()){locked=false;success();}}
 Future<void> changePin(String password,String pin) async {checkDelay();if(!await matches(password,passwordHash)){failure();throw StateError('Incorrect password');}if(pin.isNotEmpty&&!RegExp(r'^\d{6,12}$').hasMatch(pin))throw StateError('PIN must contain 6–12 digits');pinHash=pin.isEmpty?null:await hash(pin);if(pinHash==null){await storage.delete(key:'pin_hash');}else{await storage.write(key:'pin_hash',value:pinHash);}success();}
 Future<void> setBiometric(String password,bool enabled) async {checkDelay();if(!await matches(password,passwordHash)){failure();throw StateError('Incorrect password');}if(enabled&&!await bioPrompt())throw StateError('Biometric verification was not completed');await storage.write(key:'biometric',value:enabled?'1':'0');biometric=enabled;success();}
 Future<void> changePassword(String old,String next) async {checkDelay();if(!await matches(old,passwordHash)){failure();throw StateError('Incorrect password');}if(next.length<8)throw StateError('Use at least 8 characters');final h=await hash(next);await storage.write(key:'password_hash',value:h);passwordHash=h;success();}
}
class AuthGate extends StatefulWidget {
 final Widget child;
 const AuthGate({super.key,required this.child});
 @override State<AuthGate> createState()=>_AuthGateState();
}
class _AuthGateState extends State<AuthGate> with WidgetsBindingObserver {
 @override void initState(){super.initState();WidgetsBinding.instance.addObserver(this);}
 @override void dispose(){WidgetsBinding.instance.removeObserver(this);super.dispose();}
 @override void didChangeAppLifecycleState(AppLifecycleState state){if(state==AppLifecycleState.paused)auth.lock();}
 @override Widget build(BuildContext context)=>AnimatedBuilder(animation:auth,builder:(context,_){
  final blocked=!auth.signedIn||auth.locked;
  return Stack(fit:StackFit.expand,children:[ExcludeSemantics(excluding:blocked,child:IgnorePointer(ignoring:blocked,child:widget.child)),if(blocked)Positioned.fill(child:Material(color:Theme.of(context).scaffoldBackgroundColor,child:SafeArea(child:UnlockForm(key:ValueKey('${auth.signedIn}:${auth.registered}:${auth.locked}')))))]);
 });
}
class UnlockForm extends StatefulWidget {
 const UnlockForm({super.key});
 @override State<UnlockForm> createState()=>_UnlockFormState();
}
class _UnlockFormState extends State<UnlockForm> {
 String email='',secret='',error='';bool remember=true,working=false,usePassword=false;
 Future<void> run(Future<void> Function() action) async {if(working)return;setState(()=>{working=true,error=''});try{await action();}catch(e){if(mounted)setState(()=>error=e is StateError?e.message:'Authentication could not be completed');}finally{if(mounted)setState(()=>working=false);}}
 @override Widget build(BuildContext context){final lock=auth.signedIn&&auth.locked;final password=!lock||usePassword||!auth.pinEnabled;
 return Center(child:SingleChildScrollView(padding:const EdgeInsets.all(24),child:Column(mainAxisSize:MainAxisSize.min,children:[const Icon(Icons.lock_person,size:58),const Text('ExpenseHub',style:TextStyle(fontSize:30,fontWeight:FontWeight.bold)),Text(lock?'Unlock application':auth.registered?'Sign in':'Create your local account'),if(!lock)TextField(onChanged:(v)=>email=v,keyboardType:TextInputType.emailAddress,decoration:const InputDecoration(labelText:'Email')),TextField(key:ValueKey(password),onChanged:(v)=>secret=v,obscureText:true,keyboardType:password?TextInputType.text:TextInputType.number,decoration:InputDecoration(labelText:password?'Password':'PIN')),if(!lock)CheckboxListTile(value:remember,title:const Text('Remember login'),onChanged:(v)=>setState(()=>remember=v??true)),if(error.isNotEmpty)Text(error,style:TextStyle(color:Theme.of(context).colorScheme.error)),const SizedBox(height:16),FilledButton(onPressed:working?null:()=>run(()=>lock?auth.unlock(secret,password:password):auth.registered?auth.login(email,secret,remember):auth.register(email,secret,remember)),child:Text(lock?'Unlock':auth.registered?'Login':'Register')),if(lock&&auth.biometric)OutlinedButton.icon(onPressed:working?null:()=>run(auth.unlockBio),icon:const Icon(Icons.fingerprint),label:const Text('Use fingerprint / biometrics')),if(lock&&auth.pinEnabled)TextButton(onPressed:()=>setState((){usePassword=!usePassword;secret='';}),child:Text(usePassword?'Use PIN':'Use account password'))])));
 }
}
class SecurityPage extends StatefulWidget {
 const SecurityPage({super.key});
 @override State<SecurityPage> createState()=>_SecurityPageState();
}
class _SecurityPageState extends State<SecurityPage> {
 Future<void> prompt(String title,Future<void> Function(String,String) action,{String? second}) async {
  String password='',value='';
  final ok=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(title:Text(title),content:Column(mainAxisSize:MainAxisSize.min,children:[TextField(obscureText:true,onChanged:(v)=>password=v,decoration:const InputDecoration(labelText:'Current password')),if(second!=null)TextField(obscureText:true,onChanged:(v)=>value=v,decoration:InputDecoration(labelText:second))]),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Confirm'))]));
  if(ok!=true)return;try{await action(password,value);if(mounted)setState((){});}catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e is StateError?e.message:'Authentication failed')));}
 }
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Security')),body:AnimatedBuilder(animation:auth,builder:(context,_)=>ListView(children:[ListTile(title:const Text('Account email'),subtitle:Text(auth.email??'')),ListTile(leading:const Icon(Icons.pin),title:Text(auth.pinEnabled?'Change PIN':'Set PIN'),subtitle:const Text('6–12 digits'),onTap:()=>prompt('Set PIN',auth.changePin,second:'New PIN')),if(auth.pinEnabled)ListTile(title:const Text('Remove PIN'),onTap:()=>prompt('Remove PIN',(p,_)=>auth.changePin(p,''))),SwitchListTile(secondary:const Icon(Icons.fingerprint),title:const Text('Fingerprint / biometric lock'),value:auth.biometric,onChanged:(v)=>prompt('Confirm biometric setting',(p,_)=>auth.setBiometric(p,v))),ListTile(title:const Text('Change password'),onTap:()=>prompt('Change password',auth.changePassword,second:'New password')),if(auth.lockEnabled)ListTile(title:const Text('Lock now'),onTap:auth.lock),ListTile(title:const Text('Logout'),onTap:() async {Navigator.of(context).popUntil((r)=>r.isFirst);await auth.logout();})])));
}
