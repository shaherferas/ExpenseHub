package com.expensehub.expensehub

import android.content.Context
import android.content.ContentProvider
import android.content.ContentValues
import android.content.pm.PackageManager
import android.database.Cursor
import android.net.Uri
import android.os.Binder
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileNotFoundException
import java.security.KeyStore
import java.security.MessageDigest
import java.util.concurrent.Executors
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import kotlin.concurrent.thread

/** Independent installed-certificate pairing. Never grants the remote app write access. */
object HubLink {
    private const val people = "com.shaherferas.peoplehub"
    private const val alias = "PeopleHubReverseProjectionV1"
    private const val format = "ExpenseHub.contactFinance"
    private const val cap = 4 * 1024 * 1024
    private val source = Uri.parse("content://com.shaherferas.peoplehub.contacts/catalog/v1")
    private val executor = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private fun prefs(c: Context) = c.getSharedPreferences("peoplehub_link_v1", Context.MODE_PRIVATE)
    private fun file(c: Context) = AtomicFile(File(c.noBackupFilesDir,"peoplehub-summary-v1.enc"))
    @Suppress("DEPRECATION")
    fun fingerprint(c:Context):String? = try {
        val sig = if(Build.VERSION.SDK_INT>=28) c.packageManager.getPackageInfo(people,PackageManager.GET_SIGNING_CERTIFICATES).signingInfo?.apkContentsSigners
        else c.packageManager.getPackageInfo(people,PackageManager.GET_SIGNATURES).signatures
        sig?.takeIf{it.isNotEmpty()}?.map { MessageDigest.getInstance("SHA-256").digest(it.toByteArray()).joinToString(""){b->"%02x".format(b.toInt() and 255)} }?.sorted()?.joinToString(":")
    }catch(_:Exception){null}
    fun enabled(c:Context):Boolean {
        val fp=fingerprint(c)
        return fp!=null && fp==prefs(c).getString("certificate",null)
    }
    fun shares(c:Context)=enabled(c)&&prefs(c).getBoolean("share",false)
    fun sharesExpenses(c:Context)=shares(c)&&prefs(c).getBoolean("shareExpenses",false)
    private fun key():SecretKey {
        val ks=KeyStore.getInstance("AndroidKeyStore").apply{load(null)}
        (ks.getKey(alias,null) as? SecretKey)?.let{return it}
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES,"AndroidKeyStore").apply{
            init(KeyGenParameterSpec.Builder(alias,KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256).build())
        }.generateKey()
    }
    @Synchronized fun pair(c:Context,fp:String,share:Boolean,shareExpenses:Boolean){
        require(fp.isNotEmpty()&&fp==fingerprint(c))
        file(c).delete()
        check(prefs(c).edit().putString("certificate",fp).putBoolean("share",share).putBoolean("shareExpenses",share&&shareExpenses).commit())
    }
    @Synchronized fun revoke(c:Context){
        check(prefs(c).edit().clear().commit())
        file(c).delete()
    }
    @Synchronized fun publish(c:Context,raw:String){
        if(!shares(c)){file(c).delete();return}
        val payload=JSONObject(raw)
        if(!sharesExpenses(c)) payload.remove("expenses")
        val bytes=payload.toString().toByteArray(Charsets.UTF_8)
        require(bytes.size in 1..cap)
        require(payload.optString("format")==format && payload.optInt("version")==1)
        val cipher=Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE,key())
        require(cipher.iv.size==12)
        val f=file(c);val output=f.startWrite()
        try{output.write(cipher.iv+cipher.doFinal(bytes));f.finishWrite(output)}
        catch(e:Exception){f.failWrite(output);throw e}
        c.contentResolver.notifyChange(Uri.parse("content://${c.packageName}.peoplehub/summary/v1"),null)
    }
    @Synchronized fun read(c:Context):ByteArray?{
        if(!shares(c))return null
        return try{
            val bytes=file(c).readFully()
            if(bytes.size !in 29..(cap+28))return null
            val cipher=Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE,key(),GCMParameterSpec(128,bytes.copyOfRange(0,12)))
            cipher.doFinal(bytes.copyOfRange(12,bytes.size))
        }catch(_:Exception){null}
    }
    private fun pull(c:Context):String{
        check(enabled(c))
        check(c.packageManager.resolveContentProvider(source.authority!!,0)?.packageName==people)
        val bytes=c.contentResolver.openInputStream(source)?.use{input->
            val out=ByteArrayOutputStream();val buffer=ByteArray(8192)
            while(true){ val n=input.read(buffer);if(n<0)break
                require(out.size()+n<=cap);out.write(buffer,0,n)
            };out.toByteArray()
        }?:throw FileNotFoundException("Contact catalog unavailable")
        check(enabled(c))
        val raw=String(bytes,Charsets.UTF_8);val payload=JSONObject(raw)
        require(payload.optString("format")=="PeopleHub.contacts"&&payload.optInt("version")==1)
        return raw
    }
    fun bind(c:Context, engine:FlutterEngine){
        MethodChannel(engine.dartExecutor.binaryMessenger,"hub/people_connect").setMethodCallHandler{call,result->
            if(call.method=="open"){
                try{val intent=c.packageManager.getLaunchIntentForPackage(people)
                    if(intent==null)result.success(false)
                    else {intent.addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK);c.startActivity(intent);result.success(true)}
                }catch(_:Exception){result.success(false)}
                return@setMethodCallHandler
            }
            executor.execute{
                try{
                    val response:Any?=when(call.method){
                        "status"->mapOf("fingerprint" to fingerprint(c),"enabled" to enabled(c),"share" to shares(c),"shareExpenses" to sharesExpenses(c))
                        "pair"->{pair(c,call.argument<String>("fingerprint")!!,call.argument<Boolean>("share")==true,call.argument<Boolean>("shareExpenses")==true);true}
                        "revoke"->{revoke(c);true}
                        "fetch"->pull(c)
                        "publish"->{publish(c,call.argument<String>("summary")!!);true}
                        else->{main.post{result.notImplemented()};return@execute}
                    }
                    main.post{result.success(response)}
                }catch(_:Exception){main.post{result.error("PEOPLE_LINK","Local companion unavailable or not authorized.",null)}}
            }
        }
    }
}
class CompanionSummaryProvider:ContentProvider(){
    override fun onCreate()=true
    override fun getType(uri:Uri)="application/json"
    override fun query(uri:Uri,projection:Array<out String>?,selection:String?,selectionArgs:Array<out String>?,sortOrder:String?):Cursor?=throw UnsupportedOperationException()
    override fun insert(uri:Uri,values:ContentValues?):Uri?=throw UnsupportedOperationException()
    override fun update(uri:Uri,values:ContentValues?,selection:String?,selectionArgs:Array<out String>?):Int=throw UnsupportedOperationException()
    override fun delete(uri:Uri,selection:String?,selectionArgs:Array<out String>?):Int=throw UnsupportedOperationException()
    override fun openFile(uri:Uri,mode:String):ParcelFileDescriptor{
        if(mode!="r"||uri.path!="/summary/v1")throw FileNotFoundException("Unsupported endpoint")
        val c=context?:throw FileNotFoundException("Unavailable")
        val pkg="com.shaherferas.peoplehub"
        if(callingPackage!=pkg||c.packageManager.getPackagesForUid(Binder.getCallingUid())?.contains(pkg)!=true||!HubLink.shares(c))throw SecurityException("Approve summary sharing first")
        val data=HubLink.read(c)?:throw FileNotFoundException("Open companion to publish")
        val pipe=ParcelFileDescriptor.createPipe()
        thread(isDaemon=true){try{ParcelFileDescriptor.AutoCloseOutputStream(pipe[1]).use{it.write(data)}}catch(_:Exception){}}
        return pipe[0]
    }
}
