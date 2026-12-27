package com.example.trip_planner

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationManager
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val channelName = "com.example.trip/location"
    private val reqCodeLocation = 4102
    private var pendingPermissionResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "checkPermission" -> result.success(currentPermissionStatus())
                    "requestPermission" -> {
                        if (hasLocationPermission()) {
                            result.success("granted")
                        } else {
                            pendingPermissionResult = result
                            ActivityCompat.requestPermissions(
                                this,
                                arrayOf(
                                    Manifest.permission.ACCESS_FINE_LOCATION,
                                    Manifest.permission.ACCESS_COARSE_LOCATION
                                ),
                                reqCodeLocation
                            )
                        }
                    }
                    "getCurrentPosition" -> result.success(readBestLastLocation())
                    else -> result.notImplemented()
                }
            }
    }

    private fun hasLocationPermission(): Boolean {
        val fine = ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION)
        val coarse = ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_COARSE_LOCATION)
        return fine == PackageManager.PERMISSION_GRANTED || coarse == PackageManager.PERMISSION_GRANTED
    }

    private fun currentPermissionStatus(): String {
        return if (hasLocationPermission()) "granted" else "notDetermined"
    }

    @SuppressLint("MissingPermission")
    private fun readBestLastLocation(): Map<String, Any>? {
        if (!hasLocationPermission()) return null
        val lm = getSystemService(Context.LOCATION_SERVICE) as? LocationManager ?: return null
        val providers = listOf(
            LocationManager.GPS_PROVIDER,
            LocationManager.NETWORK_PROVIDER,
            LocationManager.PASSIVE_PROVIDER
        )
        var best: Location? = null
        for (p in providers) {
            try {
                val loc = lm.getLastKnownLocation(p) ?: continue
                if (best == null || loc.time > best.time) {
                    best = loc
                }
            } catch (_: SecurityException) {
            }
        }
        return best?.let {
            mapOf(
                "latitude" to it.latitude,
                "longitude" to it.longitude,
                "accuracy" to it.accuracy.toDouble(),
                "timestampMs" to it.time
            )
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == reqCodeLocation) {
            val cb = pendingPermissionResult
            pendingPermissionResult = null
            val granted = grantResults.any { it == PackageManager.PERMISSION_GRANTED }
            cb?.success(if (granted) "granted" else "denied")
        }
    }
}
