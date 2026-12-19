package com.anyway.mac.mock;

import android.Manifest;
import android.app.Activity;
import android.os.Bundle;
import android.view.View;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.TextView;

public final class MainActivity extends Activity {
    private TextView status;
    private Button googlePermission;

    @Override protected void onCreate(Bundle state) {
        super.onCreate(state);
        LinearLayout layout = new LinearLayout(this);
        layout.setOrientation(LinearLayout.VERTICAL);
        int padding = (int) (24 * getResources().getDisplayMetrics().density);
        layout.setPadding(padding, padding, padding, padding);
        status = new TextView(this);
        status.setTextSize(18);
        layout.addView(status);
        TextView instructions = new TextView(this);
        instructions.setText(getString(R.string.guide_mac));
        instructions.setPadding(0, padding, 0, padding);
        layout.addView(instructions);
        Button refresh = new Button(this);
        refresh.setText(getString(R.string.check_settings));
        refresh.setOnClickListener(view -> updateStatus());
        layout.addView(refresh);
        googlePermission = new Button(this);
        googlePermission.setText(getString(R.string.allow_coarse));
        googlePermission.setOnClickListener(view ->
                requestPermissions(new String[] { Manifest.permission.ACCESS_COARSE_LOCATION }, 1));
        layout.addView(googlePermission);
        Button clear = new Button(this);
        clear.setText(getString(R.string.clear));
        clear.setOnClickListener(view -> {
            try {
                MockLocationService.clear(this);
                status.setText(getString(R.string.cleared));
            } catch (Exception error) {
                status.setText(error.getMessage());
            }
        });
        layout.addView(clear);
        setContentView(layout);
    }

    @Override protected void onResume() {
        super.onResume();
        updateStatus();
    }

    private void updateStatus() {
        status.setText(MockLocation.isSelected(this) ? getString(R.string.selected) : getString(R.string.not_selected));
        googlePermission.setVisibility(GoogleMockLocation.isAvailable(this) && !GoogleMockLocation.hasPermission(this)
                ? View.VISIBLE : View.GONE);
    }

    @Override public void onRequestPermissionsResult(int requestCode, String[] permissions, int[] grantResults) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults);
        updateStatus();
    }
}
