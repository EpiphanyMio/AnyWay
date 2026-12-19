package com.anyway.windows.mock;

import android.Manifest;
import android.content.Context;
import android.content.pm.PackageManager;
import android.location.Location;
import android.location.LocationManager;
import android.os.SystemClock;
import android.util.Log;

import com.google.android.gms.common.ConnectionResult;
import com.google.android.gms.common.GoogleApiAvailability;
import com.google.android.gms.location.FusedLocationProviderClient;
import com.google.android.gms.location.LocationServices;
import com.google.android.gms.tasks.Task;
import com.google.android.gms.tasks.Tasks;

// Access from the main thread so a new session waits for the previous cleanup.
final class GoogleMockLocation {
    private final FusedLocationProviderClient client;
    private Task<Void> pending = Tasks.forResult(null);
    private boolean needsMockMode = true;
    private long retryAt;

    static GoogleMockLocation create(Context context) {
        Context app = context.getApplicationContext();
        if (!hasPermission(app) || !isAvailable(app)) {
            return null;
        }
        return new GoogleMockLocation(LocationServices.getFusedLocationProviderClient(app));
    }

    static boolean hasPermission(Context context) {
        return context.checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED;
    }

    static boolean isAvailable(Context context) {
        return GoogleApiAvailability.getInstance().isGooglePlayServicesAvailable(context) == ConnectionResult.SUCCESS;
    }

    private GoogleMockLocation(FusedLocationProviderClient client) {
        this.client = client;
    }

    void publish(double latitude, double longitude, float accuracy) {
        // The service refreshes the latest point. Skip intermediate points during IPC.
        if (!pending.isComplete() || SystemClock.elapsedRealtime() < retryAt) return;
        Location location = new Location(LocationManager.FUSED_PROVIDER);
        location.setLatitude(latitude);
        location.setLongitude(longitude);
        location.setAccuracy(accuracy);
        location.setTime(System.currentTimeMillis());
        location.setElapsedRealtimeNanos(SystemClock.elapsedRealtimeNanos());
        Task<Void> update = needsMockMode
                ? client.setMockMode(true).onSuccessTask(unused -> client.setMockLocation(location))
                : client.setMockLocation(location);
        needsMockMode = false;
        pending = update;
        update.addOnFailureListener(error -> {
            if (pending == update) {
                needsMockMode = true;
                retryAt = SystemClock.elapsedRealtime() + 5_000;
            }
            Log.w("AnyWay", "Google Play mock location update failed", error);
        });
    }

    void clear() {
        needsMockMode = true;
        retryAt = 0;
        pending = pending.continueWithTask(previous -> client.setMockMode(false));
        pending.addOnFailureListener(error -> Log.w("AnyWay", "Google Play mock mode reset failed", error));
    }
}
