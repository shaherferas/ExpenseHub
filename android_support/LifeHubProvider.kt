package com.expensehub.expensehub

import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.content.pm.PackageManager
import android.database.Cursor
import android.database.sqlite.SQLiteDatabase
import android.net.Uri
import android.os.Binder
import android.os.Build
import android.os.ParcelFileDescriptor
import org.json.JSONArray
import org.json.JSONObject
import java.io.FileNotFoundException
import java.security.MessageDigest
import java.time.Instant
import kotlin.concurrent.thread

/** User-approved trust-on-first-use, then pin the installed companion certificate. */
object LifeHubSharing {
    const val companion = "com.shaherferas.lifehub"
    const val authority = "com.expensehub.expensehub.lifehub"
    private fun prefs(c: Context) = c.getSharedPreferences("lifehub_sharing", Context.MODE_PRIVATE)
    @Suppress("DEPRECATION")
    fun fingerprint(c: Context, pkg: String): String? = try {
        val signatures = if (Build.VERSION.SDK_INT >= 28) {
            c.packageManager.getPackageInfo(pkg, PackageManager.GET_SIGNING_CERTIFICATES)
                .signingInfo?.apkContentsSigners
        } else c.packageManager.getPackageInfo(pkg, PackageManager.GET_SIGNATURES).signatures
        signatures?.takeIf { it.isNotEmpty() }?.map { sig ->
            MessageDigest.getInstance("SHA-256").digest(sig.toByteArray()).joinToString("") { "%02x".format(it.toInt() and 255) }
        }?.sorted()?.joinToString(":")
    } catch (_: Exception) { null }
    fun status(c: Context): Map<String, Any?> {
        val cert = fingerprint(c, companion)
        val p = prefs(c)
        return mapOf("fingerprint" to cert, "scope" to p.getString("scope", "personal"),
            "enabled" to (cert != null && cert == p.getString("certificate", null)))
    }
    fun enable(c: Context, scope: String, expected: String) {
        require(scope in listOf("personal", "work", "all"))
        val cert = fingerprint(c, companion)
        require(cert != null && cert == expected) { "Companion changed; approve it again." }
        check(prefs(c).edit().putString("certificate", cert).putString("scope", scope).commit())
    }
    fun disable(c: Context) { check(prefs(c).edit().clear().commit()) }
    fun authorizedScope(c: Context, calling: String?, uid: Int): String {
        if (calling != companion || c.packageManager.getPackagesForUid(uid)?.contains(companion) != true) throw SecurityException("Companion not authorized")
        val cert = fingerprint(c, companion)
        if (cert == null || cert != prefs(c).getString("certificate", null)) throw SecurityException("Approve LifeHub in ExpenseHub first")
        return prefs(c).getString("scope", "personal")?.takeIf { it in listOf("personal","work","all") } ?: throw SecurityException("Invalid scope")
    }
}

/** Read-only, live projection. One SQLite SELECT takes a consistent read snapshot.
 * No raw expenses, receipts, credentials, contact details or database writes. */
class LifeHubProvider : ContentProvider() {
    override fun onCreate() = true
    override fun getType(uri: Uri) = "application/json"
    override fun query(uri: Uri, projection: Array<out String>?, selection: String?, selectionArgs: Array<out String>?, sortOrder: String?): Cursor? = throw UnsupportedOperationException()
    override fun insert(uri: Uri, values: ContentValues?): Uri? = throw UnsupportedOperationException()
    override fun update(uri: Uri, values: ContentValues?, selection: String?, selectionArgs: Array<out String>?): Int = throw UnsupportedOperationException()
    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int = throw UnsupportedOperationException()

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        if (mode != "r") throw FileNotFoundException("Unsupported mode")
        val c = context ?: throw FileNotFoundException("Unavailable")
        val scope = LifeHubSharing.authorizedScope(c, callingPackage, Binder.getCallingUid())
        val data = when {
            uri.path == "/finance/v2" -> snapshot(c, scope)
            uri.pathSegments.size == 3 && uri.pathSegments[0] == "schedule" && uri.pathSegments[1] == "v1" ->
                scheduleRequest(c, scope, uri.pathSegments[2])
            else -> throw FileNotFoundException("Unsupported path")
        }.toString().toByteArray(Charsets.UTF_8)
        if (data.size > 4 * 1024 * 1024) throw FileNotFoundException("Summary exceeds the sync limit")
        val pipe = ParcelFileDescriptor.createPipe()
        thread(name="lifehub-projection", isDaemon=true) {
            try { ParcelFileDescriptor.AutoCloseOutputStream(pipe[1]).use { it.write(data) } } catch (_: Exception) {}
        }
        return pipe[0]
    }

    /** Only an explicitly requested, scoped occurrence can be read by LifeHub. */
    private fun scheduleRequest(c: Context, scope: String, token: String): JSONObject {
        require(token.matches(Regex("^[0-9a-f-]{36}$")))
        val path=c.getDatabasePath("expensehub.db")
        SQLiteDatabase.openDatabase(path.path,null,SQLiteDatabase.OPEN_READONLY).use { db ->
            val raw=db.rawQuery("SELECT key FROM preferences WHERE value=? AND key LIKE 'lifehub_schedule:%' LIMIT 1",arrayOf(token)).use {
                if(it.moveToFirst())it.getString(0) else throw FileNotFoundException("No requested link")
            }
            require(raw.startsWith("lifehub_schedule:"))
            val ref=JSONArray(raw.removePrefix("lifehub_schedule:"))
            require(ref.length()==4)
            val kind=ref.getString(0);val id=ref.getString(1);val day=ref.getString(2);val workspace=ref.getString(3)
            require(workspace in listOf("personal","work") && (scope=="all" || scope==workspace))
            require(day.matches(Regex("^\\d{4}-\\d{2}-\\d{2}$")))
            val sql=when(kind) {
                "plan" -> "SELECT name,direction FROM planned_transactions WHERE id=? AND due_date=? AND workspace=? UNION ALL SELECT h.name,h.direction FROM planned_history h JOIN planned_transactions p ON p.id=h.plan_id WHERE h.plan_id=? AND h.due_date=? AND p.workspace=? LIMIT 1"
                "expense" -> "SELECT description,'spend' FROM expenses WHERE id=? AND date=? AND workspace=? AND owner_id='local'"
                else -> throw FileNotFoundException("Invalid link")
            }
            val args=if(kind=="plan")arrayOf(id,day,workspace,id,day,workspace) else arrayOf(id,day,workspace)
            db.rawQuery(sql,args).use {
                if(!it.moveToFirst())throw FileNotFoundException("The expense occurrence has changed or was removed")
                return JSONObject().put("format","ExpenseHub.schedule").put("version",1).put("token",token)
                    .put("kind",kind).put("title",it.getString(0).take(1000)).put("direction",it.getString(1))
                    .put("day",day).put("scope",workspace)
            }
        }
    }

    private fun snapshot(c: Context, scope: String): JSONObject {
        val result = JSONObject().put("format","ExpenseHub.finance").put("version",2)
            .put("created",Instant.now().toString()).put("scope",scope)
        val sections = listOf("spending","daily","wallets","budgets","savings","upcoming","projects","project_links","project_savings")
        val arrays = sections.associateWith { JSONArray() }
        val sql = """
          WITH cfg(scope) AS (SELECT ?),
          ex AS (SELECT e.* FROM expenses e,cfg WHERE e.owner_id='local' AND (cfg.scope='all' OR e.workspace=cfg.scope)),
          ws AS (SELECT w.* FROM wallets w,cfg WHERE cfg.scope='all' OR (cfg.scope='personal' AND w.company_id IS NULL) OR (cfg.scope='work' AND w.company_id IS NOT NULL)),
          bu AS (SELECT b.* FROM budgets b,cfg WHERE cfg.scope='all' OR b.workspace=cfg.scope),
          pr AS (SELECT p.* FROM projects p,cfg WHERE cfg.scope='all' OR COALESCE(p.lifehub_scope,CASE WHEN p.company_id IS NULL THEN 'personal' ELSE 'work' END)=cfg.scope),
          pl AS (SELECT p.* FROM planned_transactions p,cfg WHERE p.enabled=1 AND (cfg.scope='all' OR p.workspace=cfg.scope))
          SELECT 'spending' AS kind, NULL AS ident, category AS label, currency, SUM(amount_minor) AS amount,
                 substr(date,1,7) AS aux1, project AS aux2, workspace AS aux3, COUNT(*) AS num, NULL AS extra
            FROM ex GROUP BY substr(date,1,7),currency,category,project,workspace
          UNION ALL SELECT 'daily',NULL,NULL,currency,SUM(amount_minor),substr(date,1,10),NULL,NULL,NULL,NULL
            FROM ex GROUP BY substr(date,1,10),currency
          UNION ALL SELECT 'wallets',CAST(w.id AS TEXT),w.name,w.currency,w.balance_minor,NULL,NULL,NULL,p.threshold_minor,NULL
            FROM ws w LEFT JOIN pocket_money p ON p.wallet_id=w.id AND p.enabled=1
          UNION ALL SELECT 'budgets',CAST(b.id AS TEXT),b.name,b.currency,b.amount_minor,b.project,b.start_date,b.end_date,
            COALESCE((SELECT SUM(e.amount_minor) FROM ex e WHERE e.workspace=b.workspace AND e.currency=b.currency
              AND (b.project='' OR e.project=b.project) AND substr(e.date,1,10) BETWEEN substr(b.start_date,1,10) AND substr(b.end_date,1,10)),0),b.workspace
            FROM bu b
          UNION ALL SELECT 'savings',NULL,NULL,w.currency,SUM(s.amount_minor),NULL,NULL,NULL,NULL,NULL
            FROM savings s JOIN ws w ON w.id=s.wallet_id GROUP BY w.currency
          UNION ALL SELECT 'upcoming',CAST(id AS TEXT),name,currency,amount_minor,direction,due_date,recurrence,NULL,NULL FROM pl
          UNION ALL SELECT 'projects',NULL,x.project,NULL,NULL,NULL,NULL,NULL,NULL,NULL
            FROM (SELECT project FROM ex WHERE project<>'' UNION SELECT project FROM bu WHERE project<>'' UNION SELECT name FROM pr) x
          UNION ALL SELECT 'project_links',lifehub_id,name,NULL,NULL,
            COALESCE(lifehub_scope,CASE WHEN company_id IS NULL THEN 'personal' ELSE 'work' END),lifehub_title,NULL,lifehub_status,NULL
            FROM pr WHERE lifehub_id IS NOT NULL
          UNION ALL SELECT 'project_savings',p.lifehub_id,p.name,w.currency,SUM(s.amount_minor),NULL,NULL,NULL,NULL,NULL
            FROM savings s JOIN ws w ON w.id=s.wallet_id JOIN pr p ON p.name=s.project
            WHERE p.lifehub_id IS NOT NULL AND COALESCE(p.lifehub_scope,CASE WHEN p.company_id IS NULL THEN 'personal' ELSE 'work' END)=CASE WHEN w.company_id IS NULL THEN 'personal' ELSE 'work' END
            GROUP BY p.lifehub_id,p.name,w.currency
          LIMIT 50001
        """.trimIndent()
        val path = c.getDatabasePath("expensehub.db")
        if (!path.isFile) throw FileNotFoundException("ExpenseHub workspace unavailable")
        SQLiteDatabase.openDatabase(path.path,null,SQLiteDatabase.OPEN_READONLY).use { db ->
            db.rawQuery(sql,arrayOf(scope)).use { cursor ->
                var count = 0
                while (cursor.moveToNext()) {
                    if (++count > 50000) throw FileNotFoundException("Summary exceeds record limit")
                    val kind = cursor.getString(0)
                    if (kind == "projects") { arrays.getValue(kind).put(cursor.getString(2)); continue }
                    if (kind == "project_links") {
                        arrays.getValue(kind).put(JSONObject().put("id",cursor.getString(1)).put("name",cursor.getString(2))
                            .put("scope",cursor.getString(5)).put("title",cursor.getString(6)).put("status",cursor.getInt(8)))
                        continue
                    }
                    val row = JSONObject().put("currency",cursor.getString(3)).put("amount_minor",cursor.getLong(4))
                    if (!cursor.isNull(1)) row.put("id",cursor.getString(1))
                    when(kind) {
                        "spending" -> row.put("category",cursor.getString(2)).put("month",cursor.getString(5)).put("project",cursor.getString(6)).put("workspace",cursor.getString(7)).put("count",cursor.getLong(8))
                        "project_savings" -> row.put("project",cursor.getString(2))
                        "daily" -> row.put("date",cursor.getString(5))
                        "wallets" -> row.put("name",cursor.getString(2)).put("threshold_minor",if(cursor.isNull(8)) JSONObject.NULL else cursor.getLong(8))
                        "budgets" -> row.put("name",cursor.getString(2)).put("project",cursor.getString(5)).put("start_date",cursor.getString(6).take(10)).put("end_date",cursor.getString(7).take(10)).put("spent_minor",cursor.getLong(8)).put("workspace",cursor.getString(9))
                        "upcoming" -> row.put("name",cursor.getString(2)).put("direction",cursor.getString(5)).put("due_date",cursor.getString(6).take(10)).put("recurrence",cursor.getString(7))
                    }
                    arrays.getValue(kind).put(row)
                }
            }
            // The Flutter budget engine publishes exact converted, aggregated
            // allowances on each unlocked refresh. Keep the approved workspace
            // boundary and never share another workspace's cached summary.
            val budgets = JSONArray()
            try {
                db.rawQuery("SELECT value FROM preferences WHERE key='monthly_budget_projection_v1'", null).use { cur ->
                    if (cur.moveToFirst()) {
                        val source=JSONArray(cur.getString(0))
                        for (i in 0 until source.length()) {
                            val row=source.getJSONObject(i)
                            val ws=row.optString("workspace")
                            if (ws in listOf("personal","work") && (scope=="all" || scope==ws)) budgets.put(row)
                        }
                    }
                }
            } catch (_: Exception) { /* Older app / no cached projection yet. */ }
            result.put("monthly_budget",budgets)
        }
        for ((key,value) in arrays) result.put(key,value)
        return result
    }
}
