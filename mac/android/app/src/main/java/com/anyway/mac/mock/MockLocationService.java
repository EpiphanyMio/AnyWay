package com.anyway.mac.mock;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.util.Log;

public final class MockLocationService extends Service {
    static MockLocationService current;
    private static GoogleMockLocation googleLocation;
    private static final String CHANNEL = "mock-location";
    private final Handler handler = new Handler(Looper.getMainLooper());
    private final Runnable stopIfUnused = this::endSession;
    private final Runnable refresh = this::refreshPoint;
    private boolean active;
    private double latitude;
    private double longitude;

    @Override public void onCreate() {
        super.onCreate();
        getSystemService(NotificationManager.class).createNotificationChannel(
                new NotificationChannel(CHANNEL, getString(R.string.mock_location), NotificationManager.IMPORTANCE_LOW));
        PendingIntent openApp = PendingIntent.getActivity(this, 0, new Intent(this, MainActivity.class),
                PendingIntent.FLAG_IMMUTABLE);
        startForeground(1, new Notification.Builder(this, CHANNEL)
                .setSmallIcon(android.R.drawable.ic_menu_mylocation)
                .setContentTitle(getString(R.string.notification_title))
                .setContentText(getString(R.string.notification_detail))
                .setContentIntent(openApp)
                .setOngoing(true)
                .build());
        current = this;
        handler.postDelayed(stopIfUnused, 10_000);
    }

    @Override public int onStartCommand(Intent intent, int flags, int startId) {
        return START_NOT_STICKY;
    }

    @Override public IBinder onBind(Intent intent) {
        return null;
    }

    void setPoint(double latitude, double longitude) {
        try {
            MockLocation.set(this, latitude, longitude);
        } catch (RuntimeException error) {
            stopAndRestore();
            throw error;
        }
        this.latitude = latitude;
        this.longitude = longitude;
        if (!active && googleLocation == null) googleLocation = GoogleMockLocation.create(this);
        if (googleLocation != null) googleLocation.publish(latitude, longitude, 3f);
        active = true;
        handler.removeCallbacks(stopIfUnused);
        handler.removeCallbacks(refresh);
        handler.postDelayed(refresh, 1_000);
    }

    private void refreshPoint() {
        try {
            setPoint(latitude, longitude);
        } catch (RuntimeException error) {
            Log.w("AnyWay", "Mock location refresh failed", error);
        }
    }

    static void clear(Context context) {
        if (current != null) current.endSession();
        restoreProviders(context);
    }

    private static void restoreProviders(Context context) {
        if (googleLocation == null && MockLocation.isSelected(context)) {
            googleLocation = GoogleMockLocation.create(context);
        }
        if (googleLocation != null) googleLocation.clear();
        MockLocation.clear(context);
    }

    private void endSession() {
        current = null;
        active = false;
        handler.removeCallbacksAndMessages(null);
        stopSelf();
    }

    private void stopAndRestore() {
        endSession();
        try {
            restoreProviders(this);
        } catch (RuntimeException error) {
            Log.w("AnyWay", "Mock location clear failed", error);
        }
    }

    @Override public void onDestroy() {
        if (active) stopAndRestore();
        if (current == this) current = null;
        handler.removeCallbacksAndMessages(null);
        super.onDestroy();
    }
}
