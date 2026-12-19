package com.anyway.mac.mock;

import android.content.ContentProvider;
import android.content.ContentValues;
import android.content.Context;
import android.database.Cursor;
import android.net.Uri;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;

import java.util.concurrent.ExecutionException;
import java.util.concurrent.FutureTask;
import java.util.concurrent.TimeUnit;

public final class LocationCommandProvider extends ContentProvider {
    private final Handler main = new Handler(Looper.getMainLooper());

    @Override public boolean onCreate() {
        return true;
    }

    @Override public Bundle call(String method, String arg, Bundle extras) {
        Context context = getContext();
        context.enforceCallingPermission("android.permission.DUMP", "ADB shell permission required");
        FutureTask<Integer> command = new FutureTask<>(() -> LocationReceiver.execute(context, method, extras));
        main.post(command);
        Bundle answer = new Bundle();
        try {
            answer.putInt("code", command.get(5, TimeUnit.SECONDS));
        } catch (Exception error) {
            command.cancel(false);
            Throwable cause = error instanceof ExecutionException ? error.getCause() : error;
            answer.putInt("code", 2);
            answer.putString("error", cause.getMessage() == null ? cause.toString() : cause.getMessage());
            if (error instanceof InterruptedException) Thread.currentThread().interrupt();
        }
        return answer;
    }

    @Override public String getType(Uri uri) { return null; }
    @Override public Cursor query(Uri uri, String[] projection, String selection, String[] args, String order) {
        throw new UnsupportedOperationException();
    }
    @Override public Uri insert(Uri uri, ContentValues values) { throw new UnsupportedOperationException(); }
    @Override public int delete(Uri uri, String selection, String[] args) { throw new UnsupportedOperationException(); }
    @Override public int update(Uri uri, ContentValues values, String selection, String[] args) {
        throw new UnsupportedOperationException();
    }
}
