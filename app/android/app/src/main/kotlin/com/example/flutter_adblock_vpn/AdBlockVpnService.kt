package com.example.flutter_adblock_vpn

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.VpnService
import android.os.Build
import android.os.ParcelFileDescriptor
import android.util.Log
import java.io.FileInputStream
import java.io.FileOutputStream
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger

/**
 * VPN lokal yang HANYA merutekan trafik DNS (10.0.0.1/32) ke aplikasi ini.
 * Query DNS untuk domain di blocklist dijawab NXDOMAIN, sisanya diteruskan ke upstream DNS.
 * Trafik lain (web, video, dll.) tidak lewat VPN, jadi kecepatan internet tidak terpengaruh.
 */
class AdBlockVpnService : VpnService() {

    companion object {
        @Volatile var running = false
        val blockedCount = AtomicInteger(0)
        val totalCount = AtomicInteger(0)

        private const val TAG = "AdBlockVpn"
        private const val CHANNEL_ID = "adblock_vpn"
        private const val VPN_ADDRESS = "10.0.0.2"
        private const val VPN_DNS = "10.0.0.1"
        private const val UPSTREAM_DNS = "1.1.1.1"
    }

    private var tun: ParcelFileDescriptor? = null
    private var worker: Thread? = null
    private var pool: ExecutorService? = null
    private var blocked: Set<String> = emptySet()

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        startVpn()
        return START_STICKY
    }

    private fun startVpn() {
        if (running) return
        startForegroundCompat()
        blocked = loadBlocklist()
        blockedCount.set(0)
        totalCount.set(0)
        Log.i(TAG, "Blocklist: ${blocked.size} domain")

        val tunnel = Builder()
            .setSession("AdBlock DNS")
            .addAddress(VPN_ADDRESS, 32)
            .addDnsServer(VPN_DNS)
            .addRoute(VPN_DNS, 32)          // hanya DNS yang masuk ke tunnel
            .setBlocking(true)
            .establish()

        if (tunnel == null) {
            stopSelf()
            return
        }
        tun = tunnel
        running = true
        pool = Executors.newFixedThreadPool(8)
        worker = Thread({ runLoop(tunnel) }, "adblock-loop").also { it.start() }
    }

    private fun runLoop(tunnel: ParcelFileDescriptor) {
        val input = FileInputStream(tunnel.fileDescriptor)
        val output = FileOutputStream(tunnel.fileDescriptor)
        val buf = ByteArray(32767)
        try {
            while (running) {
                val len = input.read(buf)
                if (len < 0) break
                if (len == 0) continue
                handlePacket(buf.copyOf(len), output)
            }
        } catch (e: Exception) {
            if (running) Log.e(TAG, "Loop error", e)
        }
    }

    private fun handlePacket(pkt: ByteArray, out: FileOutputStream) {
        if (pkt.size < 28) return
        if (((pkt[0].toInt() shr 4) and 0x0F) != 4) return        // IPv4 saja
        val ihl = (pkt[0].toInt() and 0x0F) * 4
        if ((pkt[9].toInt() and 0xFF) != 17) return                // UDP saja
        if (pkt.size < ihl + 8) return
        if (u16(pkt, ihl + 2) != 53) return                        // port tujuan 53

        val totalLen = minOf(u16(pkt, 2), pkt.size)
        val dnsStart = ihl + 8
        if (totalLen <= dnsStart + 12) return
        val dns = pkt.copyOfRange(dnsStart, totalLen)

        totalCount.incrementAndGet()
        val q = parseQuestion(dns)
        if (q != null && isBlocked(q.first)) {
            blockedCount.incrementAndGet()
            writeReply(out, pkt, ihl, buildBlockedResponse(dns, q.second))
            return
        }
        pool?.execute { forward(dns, pkt, ihl, out) }
    }

    private fun forward(dns: ByteArray, pkt: ByteArray, ihl: Int, out: FileOutputStream) {
        try {
            DatagramSocket().use { s ->
                protect(s)                       // supaya tidak masuk lagi ke VPN
                s.soTimeout = 4000
                val addr = InetAddress.getByName(UPSTREAM_DNS)
                s.send(DatagramPacket(dns, dns.size, addr, 53))
                val rb = ByteArray(4096)
                val rp = DatagramPacket(rb, rb.size)
                s.receive(rp)
                writeReply(out, pkt, ihl, rb.copyOf(rp.length))
            }
        } catch (e: Exception) {
            Log.w(TAG, "Forward gagal: ${e.message}")
        }
    }

    // ---------- DNS helpers ----------

    /** Mengembalikan (nama domain, offset akhir question section) */
    private fun parseQuestion(dns: ByteArray): Pair<String, Int>? {
        var pos = 12
        val sb = StringBuilder()
        while (pos < dns.size) {
            val l = dns[pos].toInt() and 0xFF
            if (l == 0) { pos++; break }
            if ((l and 0xC0) != 0) return null
            if (pos + 1 + l > dns.size) return null
            if (sb.isNotEmpty()) sb.append('.')
            sb.append(String(dns, pos + 1, l, Charsets.US_ASCII))
            pos += l + 1
        }
        if (pos + 4 > dns.size) return null
        return Pair(sb.toString().lowercase(), pos + 4)
    }

    private fun isBlocked(name: String): Boolean {
        var d = name
        while (true) {
            if (d in blocked) return true
            val i = d.indexOf('.')
            if (i < 0) return false
            d = d.substring(i + 1)
        }
    }

    /** Jawaban NXDOMAIN: hanya header + question. */
    private fun buildBlockedResponse(dns: ByteArray, qEnd: Int): ByteArray {
        val r = dns.copyOfRange(0, qEnd)
        val rd = r[2].toInt() and 0x01
        r[2] = (0x80 or rd).toByte()      // QR=1, copy RD
        r[3] = (0x80 or 0x03).toByte()    // RA=1, RCODE=3 (NXDOMAIN)
        for (i in 6..11) r[i] = 0         // AN/NS/AR count = 0
        return r
    }

    // ---------- IP/UDP helpers ----------

    private fun u16(b: ByteArray, o: Int): Int =
        ((b[o].toInt() and 0xFF) shl 8) or (b[o + 1].toInt() and 0xFF)

    private fun ipChecksum(b: ByteArray, len: Int): Int {
        var sum = 0
        var i = 0
        while (i < len) {
            sum += ((b[i].toInt() and 0xFF) shl 8) or (b[i + 1].toInt() and 0xFF)
            i += 2
        }
        while ((sum shr 16) != 0) sum = (sum and 0xFFFF) + (sum shr 16)
        return sum.inv() and 0xFFFF
    }

    /** Bungkus respon DNS jadi paket IPv4/UDP dan tulis ke tunnel. */
    private fun writeReply(out: FileOutputStream, req: ByteArray, ihl: Int, dnsResp: ByteArray) {
        val total = 20 + 8 + dnsResp.size
        val p = ByteArray(total)
        p[0] = 0x45
        p[2] = (total shr 8).toByte(); p[3] = total.toByte()
        p[4] = req[4]; p[5] = req[5]
        p[8] = 64                          // TTL
        p[9] = 17                          // UDP
        System.arraycopy(req, 16, p, 12, 4)   // src = dst asli (10.0.0.1)
        System.arraycopy(req, 12, p, 16, 4)   // dst = src asli
        val ck = ipChecksum(p, 20)
        p[10] = (ck shr 8).toByte(); p[11] = ck.toByte()

        System.arraycopy(req, ihl + 2, p, 20, 2)  // src port = dst port asli
        System.arraycopy(req, ihl, p, 22, 2)      // dst port = src port asli
        val ulen = 8 + dnsResp.size
        p[24] = (ulen shr 8).toByte(); p[25] = ulen.toByte()
        System.arraycopy(dnsResp, 0, p, 28, dnsResp.size)

        synchronized(out) { out.write(p) }
    }

    // ---------- Blocklist, notifikasi, lifecycle ----------

    private fun loadBlocklist(): Set<String> {
        val set = HashSet<String>()
        assets.open("blocklist.txt").bufferedReader().useLines { lines ->
            lines.forEach { raw ->
                val line = raw.substringBefore('#').trim().lowercase()
                if (line.isEmpty()) return@forEach
                val parts = line.split(Regex("\\s+"))
                val d = if (parts.size >= 2) parts[1] else parts[0]   // format hosts atau domain saja
                if (d != "localhost" && d.contains('.')) set.add(d)
            }
        }
        return set
    }

    private fun startForegroundCompat() {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= 26) {
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL_ID, "AdBlock DNS", NotificationManager.IMPORTANCE_LOW)
            )
        }
        val b = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, CHANNEL_ID)
                else Notification.Builder(this)
        val n = b.setContentTitle("AdBlock DNS aktif")
            .setContentText("Iklan & tracker diblokir di seluruh perangkat")
            .setSmallIcon(android.R.drawable.ic_lock_lock)
            .setOngoing(true)
            .build()
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(1, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SYSTEM_EXEMPTED)
        } else {
            startForeground(1, n)
        }
    }

    private fun stopVpn() {
        running = false
        try { tun?.close() } catch (_: Exception) {}
        tun = null
        pool?.shutdownNow()
        pool = null
        worker?.interrupt()
        worker = null
        @Suppress("DEPRECATION")
        stopForeground(true)
        stopSelf()
    }

    override fun onRevoke() {          // user mematikan VPN dari pengaturan sistem
        stopVpn()
        super.onRevoke()
    }

    override fun onDestroy() {
        stopVpn()
        super.onDestroy()
    }
}
