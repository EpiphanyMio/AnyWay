package com.anyway.mac.mock;

import android.app.AppOpsManager;
import android.content.Context;
import android.location.Criteria;
import android.location.Location;
import android.location.LocationManager;
import android.os.Process;
import android.os.SystemClock;

final class MockLocation {
    private static final String[] PROVIDERS = {
            LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER, LocationManager.FUSED_PROVIDER
    };

    private MockLocation() {}

    static boolean isSelected(Context context) {
        AppOpsManager appOps = (AppOpsManager) context.getSystemService(Context.APP_OPS_SERVICE);
        return appOps != null && appOps.checkOpNoThrow(AppOpsManager.OPSTR_MOCK_LOCATION,
                Process.myUid(), context.getPackageName()) == AppOpsManager.MODE_ALLOWED;
    }

    static void validate(Context context, double latitude, double longitude) {
        if (!Double.isFinite(latitude) || !Double.isFinite(longitude)
                || latitude < -90 || latitude > 90 || longitude < -180 || longitude > 180) {
            throw new IllegalArgumentException(context.getString(R.string.bad_pair));
        }
        if (!isSelected(context)) {
            throw new SecurityException(context.getString(R.string.mac_select_mock));
        }
    }

    static void set(Context context, double latitude, double longitude) {
        validate(context, latitude, longitude);
        LocationManager manager = locationManager(context);
        for (String provider : PROVIDERS) {
            Location location = new Location(provider);
            location.setLatitude(latitude);
            location.setLongitude(longitude);
            location.setAccuracy(3f);
            location.setTime(System.currentTimeMillis());
            location.setElapsedRealtimeNanos(SystemClock.elapsedRealtimeNanos());
            try {
                manager.setTestProviderLocation(provider, location);
            } catch (IllegalArgumentException missingProvider) {
                manager.addTestProvider(provider, false, false, false, false,
                        true, true, true, Criteria.POWER_LOW, Criteria.ACCURACY_FINE);
                manager.setTestProviderEnabled(provider, true);
                manager.setTestProviderLocation(provider, location);
            }
        }
    }

    static void clear(Context context) {
        LocationManager manager = locationManager(context);
        for (String provider : PROVIDERS) {
            try {
                manager.removeTestProvider(provider);
            } catch (IllegalArgumentException ignored) {
                // This system does not have a test provider with this name.
            }
        }
    }

    private static LocationManager locationManager(Context context) {
        LocationManager manager = (LocationManager) context.getSystemService(Context.LOCATION_SERVICE);
        if (manager == null) throw new IllegalStateException(context.getString(R.string.no_location));
        return manager;
    }
}
