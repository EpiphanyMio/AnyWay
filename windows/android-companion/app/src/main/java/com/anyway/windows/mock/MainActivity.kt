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
            text = "AnyWay Android 配套应用"
            textSize = 23f
        })
        layout.addView(TextView(this).apply {
            text = "在开发者选项中选择本应用作为模拟位置信息应用；开启 USB 调试并允许电脑连接。然后在 Windows 程序中刷新设备。"
            textSize = 16f
            setPadding(0, 36, 0, 36)
        })
        status = TextView(this).apply { textSize = 16f }
        layout.addView(status)
        layout.addView(Button(this).apply {
            text = "打开开发者选项"
            setOnClickListener { startActivity(Intent(Settings.ACTION_APPLICATION_DEVELOPMENT_SETTINGS)) }
        })
        googlePermission = Button(this).apply {
            text = "授权大致位置以支持 Google 地图"
            setOnClickListener { requestPermissions(arrayOf(Manifest.permission.ACCESS_COARSE_LOCATION), 1) }
        }
        layout.addView(googlePermission)
        layout.addView(Button(this).apply {
            text = "清除模拟定位"
            setOnClickListener {
                try {
                    MockLocationService.clear(this@MainActivity)
                    status.text = "模拟定位已清除"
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
        status.text = if (allowed) "已选为模拟定位应用" else "尚未选为模拟定位应用"
        googlePermission.visibility =
            if (GoogleMockLocation.isAvailable(this) && !GoogleMockLocation.hasPermission(this)) View.VISIBLE else View.GONE
    }
}
