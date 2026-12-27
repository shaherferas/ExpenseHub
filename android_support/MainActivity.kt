package com.expensehub.expensehub

import android.Manifest
import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.ByteArrayOutputStream

class MainActivity : FlutterFragmentActivity() {
    private val channel = "expensehub/smart_notifications"
    private val permissionRequest = 7134
    private var permissionResult: MethodChannel.Result? = null
    private var alertsChannel: MethodChannel? = null
    private var pendingAlert: String? = null

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (intent.action == "com.expensehub.expensehub.OPEN_ALERT") {
            pendingAlert = intent.getStringExtra("expensehubAlertKey")
            alertsChannel?.invokeMethod("alertTapped", null)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        AssistantContext.bind(this, flutterEngine)
        HubLink.bind(this, flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "expensehub/lifehub_connect").setMethodCallHandler { call, result ->
            try {
                when(call.method) {
                    "status" -> result.success(LifeHubSharing.status(this))
                    "enable" -> { LifeHubSharing.enable(this, call.argument<String>("scope") ?: "", call.argument<String>("fingerprint") ?: ""); result.success(true) }
                    "disable" -> { LifeHubSharing.disable(this); result.success(true) }
                    else -> result.notImplemented()
                }
            } catch (_: Exception) { result.error("connection", "LifeHub connection could not be updated.", null) }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "expensehub/project_catalog").setMethodCallHandler { call,result ->
            when(call.method) {
                "openLifeHub" -> {
                    try {
                        val launch=packageManager.getLaunchIntentForPackage(LifeHubSharing.companion)
                        if(launch==null) result.success(false) else {
                            val id=call.argument<String>("projectId")
                            if(id!=null && id.matches(Regex("^[0-9a-f-]{36}$")))launch.putExtra("lifehubProjectId",id)
                            if(call.argument<Boolean>("createProject")==true)launch.putExtra("lifehubCreateProject",true)
                            startActivity(launch); result.success(true)
                        }
                    } catch(_:Exception){ result.success(false) }
                }
                "takeProject" -> {
                    val id=intent?.getStringExtra("lifehubProjectId")
                    intent?.removeExtra("lifehubProjectId")
                    result.success(id?.takeIf{it.matches(Regex("^[0-9a-f-]{36}$"))})
                }
                "read" -> Thread {
                    try {
                        val status=LifeHubSharing.status(this)
                        if(status["enabled"]!=true) { runOnUiThread { result.success(null) }; return@Thread }
                        val uri=Uri.parse("content://com.shaherferas.lifehub.projects/catalog/v1")
                        require(packageManager.resolveContentProvider(uri.authority!!,0)?.packageName==LifeHubSharing.companion)
                        val raw=contentResolver.openInputStream(uri)?.use { input ->
                            val out=ByteArrayOutputStream(); val buf=ByteArray(8192)
                            while(true) { val n=input.read(buf); if(n<0)break; require(out.size()+n<=4*1024*1024); out.write(buf,0,n) }
                            String(out.toByteArray(),Charsets.UTF_8)
                        } ?: error("No project catalog")
                        require(LifeHubSharing.status(this)==status)
                        runOnUiThread { result.success(mapOf("catalog" to raw,"scope" to status["scope"])) }
                    } catch(_:Exception){ runOnUiThread { result.error("projects","Project sync unavailable. Reauthorize in LifeHub and open it to publish projects.",null) } }
                }.start()
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger,"expensehub/lifehub_schedule").setMethodCallHandler { call,result ->
            when(call.method){
                "open" -> try {
                    val token=call.argument<String>("token") ?: ""
                    val scope=call.argument<String>("scope")
                    val status=LifeHubSharing.status(this)
                    require(status["enabled"]==true && (status["scope"]=="all" || status["scope"]==scope))
                    require(token.matches(Regex("^[0-9a-f-]{36}$")))
                    val launch=packageManager.getLaunchIntentForPackage(LifeHubSharing.companion) ?: error("No LifeHub")
                    launch.putExtra("expenseScheduleToken",token)
                    startActivity(launch);result.success(true)
                }catch(_:Exception){result.success(false)}
                "takeExpenseSchedule" -> {
                    val token=intent?.getStringExtra("expenseScheduleReturn")
                    intent?.removeExtra("expenseScheduleReturn")
                    result.success(token?.takeIf{it.matches(Regex("^[0-9a-f-]{36}$"))})
                }
                "links" -> Thread {
                    try {
                        require(LifeHubSharing.status(this)["enabled"]==true)
                        val uri=Uri.parse("content://com.shaherferas.lifehub.projects/expense-schedule/v1")
                        require(packageManager.resolveContentProvider(uri.authority!!,0)?.packageName==LifeHubSharing.companion)
                        val raw=contentResolver.openInputStream(uri)?.use { input ->
                            val out=ByteArrayOutputStream();val buf=ByteArray(8192)
                            while(true){val n=input.read(buf);if(n<0)break;require(out.size()+n<=1024*1024);out.write(buf,0,n)}
                            String(out.toByteArray(),Charsets.UTF_8)
                        }
                        runOnUiThread{result.success(raw)}
                    }catch(_:Exception){runOnUiThread{result.success(null)}}
                }.start()
                else -> result.notImplemented()
            }
        }
        alertsChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channel)
        alertsChannel!!.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "takeAlert" -> {
                        val key = pendingAlert ?: if (intent?.action == "com.expensehub.expensehub.OPEN_ALERT") intent?.getStringExtra("expensehubAlertKey") else null
                        pendingAlert = null
                        intent?.removeExtra("expensehubAlertKey")
                        result.success(key?.takeIf { it.length <= 200 && it.matches(Regex("^[A-Za-z0-9:_-]+$")) })
                    }
                    "allowed" -> result.success(SmartAlarms.allowed(this))
                    "request" -> {
                        if (Build.VERSION.SDK_INT >= 33 && checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
                            if (permissionResult != null) result.error("busy", "Permission request already active", null)
                            else { permissionResult = result; requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), permissionRequest) }
                        } else result.success(SmartAlarms.allowed(this))
                    }
                    "show" -> {
                        val id = call.argument<Int>("id")
                        val key = call.argument<String>("key")
                        if (id == null) result.error("invalid", "Missing notification ID", null)
                        else { SmartAlarms.deliver(this, id, key); result.success(null) }
                    }
                    "schedule" -> {
                        val raw = call.argument<Map<*, *>>("alarms") ?: emptyMap<String, Long>()
                        val alarms = raw.entries.mapNotNull { entry ->
                            val key = entry.key as? String
                            val whenAt = (entry.value as? Number)?.toLong()
                            if (key == null || whenAt == null || key.length > 200) null else key to whenAt
                        }.take(100).toMap()
                        SmartAlarms.sync(this, alarms)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) { result.error("notifications", e.message ?: "Notification operation failed", null) }
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == permissionRequest) {
            permissionResult?.success(SmartAlarms.allowed(this));permissionResult = null
        }
    }
}

/** Stores only opaque schedule keys and epoch timestamps, never financial details. */
object SmartAlarms {
    private const val channel = "expensehub_smart"
    private const val action = "com.expensehub.expensehub.PLAN_REMINDER"
    private fun prefs(c: Context) = c.getSharedPreferences("expensehub_local_alarms", Context.MODE_PRIVATE)
    private fun pending(c: Context, key: String): PendingIntent {
        val intent = Intent(c, SmartAlarmReceiver::class.java).setAction(action).setData(Uri.Builder().scheme("expensehub").authority("reminder").appendPath(key).build()).putExtra("key", key)
        return PendingIntent.getBroadcast(c, 0, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    }
    private fun read(c: Context): Map<String,Long> {
        val obj = JSONObject(prefs(c).getString("schedule", "{}") ?: "{}")
        return obj.keys().asSequence().associateWith { obj.getLong(it) }
    }
    fun allowed(c: Context): Boolean {
        if (Build.VERSION.SDK_INT >= 33 && c.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) return false
        return c.getSystemService(NotificationManager::class.java).areNotificationsEnabled()
    }
    @Synchronized fun sync(c: Context, requested: Map<String, Long>) {
        val manager = c.getSystemService(AlarmManager::class.java)
        val fired = prefs(c).getStringSet("fired", emptySet()) ?: emptySet()
        val valid = if (allowed(c)) requested.filter { it.value > System.currentTimeMillis() && !fired.contains(it.key) } else emptyMap()
        val previous = read(c)
        previous.keys.filter { !valid.containsKey(it) || valid[it] != previous[it] }.forEach { manager.cancel(pending(c,it)) }
        valid.forEach { (key,time) -> if (previous[key] != time) manager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, time, pending(c,key)) }
        prefs(c).edit().putString("schedule",JSONObject(valid).toString()).apply()
    }
    @Synchronized fun restore(c: Context) {
        val schedule = read(c)
        prefs(c).edit().remove("schedule").apply()
        sync(c,schedule)
    }
    @Synchronized fun onAlarm(c: Context, key: String) {
        val expected = read(c)
        if (!expected.containsKey(key)) return
        prefs(c).edit().putString("schedule",JSONObject(expected - key).toString()).apply()
        deliver(c,key.hashCode(),key)
    }
    @Synchronized fun deliver(c: Context, id: Int, key: String?) {
        if (!allowed(c)) return
        val fired = prefs(c).getStringSet("fired", emptySet())?.toMutableSet() ?: mutableSetOf()
        if (key != null && fired.contains(key)) return
        val manager = c.getSystemService(NotificationManager::class.java)
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(NotificationChannel(channel, "ExpenseHub reminders", NotificationManager.IMPORTANCE_DEFAULT))
            Notification.Builder(c, channel)
        } else {
            @Suppress("DEPRECATION") Notification.Builder(c)
        }
        val launch = Intent(c, MainActivity::class.java).setAction("com.expensehub.expensehub.OPEN_ALERT")
            .setData(Uri.Builder().scheme("expensehub").authority("alert").appendPath(key ?: "inbox").build())
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            .putExtra("expensehubAlertKey", key ?: "inbox")
        builder.setContentIntent(PendingIntent.getActivity(c, id, launch, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE))
        val title = when {
            key?.startsWith("plan:") == true -> "Scheduled money reminder"
            key?.startsWith("budget:") == true -> "Budget reminder"
            key?.startsWith("pocket:") == true || key?.startsWith("cashflow:") == true -> "Wallet reminder"
            else -> "ExpenseHub reminder"
        }
        val body = "Tap to open your reminder securely in ExpenseHub."
        manager.notify(id,builder.setSmallIcon(android.R.drawable.ic_dialog_info).setContentTitle(title)
            .setContentText(body).setStyle(Notification.BigTextStyle().bigText(body)).setVisibility(Notification.VISIBILITY_PRIVATE).setAutoCancel(true).build())
        if (key != null && key.startsWith("plan:")) { fired.add(key);prefs(c).edit().putStringSet("fired",fired.toList().takeLast(1000).toSet()).apply() }
    }
}

class SmartAlarmReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        try {
            when (intent.action) {
                Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_MY_PACKAGE_REPLACED -> SmartAlarms.restore(context)
                else -> intent.getStringExtra("key")?.let { SmartAlarms.onAlarm(context,it) }
            }
        } catch (_: Exception) { /* In-app checks still work. */ }
    }
}
