package com.anyway.windows.mock

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.os.Bundle
import android.provider.Settings
import android.view.Gravity
import android.view.View
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView

class MainActivity : Activity() {
    private lateinit var status: TextView
    private lateinit var googlePermission: Button

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val layout = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(48, 72, 48, 48)
            gravity = Gravity.CENTER_HORIZONTAL
        }
        layout.addView(TextView(this).apply {
            text = getString(R.string.app_name)
            textSize = 23f
        })
        layout.addView(TextView(this).apply {
            text = getString(R.string.guide_windows)
            textSize = 16f
            setPadding(0, 36, 0, 36)
        })
        status = TextView(this).apply { textSize = 16f }
        layout.addView(status)
        layout.addView(Button(this).apply {
            text = getString(R.string.developer_settings)
            setOnClickListener { startActivity(Intent(Settings.ACTION_APPLICATION_DEVELOPMENT_SETTINGS)) }
        })
        googlePermission = Button(this).apply {
            text = getString(R.string.allow_coarse)
            setOnClickListener { requestPermissions(arrayOf(Manifest.permission.ACCESS_COARSE_LOCATION), 1) }
        }
        layout.addView(googlePermission)
        layout.addView(Button(this).apply {
            text = getString(R.string.clear)
            setOnClickListener {
                try {
                    MockLocationService.clear(this@MainActivity)
                    status.text = getString(R.string.cleared)
                } catch (error: RuntimeException) {
                    status.text = error.message
                }
            }
        })
        setContentView(layout)
    }

    override fun onResume() {
        super.onResume()
        updateStatus()
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        updateStatus()
    }

    private fun updateStatus() {
        val allowed = MockLocationService.isSelected(this)
        status.text = if (allowed) getString(R.string.selected) else getString(R.string.not_selected)
        googlePermission.visibility =
            if (GoogleMockLocation.isAvailable(this) && !GoogleMockLocation.hasPermission(this)) View.VISIBLE else View.GONE
    }
}
