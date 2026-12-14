package org.localsend.localsend_app

import android.app.Activity
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.widget.Toast

/**
 * Invisible zero-UI Activity registered for Android's native text-selection toolbar
 * (`ACTION_PROCESS_TEXT`, labeled "传到电脑").
 *
 * When the user selects text in WeChat, Chrome, QQ, or any Android app and taps "传到电脑":
 * 1. Copies the text to Android's local clipboard as well.
 * 2. Immediately forwards the text to the running Flutter engine via [MainActivity.dispatchQuickClipboardText]
 *    so it is silently pushed straight into the paired PC's clipboard over LAN (zero app switch!).
 * 3. Falls back to launching [MainActivity] only if the app process wasn't running yet.
 */
class ClipboardProcessTextActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        val selected = intent?.getCharSequenceExtra(Intent.EXTRA_PROCESS_TEXT)?.toString()?.trim()
        if (!selected.isNullOrEmpty()) {
            try {
                val cm = getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
                cm?.setPrimaryClip(ClipData.newPlainText("LocalSend", selected))
            } catch (_: Exception) {
                // Best-effort local copy
            }

            val delivered = MainActivity.dispatchQuickClipboardText(selected)
            if (delivered) {
                Toast.makeText(applicationContext, "已发送到电脑剪贴板", Toast.LENGTH_SHORT).show()
            } else {
                // App wasn't alive yet: wake MainActivity so it pushes the text right after init.
                val launchIntent = Intent(this, MainActivity::class.java).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                    putExtra(MainActivity.EXTRA_QUICK_CLIPBOARD_TEXT, selected)
                }
                startActivity(launchIntent)
            }
        }

        finish()
        @Suppress("DEPRECATION")
        overridePendingTransition(0, 0)
    }
}
