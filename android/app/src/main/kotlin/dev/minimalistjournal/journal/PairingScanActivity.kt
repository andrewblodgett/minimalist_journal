package dev.minimalistjournal.journal

import android.os.Bundle
import com.google.zxing.client.android.R
import com.journeyapps.barcodescanner.CaptureActivity
import com.journeyapps.barcodescanner.DecoratedBarcodeView

/**
 * zxing's scanner, with the camera kept in focus.
 *
 * On its own the scanner asks for one focus sweep every two seconds. On the
 * Light Phone 3 the picture stayed too blurred to read a code of any size, so
 * this asks for continuous focus, as camera apps do. A camera without it gets
 * the sweeps as before.
 */
class PairingScanActivity : CaptureActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // The camera opens in onResume, so it starts with this setting.
        val scanner = findViewById<DecoratedBarcodeView>(R.id.zxing_barcode_scanner)
        scanner.cameraSettings.isContinuousFocusEnabled = true
    }
}
