package com.anyway.windows.mock

import android.content.ContentProvider
import android.content.ContentValues
import android.database.Cursor
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import java.util.concurrent.ExecutionException
import java.util.concurrent.FutureTask
import java.util.concurrent.TimeUnit

class LocationCommandProvider : ContentProvider() {
    private val main = Handler(Looper.getMainLooper())

    override fun onCreate(): Boolean = true

    override fun call(method: String, arg: String?, extras: Bundle?): Bundle {
        val app = checkNotNull(context)
        app.enforceCallingPermission("android.permission.DUMP", "ADB shell permission required")
        val command = FutureTask { LocationCommandReceiver.execute(app, method, extras) }
        main.post(command)
        val answer = Bundle()
        try {
            answer.putInt("code", command.get(5, TimeUnit.SECONDS))
        } catch (error: Exception) {
            command.cancel(false)
            val cause = (error as? ExecutionException)?.cause ?: error
            answer.putInt("code", 400)
            answer.putString("error", cause.message ?: cause.toString())
            if (error is InterruptedException) Thread.currentThread().interrupt()
        }
        return answer
    }

    override fun getType(uri: Uri): String? = null
    override fun query(uri: Uri, projection: Array<out String>?, selection: String?,
                       selectionArgs: Array<out String>?, sortOrder: String?): Cursor =
        throw UnsupportedOperationException()
    override fun insert(uri: Uri, values: ContentValues?): Uri = throw UnsupportedOperationException()
    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int =
        throw UnsupportedOperationException()
    override fun update(uri: Uri, values: ContentValues?, selection: String?,
                        selectionArgs: Array<out String>?): Int = throw UnsupportedOperationException()
}
