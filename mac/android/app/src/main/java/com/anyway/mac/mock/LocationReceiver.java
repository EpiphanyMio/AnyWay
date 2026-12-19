package com.anyway.mac.mock;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.os.Bundle;
import android.os.PowerManager;

public final class LocationReceiver extends BroadcastReceiver {
    private static PowerManager.WakeLock routeWakeLock;

    @Override public void onReceive(Context context, Intent intent) {
        try {
            setResultCode(execute(context, intent.getStringExtra("action"), intent.getExtras()));
        } catch (Exception error) {
            setResultCode(2);
            setResultData(error.getMessage() == null ? error.toString() : error.getMessage());
        }
    }

    static int execute(Context context, String action, Bundle args) {
        if ("set".equals(action)) {
            double latitude = Double.parseDouble(args.getString("latitude"));
            double longitude = Double.parseDouble(args.getString("longitude"));
            MockLocation.validate(context, latitude, longitude);
            if (MockLocationService.current == null) {
                return 3;
            }
            MockLocationService.current.setPoint(latitude, longitude);
        } else if ("clear".equals(action)) {
            MockLocationService.clear(context);
        } else if ("keep-awake".equals(action)) {
            if (routeWakeLock == null) {
                PowerManager power = context.getSystemService(PowerManager.class);
                if (power == null) throw new IllegalStateException(context.getString(R.string.no_power));
                routeWakeLock = power.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "AnyWay:RouteSimulation");
                routeWakeLock.setReferenceCounted(false);
            }
            routeWakeLock.acquire(30_000);
        } else if ("allow-sleep".equals(action)) {
            if (routeWakeLock != null && routeWakeLock.isHeld()) routeWakeLock.release();
        } else {
            throw new IllegalArgumentException(context.getString(R.string.unknown_command));
        }
        return 1;
    }
}
