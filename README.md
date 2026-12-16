# AdBlock DNS (Flutter, Android)

Pemblokir iklan **seluruh HP** memakai VPN lokal yang menyaring DNS.
Hanya trafik DNS yang melewati tunnel, jadi kecepatan internet tidak turun.

## Cara pakai
```bash
./setup.sh              # membuat project Flutter + menyalin file overlay/
cd app
flutter run             # HP Android tersambung (USB debugging)
```
Atau manual: `flutter create --org com.example --project-name flutter_adblock_vpn --platforms=android app`,
lalu salin isi folder `overlay/` ke dalam `app/` (timpa file yang ada).

Saat pertama kali menyalakan, Android menampilkan dialog "Permintaan sambungan VPN" → pilih OK.

## Cara kerja
1. `VpnService` membuat tunnel dengan DNS palsu `10.0.0.1` dan hanya merutekan IP itu.
2. Semua query DNS dari semua aplikasi masuk ke `AdBlockVpnService.kt`.
3. Domain ada di `blocklist.txt` → dijawab NXDOMAIN. Selain itu diteruskan ke `1.1.1.1`.

## Struktur
- `overlay/android/.../AdBlockVpnService.kt` – inti: parser paket IP/UDP/DNS + filter
- `overlay/android/.../MainActivity.kt` – jembatan Flutter ↔ native (MethodChannel)
- `overlay/android/.../assets/blocklist.txt` – daftar domain yang diblokir
- `overlay/lib/` – UI Flutter (tombol, statistik)

## Memperbesar blocklist
Ganti isi `assets/blocklist.txt` dengan hosts file publik, mis. StevenBlack
(`https://raw.githubusercontent.com/StevenBlack/hosts/master/hosts`). Format hosts didukung langsung.
Ratusan ribu domain tetap ringan karena disimpan dalam HashSet.

## Batasan
- **Android saja.** iOS tidak bisa dengan cara ini.
- Matikan **DNS Pribadi** (Pengaturan > Jaringan > DNS Pribadi → Mati), dan matikan "Secure DNS/DoH"
  di Chrome/Firefox, kalau tidak DNS mereka tidak lewat filter.
- Hanya satu VPN aktif pada satu waktu di Android.
- Iklan yang dilayani dari domain yang sama dengan kontennya (mis. iklan di dalam video YouTube)
  tidak bisa diblokir lewat DNS.
- DNS lewat TCP/IPv6 belum ditangani (jarang dipakai; biasanya otomatis fallback ke UDP IPv4).
- Belum ada fitur auto-start saat boot dan whitelist per aplikasi.

## Auto-skip iklan (Accessibility Service)
`AutoSkipService.kt` menekan tombol "Skip Ads", "Lewati iklan", atau ikon ✕ begitu tombolnya muncul.
- Aktifkan: tekan **Aktifkan** di kartu "Auto-skip iklan" → Aksesibilitas → *AdBlock Auto Skip* → ON.
- Aturan STRONG (kata jelas iklan seperti "Skip ads") berlaku di semua aplikasi.
- Aturan GENERIC ("Close", "Tutup", ✕) hanya berlaku saat layar aktif adalah Activity milik SDK iklan
  (AdMob, Unity, AppLovin, dll.). Tambah/ubah daftar di `AD_CLASSES`, `STRONG_TEXT`, `GENERIC_TEXT`.
- Android 13+ (APK di-sideload): jika tombol ON abu-abu, buka Info Aplikasi → ⋮ → *Izinkan setelan terbatas*.
- Batasan: tidak bisa mempercepat hitungan mundur iklan, hanya menekan tombol saat sudah muncul.
  Iklan reward yang ditutup sebelum selesai biasanya tidak memberi hadiah.
