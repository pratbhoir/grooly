package app.grooly.mobile

import android.app.Activity
import android.content.Intent
import android.os.Bundle

/**
 * Takes a link from another app's Share button and opens Grooly with it. It is a separate,
 * invisible screen so that Grooly comes forward in its own window and does not start a
 * second time inside the other app.
 */
class ShareActivity : Activity() {
    companion object {
        /** Waits here until the app asks for it. */
        var text: String? = null
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (intent?.action == Intent.ACTION_SEND) {
            text = intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()?.take(20_000)
            packageManager.getLaunchIntentForPackage(packageName)?.let(::startActivity)
        }
        finish()
    }
}
