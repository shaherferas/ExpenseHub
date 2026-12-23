package com.expensehub.expensehub

import android.content.*
import android.content.pm.PackageManager
import android.database.Cursor
import android.net.Uri
import android.os.*
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.File
import java.io.FileNotFoundException
import java.security.KeyStore
import java.security.MessageDigest
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import kotlin.concurrent.thread

/** Independent, explicitly approved assistant context. No access to source DB or writes. */
object AssistantContext {
    private const val target="com.shaherferas.assistanthub"
    private const val source="expensehub"
    private const val cap=2*1024*1024
    private const val alias="AssistantContextV1"
    private fun prefs(c:Context)=c.getSharedPreferences("assistant_context",Context.MODE_PRIVATE)
    private fun file(c:Context)=AtomicFile(File(c.noBackupFilesDir,"assistant-context.enc"))
    @Suppress("DEPRECATION")
    private fun fingerprint(c:Context):String?=try {
        val sig=if(Build.VERSION.SDK_INT>=28)c.packageManager.getPackageInfo(target,PackageManager.GET_SIGNING_CERTIFICATES).signingInfo?.apkContentsSigners
        else c.packageManager.getPackageInfo(target,PackageManager.GET_SIGNATURES).signatures
        sig?.takeIf{it.isNotEmpty()}?.map{MessageDigest.getInstance("SHA-256").digest(it.toByteArray()).joinToString(""){b->"%02x".format(b.toInt() and 255)}}?.sorted()?.joinToString(":")
    }catch(_:Exception){null}
    private fun enabled(c:Context):Boolean{val fp=fingerprint(c);return fp!=null&&fp==prefs(c).getString("certificate",null)}
    private fun key():SecretKey{
        val ks=KeyStore.getInstance("AndroidKeyStore").apply{load(null)}
        (ks.getKey(alias,null) as? SecretKey)?.let{return it}
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES,"AndroidKeyStore").apply{
            init(KeyGenParameterSpec.Builder(alias,KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).setKeySize(256).build())
        }.generateKey()
    }
    @Synchronized private fun publish(c:Context,raw:String,expected:String?){
        val cert=fingerprint(c)
        require(cert!=null && (if(expected!=null)cert==expected else enabled(c)))
        val bytes=raw.toByteArray(Charsets.UTF_8);require(bytes.size in 1..cap)
        val root=JSONObject(raw)
        require(root.optString("format")=="HubGraph.snapshot"&&root.optInt("version")==1&&root.optString("source")==source&&root.optJSONObject("records")!=null)
        val cipher=Cipher.getInstance("AES/GCM/NoPadding");cipher.init(Cipher.ENCRYPT_MODE,key())
        require(cipher.iv.size==12)
        val f=file(c);val out=f.startWrite()
        try{out.write(cipher.iv+cipher.doFinal(bytes));f.finishWrite(out)}catch(e:Exception){f.failWrite(out);throw e}
        check(prefs(c).edit().putString("certificate",cert).putString("updated",root.getString("generatedAt")).commit())
    }
    @Synchronized private fun revoke(c:Context){check(prefs(c).edit().clear().commit());file(c).delete()}
    @Synchronized fun read(c:Context,caller:String?,uid:Int):ByteArray {
        if(caller!=target||c.packageManager.getPackagesForUid(uid)?.contains(target)!=true||!enabled(c))throw SecurityException("Approve AssistantHub in the source app first")
        val bytes=file(c).readFully();require(bytes.size in 29..(cap+28))
        val cipher=Cipher.getInstance("AES/GCM/NoPadding");cipher.init(Cipher.DECRYPT_MODE,key(),GCMParameterSpec(128,bytes.copyOfRange(0,12)))
        val data=cipher.doFinal(bytes.copyOfRange(12,bytes.size))
        check(enabled(c));return data
    }
    fun bind(c:Context,engine:FlutterEngine){
        MethodChannel(engine.dartExecutor.binaryMessenger,"hub/assistant_context").setMethodCallHandler{call,result->
            thread(isDaemon=true){
                try{
                    val answer:Any?=when(call.method){
                        "status"->mapOf("fingerprint" to fingerprint(c),"enabled" to enabled(c),"updated" to prefs(c).getString("updated",null))
                        "publish"->{publish(c,call.argument<String>("snapshot")!!,call.argument<String>("fingerprint"));true}
                        "revoke"->{revoke(c);true}
                        else->{Handler(Looper.getMainLooper()).post{result.notImplemented()};return@thread}
                    }
                    Handler(Looper.getMainLooper()).post{result.success(answer)}
                }catch(_:Exception){Handler(Looper.getMainLooper()).post{result.error("ASSISTANT_CONTEXT","Could not share context. Check approval, size and installation.",null)}}
            }
        }
    }
}
class AssistantContextProvider:ContentProvider(){
    override fun onCreate()=true
    override fun getType(uri:Uri)="application/json"
    override fun query(uri:Uri,projection:Array<out String>?,selection:String?,selectionArgs:Array<out String>?,sortOrder:String?):Cursor?=throw UnsupportedOperationException()
    override fun insert(uri:Uri,values:ContentValues?):Uri?=throw UnsupportedOperationException()
    override fun update(uri:Uri,values:ContentValues?,selection:String?,selectionArgs:Array<out String>?):Int=throw UnsupportedOperationException()
    override fun delete(uri:Uri,selection:String?,selectionArgs:Array<out String>?):Int=throw UnsupportedOperationException()
    override fun openFile(uri:Uri,mode:String):ParcelFileDescriptor{
        if(mode!="r"||uri.path!="/snapshot/v1")throw FileNotFoundException("Unsupported")
        val c=context?:throw FileNotFoundException()
        val data=AssistantContext.read(c,callingPackage,Binder.getCallingUid())
        val pipe=ParcelFileDescriptor.createPipe()
        thread(isDaemon=true){try{ParcelFileDescriptor.AutoCloseOutputStream(pipe[1]).use{it.write(data)}}catch(_:Exception){}}
        return pipe[0]
    }
}
