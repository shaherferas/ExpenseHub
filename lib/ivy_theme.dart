// SPDX-License-Identifier: GPL-3.0-only
// Palette adapted from Ivy Wallet's IvyColors.kt (Ivy Apps, GPL-3.0).
import 'package:flutter/material.dart';

const ivyPurple=Color(0xff5c3df5);
const ivyGreen=Color(0xff12b880);
const ivyLightPurple=Color(0xff9987f5);
const ivyBlack=Color(0xff09090a);
const ivyWhite=Color(0xfffafafc);
const ivyRed=Color(0xfff53d3d);
ThemeData ivyTheme(Brightness brightness,{bool amoled=false}){
  final dark=brightness==Brightness.dark;
  final bg=dark?(amoled?Colors.black:ivyBlack):ivyWhite;
  final surface=dark?(amoled?const Color(0xff101012):const Color(0xff1c1c1f)):Colors.white;
  final scheme=ColorScheme.fromSeed(seedColor:ivyPurple,brightness:brightness).copyWith(
    primary:dark?ivyLightPurple:ivyPurple,secondary:dark?const Color(0xff5ae0b4):const Color(0xff0c7a56),
    error:dark?const Color(0xfff5abab):const Color(0xffb52a2a),
    surface:surface,onSurface:dark?ivyWhite:ivyBlack,onPrimary:dark?ivyBlack:Colors.white,
    surfaceContainerHighest:dark?const Color(0xff303033):const Color(0xffebebf0));
  return ThemeData(useMaterial3:true,colorScheme:scheme,scaffoldBackgroundColor:bg,
    appBarTheme:AppBarTheme(backgroundColor:bg,foregroundColor:scheme.onSurface,centerTitle:false,elevation:0,scrolledUnderElevation:0,titleTextStyle:TextStyle(fontSize:22,fontWeight:FontWeight.w700,color:scheme.onSurface)),
    cardTheme:CardThemeData(color:surface,elevation:0,margin:const EdgeInsets.symmetric(vertical:6),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(24))),
    bottomSheetTheme:BottomSheetThemeData(backgroundColor:surface,showDragHandle:true,shape:const RoundedRectangleBorder(borderRadius:BorderRadius.vertical(top:Radius.circular(32)))),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerHighest,
      // Keep the Ivy rounded, filled appearance. Floating labels need
      // clearance outside the outline; IvyField supplies that clearance.
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: scheme.primary, width: 1.5),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: scheme.error),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: scheme.error, width: 1.5),
      ),
      floatingLabelBehavior: FloatingLabelBehavior.auto,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      errorMaxLines: 4,
      helperMaxLines: 3,
    ),
    filledButtonTheme:FilledButtonThemeData(style:FilledButton.styleFrom(minimumSize:const Size(48,48),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(16)))),
    outlinedButtonTheme:OutlinedButtonThemeData(style:OutlinedButton.styleFrom(minimumSize:const Size(48,44),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(16)))),
    chipTheme:ChipThemeData(shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(18)),side:BorderSide.none),
    dividerTheme:DividerThemeData(color:scheme.outlineVariant.withOpacity(.5)),
    snackBarTheme:const SnackBarThemeData(behavior:SnackBarBehavior.floating));
}
/// An external gutter for input controls, rather than more internal padding.
/// Every field gets 8 dp above and below at normal font size (16 dp between
/// adjacent fields), scaling with the user's text size. The gutter leaves
/// space for outline floating labels, validation messages, and helper text.
class IvyField extends StatelessWidget {
  final Widget child;

  IvyField(this.child) : super(key: child.key is LocalKey ? child.key : null);

  @override
  Widget build(BuildContext context) {
    final gutter = MediaQuery.textScalerOf(context)
        .scale(8)
        .clamp(8.0, 20.0)
        .toDouble();
    return Padding(
      padding: EdgeInsets.symmetric(vertical: gutter),
      child: child,
    );
  }
}

class IvyAction extends StatelessWidget{
 final IconData icon;final String label;final VoidCallback onTap;
 const IvyAction(this.icon,this.label,this.onTap,{super.key});
 @override Widget build(BuildContext context){final cs=Theme.of(context).colorScheme;return InkWell(borderRadius:BorderRadius.circular(20),onTap:onTap,child:Column(mainAxisSize:MainAxisSize.min,children:[Container(width:52,height:52,decoration:BoxDecoration(color:cs.primary.withOpacity(.13),borderRadius:BorderRadius.circular(18)),child:Icon(icon,color:cs.primary)),const SizedBox(height:8),Text(label,style:Theme.of(context).textTheme.labelMedium,textAlign:TextAlign.center,maxLines:2)]));}
}
