package dev.minimalistjournal.journal

import android.Manifest
import android.annotation.SuppressLint
import android.content.Intent
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import com.google.zxing.client.android.Intents
import com.journeyapps.barcodescanner.ScanIntentResult
import com.journeyapps.barcodescanner.ScanOptions
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream

/**
 * The few things the journal's phone app needs from Android, answered on one
 * channel (lib/platform/phone.dart is the other end): the app's private folder,
 * the camera for the pairing code, the system file picker for a pairing file,
 * and where the phone is. Everything else is Dart.
 */
class MainActivity : FlutterActivity() {
    private val locationManager by lazy { getSystemService(LOCATION_SERVICE) as LocationManager }

    /** The Dart call waiting for the scanner, the file picker, or the permission dialog. */
    private var waitingForScan: MethodChannel.Result? = null
    private var waitingForFile: MethodChannel.Result? = null
    private var waitingForPermission: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "journal/phone")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "storageFolder" -> result.success(filesDir.absolutePath)
                    "scanPairingCode" -> scanPairingCode(result)
                    "pickPairingFile" -> pickPairingFile(result)
                    "askForLocation" -> askForLocation(result)
                    "lastFix" -> result.success(lastFix(call.argument<Int>("ms")!!.toLong()))
                    "freshFix" -> freshFix(call.argument<Int>("ms")!!.toLong(), result)
                    else -> result.notImplemented()
                }
            }
    }

    // --- the pairing code ---

    /**
     * Opens zxing's scanner, which decodes on the phone itself: no Google Play
     * services and no network. It asks for the camera the first time; if that is
     * refused it closes at once, and Dart says why.
     */
    private fun scanPairingCode(result: MethodChannel.Result) {
        waitingForScan?.success(null) // an earlier scanner that never answered
        waitingForScan = result
        val options = ScanOptions()
            .setCaptureActivity(PairingScanActivity::class.java)
            .setDesiredBarcodeFormats(ScanOptions.QR_CODE)
            .setPrompt("Point the camera at the code in the journal's Settings")
            .setBeepEnabled(false)
            .setOrientationLocked(false)
            .addExtra(Intents.Scan.SHOW_MISSING_CAMERA_PERMISSION_DIALOG, false)
        startActivityForResult(options.createScanIntent(this), SCAN_CODE)
    }

    private fun answerScan(resultCode: Int, data: Intent?) {
        val result = waitingForScan ?: return
        waitingForScan = null
        if (data?.getBooleanExtra(Intents.Scan.MISSING_CAMERA_PERMISSION, false) == true) {
            result.error("camera-not-allowed", "The camera is not allowed.", null)
            return
        }
        if (resultCode != RESULT_OK || data == null) {
            result.success(null) // closed without a code
            return
        }
        result.success(ScanIntentResult.parseActivityResult(resultCode, data).contents)
    }

    // --- the pairing file ---

    private fun pickPairingFile(result: MethodChannel.Result) {
        waitingForFile?.success(null) // an earlier picker that never answered
        waitingForFile = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*" // the Downloads app often labels a .json file as plain bytes
        }
        startActivityForResult(intent, PICK_FILE)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        when (requestCode) {
            SCAN_CODE -> answerScan(resultCode, data)
            PICK_FILE -> answerFilePicker(resultCode, data)
        }
    }

    private fun answerFilePicker(resultCode: Int, data: Intent?) {
        val result = waitingForFile ?: return
        waitingForFile = null
        val uri = data?.data
        if (resultCode != RESULT_OK || uri == null) {
            result.success(null)
            return
        }
        val bytes = try {
            readSmallFile(uri)
        } catch (error: Exception) {
            null
        }
        if (bytes == null) {
            result.error("unreadable", "That file could not be read.", null)
        } else {
            result.success(bytes)
        }
    }

    /** The file's bytes, or null when it is far too big to be a pairing file. */
    private fun readSmallFile(uri: Uri): ByteArray? {
        val input = contentResolver.openInputStream(uri) ?: return null
        return input.use {
            val bytes = ByteArrayOutputStream()
            val buffer = ByteArray(8192)
            var count = it.read(buffer)
            while (count >= 0) {
                bytes.write(buffer, 0, count)
                if (bytes.size() > MAX_PAIRING_BYTES) return null
                count = it.read(buffer)
            }
            bytes.toByteArray()
        }
    }

    // --- where the phone is ---

    private fun locationAllowed(): Boolean =
        checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED ||
            checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED

    /** Answers whether the app may use location, asking the first time. */
    private fun askForLocation(result: MethodChannel.Result) {
        if (locationAllowed()) {
            result.success(true)
            return
        }
        waitingForPermission?.success(false)
        waitingForPermission = result
        requestPermissions(
            arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION),
            ASK_LOCATION,
        )
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != ASK_LOCATION) return
        waitingForPermission?.success(locationAllowed())
        waitingForPermission = null
    }

    /** The most accurate fix any provider remembers from the last [maxAgeMs]. */
    @SuppressLint("MissingPermission") // checked by locationAllowed
    private fun lastFix(maxAgeMs: Long): Map<String, Any?>? {
        if (!locationAllowed()) return null
        val now = SystemClock.elapsedRealtimeNanos()
        return locationManager.getProviders(true)
            .mapNotNull { locationManager.getLastKnownLocation(it) }
            .filter { (now - it.elapsedRealtimeNanos) / 1_000_000 <= maxAgeMs }
            .minByOrNull { accuracyOf(it) }
            ?.toMap()
    }

    private fun freshFix(limitMs: Long, result: MethodChannel.Result) {
        val providers = listOf(LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER)
            .filter { locationManager.isProviderEnabled(it) }
        if (!locationAllowed() || providers.isEmpty()) {
            result.success(null)
            return
        }
        FixRequest(result).start(providers, limitMs)
    }

    /**
     * Listens until a GPS fix is good enough or the time is up, then answers
     * with the most accurate fix heard (or null if none came).
     */
    private inner class FixRequest(private val result: MethodChannel.Result) : LocationListener {
        private val handler = Handler(Looper.getMainLooper())
        private var best: Location? = null
        private var answered = false

        @SuppressLint("MissingPermission") // checked before starting
        fun start(providers: List<String>, limitMs: Long) {
            for (provider in providers) {
                locationManager.requestLocationUpdates(provider, 1000L, 0f, this, Looper.getMainLooper())
            }
            handler.postDelayed({ answer() }, limitMs)
        }

        override fun onLocationChanged(fix: Location) {
            val current = best
            if (current == null || accuracyOf(fix) <= accuracyOf(current)) best = fix
            if (fix.provider == LocationManager.GPS_PROVIDER && accuracyOf(fix) <= GOOD_ENOUGH_M) answer()
        }

        private fun answer() {
            if (answered) return
            answered = true
            locationManager.removeUpdates(this)
            handler.removeCallbacksAndMessages(null)
            result.success(best?.toMap())
        }

        // Older Android versions call these, so they must exist.
        override fun onProviderEnabled(provider: String) {}

        override fun onProviderDisabled(provider: String) {}

        @Deprecated("Deprecated in Android")
        override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}
    }

    private fun accuracyOf(fix: Location): Float = if (fix.hasAccuracy()) fix.accuracy else Float.MAX_VALUE

    private fun Location.toMap(): Map<String, Any?> = mapOf(
        "lat" to latitude,
        "lon" to longitude,
        "accuracy" to if (hasAccuracy()) accuracy.toDouble() else null,
    )

    companion object {
        private const val PICK_FILE = 1
        private const val ASK_LOCATION = 2
        private const val SCAN_CODE = 3
        private const val MAX_PAIRING_BYTES = 64 * 1024

        /** A GPS fix this close needs no further waiting. */
        private const val GOOD_ENOUGH_M = 25f
    }
}
