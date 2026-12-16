package com.example.flutter_adblock_vpn

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.GestureDescription
import android.content.Intent
import android.graphics.Path
import android.graphics.Rect
import android.os.Build
import android.os.SystemClock
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import java.util.concurrent.atomic.AtomicInteger

/**
 * Menekan tombol skip / close iklan secepat tombolnya muncul.
 *
 * Dua tingkat aturan supaya tidak salah klik:
 *  1. STRONG  – kata/ID yang jelas milik iklan ("Skip ads", "Lewati iklan", id *skip_ad*) → di aplikasi mana pun.
 *  2. GENERIC – kata umum ("Close", "Tutup", "✕", "Skip") → HANYA saat layar aktif adalah Activity milik SDK iklan.
 */
class AutoSkipService : AccessibilityService() {

    companion object {
        @Volatile var connected = false
        val skipped = AtomicInteger(0)

        private val STRONG_TEXT = listOf(
            "skip ad", "skip ads", "skip all ads", "skip video",
            "lewati iklan", "lewati semua iklan", "lewati video",
            "close ad", "tutup iklan"
        )
        private val STRONG_ID = listOf(
            "skip_ad", "ad_skip", "skip_button", "close_ad", "ad_close", "btn_close_ad", "skipad"
        )
        private val GENERIC_TEXT = setOf(
            "close", "tutup", "x", "×", "✕", "✖", "skip", "lewati", "dismiss",
            "no thanks", "tidak, terima kasih", "close video"
        )
        // Nama Activity/class dari SDK iklan populer
        private val AD_CLASSES = listOf(
            "com.google.android.gms.ads", "AdActivity", "com.unity3d.ads", "com.unity3d.services.ads",
            "com.applovin", "com.facebook.ads", "com.vungle", "com.ironsource", "com.mbridge",
            "com.bytedance.sdk.openadsdk", "com.inmobi", "com.chartboost", "com.adcolony",
            "com.startapp", "com.mopub", "com.fyber", "com.tapjoy", "com.pangle",
            "InterstitialActivity", "RewardedVideoActivity", "FullScreenAd"
        )
        private val IGNORED_PACKAGES = setOf(
            "com.android.systemui", "com.android.settings",
            "com.google.android.permissioncontroller", "com.android.permissioncontroller",
            "com.google.android.packageinstaller", "com.android.packageinstaller"
        )
    }

    @Volatile private var inAdWindow = false
    private var lastClick = 0L

    override fun onServiceConnected() {
        super.onServiceConnected()
        connected = true
    }

    override fun onUnbind(intent: Intent?): Boolean {
        connected = false
        return super.onUnbind(intent)
    }

    override fun onDestroy() {
        connected = false
        super.onDestroy()
    }

    override fun onInterrupt() {}

    override fun onAccessibilityEvent(e: AccessibilityEvent) {
        val pkg = e.packageName?.toString() ?: return
        if (pkg == packageName || pkg in IGNORED_PACKAGES) return

        if (e.eventType == AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED) {
            val cls = e.className?.toString() ?: ""
            inAdWindow = AD_CLASSES.any { cls.contains(it) }
        }

        val now = SystemClock.uptimeMillis()
        if (now - lastClick < 800) return       // cegah klik beruntun / loop

        val root = rootInActiveWindow ?: return
        val target = find(root, 0, intArrayOf(500)) ?: return
        if (click(target)) {
            lastClick = now
            skipped.incrementAndGet()
        }
    }

    private fun find(n: AccessibilityNodeInfo?, depth: Int, budget: IntArray): AccessibilityNodeInfo? {
        if (n == null || depth > 30 || budget[0]-- <= 0) return null
        if (n.isVisibleToUser && matches(n)) return n
        for (i in 0 until n.childCount) {
            val r = find(n.getChild(i), depth + 1, budget)
            if (r != null) return r
        }
        return null
    }

    private fun matches(n: AccessibilityNodeInfo): Boolean {
        val id = n.viewIdResourceName?.lowercase() ?: ""
        val text = (n.text?.toString() ?: "").trim().lowercase()
        val desc = (n.contentDescription?.toString() ?: "").trim().lowercase()

        if (id.isNotEmpty() && STRONG_ID.any { id.contains(it) }) return true
        if (text.length <= 30 && STRONG_TEXT.any { text.contains(it) }) return true
        if (desc.length <= 30 && STRONG_TEXT.any { desc.contains(it) }) return true
        if (inAdWindow && (text in GENERIC_TEXT || desc in GENERIC_TEXT)) return true
        return false
    }

    private fun click(n: AccessibilityNodeInfo): Boolean {
        // 1) klik node / parent terdekat yang clickable
        var cur: AccessibilityNodeInfo? = n
        var i = 0
        while (cur != null && i < 4) {
            if (cur.isClickable && cur.performAction(AccessibilityNodeInfo.ACTION_CLICK)) return true
            cur = cur.parent
            i++
        }
        // 2) fallback: tap koordinat tengah tombol
        if (Build.VERSION.SDK_INT >= 24) {
            val r = Rect()
            n.getBoundsInScreen(r)
            if (r.width() > 0 && r.height() > 0) {
                val path = Path().apply { moveTo(r.exactCenterX(), r.exactCenterY()) }
                val g = GestureDescription.Builder()
                    .addStroke(GestureDescription.StrokeDescription(path, 0, 50))
                    .build()
                return dispatchGesture(g, null, null)
            }
        }
        return false
    }
}
