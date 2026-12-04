# CCTV380 Local

Client Flutter untuk akses langsung kamera IP V380 via jaringan lokal (LAN) maupun jaringan luar (Cloud Relay P2P) di TCP port `8800`, tanpa perlu login akun V380 Pro dan tanpa iklan.

Aplikasi ini otomatis memprioritaskan koneksi Direct LAN (`192.168.1.x:8800`) untuk latensi minimal saat di Wi-Fi rumah, dan melakukan fallback ke **V380 Cloud Relay** (`dispatch.av380.net:8001` / `dispa1.av380.net:8001`) saat berada di jaringan 4G/5G atau Wi-Fi lain. Stream biner terenkripsi dijembatani ke RTSP loopback server lokal (`127.0.0.1`) di dalam Dart `Isolate`, lalu diputar lewat `media_kit` (libmpv).

---

## Arsitektur & Pipeline Stream

```text
[Kamera V380 LAN]
   │  TCP :8800 (handshake, auth, media stream, PTZ/control)
   │  UDP :10008 / :10009 (NVDEVSEARCH^100 LAN discovery)
   ▼
[V380StreamIsolate] ── Isolate terpisah biar UI thread nggak jank
   ├── V380Client         : socket reader, auth ticket, frame assembly
   ├── V380Crypto         : AES-128-ECB auth & dekripsi payload media
   ├── V380NalParser      : ekstraksi NAL unit H.264 / H.265 (VPS/SPS/PPS/IDR)
   ├── V380AudioCodec     : decode blok IMA-ADPCM 256-byte -> G.711 A-law (PCMA 8kHz)
   └── LocalRtspServer    : RTSP over TCP interleaved (RTP) di 127.0.0.1:<port>/live/<gen>
         │
         ▼
[CameraStreamController + media_kit (libmpv)]
   ├── LiveViewScreen     : stream penuh, audio, PTZ, kontrol lampu/gambar, snapshot PNG
   └── ThumbnailManager   : capture thumbnail beranda secara sekuensial & headless
```

### Catatan Teknis Implementasi

1. **Auth & Enkripsi (`V380Crypto`)**
   - Password di-pad 48 byte lalu dienkripsi dual-pass AES-128-ECB (`pointycastle`): static key `macrovideo+*#!^@` diikuti 16-byte random key.
   - Frame video/audio pada device dengan `deviceVersion > 30` didekripsi menggunakan media key turunan `authTicket`.
2. **Audio & Video Codec (`V380NalParser`, `V380AudioCodec`, `LocalRtspServer`)**
   - Mendukung stream H.264 dan H.265 (HEVC), termasuk menyisipkan `a=framesize:96 <w>-<h>` pada SDP.
   - Paket audio 16-bit dari kamera V380 dikemas dalam blok IMA-ADPCM 256-byte (505 sample/blok) dan dikonversi on-the-fly menjadi PCMA (`PT=8`, 8 kHz) agar bisa di-mux ke sesi RTSP/RTP standar.
   - Mode decode player memakai software decoding (`VideoControllerConfiguration(enableHardwareAcceleration: false)`) agar kompatibel dengan stream multi-resolusi (termasuk dual-lens vertikal `1920x2160`) tanpa terhambat error konfigurasi `MediaCodec` (`width=0, height=0`) di sebagian perangkat Android.
3. **Reconnect Pipeline**
   - Socket TCP yang putus langsung dihancurkan dengan `sock.destroy()` (non-blocking).
   - Tiap siklus reconnect memanggil `LocalRtspServer.resetForReconnect()` untuk memutus sesi RTSP lama, mereset cache VPS/SPS/PPS/keyframe, dan menaikkan counter generasi URL (`/live/<gen>`).
   - Operasi `player.stop()` / `player.open()` diserialisasi lewat queue (`_enqueuePlayerOp`), dibantu listener EOF/error dan render watchdog 10 detik.

---

## Alur Thumbnail Beranda

Beranda (`HomeScreen`) tidak menjalankan banyak live stream bersamaan untuk menghemat bandwidth LAN, CPU, dan baterai:

1. Saat app dibuka atau kembali dari background (`AppLifecycleState.resumed`), `ThumbnailManager` mengecek cache lokal di `app_flutter/thumbnails/thumb_<cameraId>.jpg` beserta timestamp-nya di `SharedPreferences`.
2. **Thumbnail ada & umur ≤ 1 jam**: langsung tampilkan gambar cache tanpa membuka koneksi ke kamera.
3. **Thumbnail tidak ada atau umur > 1 jam**:
   - Jika cache lama masih ada, tetap render gambar lama sambil menampilkan indikator `"Memperbarui..."`.
   - Antrean headless dijalankan **1 kamera per giliran** menggunakan profile SD (`640x360`, muted) tanpa memasang widget `Video` di UI.
   - Window stream dibuka sesuai pengaturan durasi capture per kamera (`CCTV_<N>_THUMBNAIL_SECONDS` di `.env` atau edit langsung dari UI, default `6` detik, rentang `1–60` detik) setelah frame ter-render, lalu frame JPEG disimpan secara atomik.
4. Saat keluar dari `LiveViewScreen`, aplikasi mengambil frame terbaru dari stream aktif untuk memperbarui thumbnail kamera tersebut.

---

## Fitur

- **Hybrid Auto-Route (`ConnectionMode`)**: Prioritas koneksi **LAN-First** dengan fallback otomatis ke **Cloud Relay** via `V380CloudDispatch` (`dispatch.av380.net:8001` / `dispa1.av380.net:8001`) — bisa juga dipaksa ke `LAN Saja` atau `Cloud Relay`.
- **LAN Auto-Discovery**: Broadcast UDP `NVDEVSEARCH^100` pada port `10008` / `10009` + fallback subnet broadcast untuk mendeteksi IP, MAC, dan Device ID kamera.
- **Manajemen Kamera**: Tambah, edit, hapus, konfigurasi kredensial, pilih kualitas default (HD/SD), atau pakai Custom RTSP URL jika kamera mengekspos RTSP native.
- **Kontrol Kamera (`V380Commands`)**:
  - Pan-Tilt (PTZ): atas, bawah, kiri, kanan, stop.
  - Lampu / IR: On, Off, Auto.
  - Mode Gambar: Color, B/W, Auto, Flip.
- **Live View**: Toggle HD/SD, Mute/Unmute audio, **bicara dua arah (intercom)** lewat mikrofon HP ke speaker CCTV (`cmd 377 -> 477`, audio 8 kHz IMA-ADPCM AES-128-ECB `cmd 180` + keep-alive `cmd 188`), reconnect manual, auto-reconnect saat app resume, dan simpan snapshot PNG ke direktori dokumen aplikasi (`snapshots/`).

---

## Struktur Kode (`lib/`)

```text
lib/
├── main.dart                               # Entry point & inisialisasi MediaKit
├── config/
│   └── env_config.dart                     # Loader preset kamera dari asset .env & dart-define
├── controllers/
│   ├── camera_list_controller.dart         # State daftar kamera & persistensi
│   ├── camera_stream_controller.dart       # Bridge UI <-> isolate & libmpv Player
│   ├── talkback_controller.dart            # Capture mikrofon 8 kHz PCM & sesi bicara
│   └── thumbnail_manager.dart              # Antrean capture thumbnail headless
├── models/
│   ├── camera_config.dart                  # Skema konfigurasi kamera
│   ├── discovered_device.dart              # Hasil scan UDP LAN discovery
│   ├── frame_data.dart                     # Model frame video/audio & tipe codec
│   └── stream_status.dart                  # State koneksi, resolusi, bitrate, error
├── protocol/
│   ├── byte_utils.dart                     # BufferedSocketReader & helper little-endian
│   ├── local_rtsp_server.dart              # RTSP/RTP TCP interleaved loopback server
│   ├── v380_audio_codec.dart               # Decoder IMA-ADPCM -> G.711 A-law (PCMA)
│   ├── v380_client.dart                    # Implementasi protokol TCP V380 (:8800, LAN & Relay)
│   ├── v380_cloud_dispatch.dart            # Query dispatch server relay (get_stream_server)
│   ├── v380_commands.dart                  # Payload biner PTZ, light, dan image mode
│   ├── v380_crypto.dart                    # AES-128-ECB password & media decryptor
│   ├── v380_discovery.dart                 # UDP LAN scanner (NVDEVSEARCH^100)
│   ├── v380_nal_parser.dart                # Parser NAL H.264 / H.265
│   ├── v380_stream_isolate.dart            # Worker isolate (TCP client + RTSP bridge)
│   └── v380_talk_client.dart               # Klien protokol talkback (cmd 377/180/188)
├── screens/
│   ├── camera_form_dialog.dart             # Form tambah/edit kamera
│   ├── discovery_sheet.dart                # Bottom sheet scan kamera di LAN
│   ├── home_screen.dart                    # Grid beranda & lifecycle observer
│   └── live_view_screen.dart               # Player live stream, PTZ, & kontrol
├── services/
│   ├── camera_storage_service.dart         # Simpan/muat JSON kamera via SharedPreferences
│   ├── snapshot_service.dart               # Export snapshot PNG ke storage lokal
│   └── thumbnail_service.dart              # Cache JPEG thumbnail & cek TTL 1 jam
└── widgets/
    ├── camera_tile_card.dart               # Kartu kamera di beranda
    └── ptz_control_pad.dart                # Kontrol directional pad PTZ
```

---

## Stack & Dependencies

- **Flutter / Dart SDK**: `^3.12.2`
- **Media Player**: `media_kit` (`^1.2.6`), `media_kit_video` (`^2.0.1`), `media_kit_libs_video` (`^1.0.7`)
- **Cryptography**: `pointycastle` (`^4.0.0`)
- **Microphone Stream**: `record` (`^7.2.0`)
- **Storage**: `shared_preferences` (`^2.5.6`), `path_provider` (`^2.1.6`)

### Permission Android & iOS

- Android (`AndroidManifest.xml`): `INTERNET`, `ACCESS_NETWORK_STATE`, `ACCESS_WIFI_STATE`, `CHANGE_WIFI_MULTICAST_STATE`, `RECORD_AUDIO`, `MODIFY_AUDIO_SETTINGS`, serta `android:usesCleartextTraffic="true"` (untuk stream lokal & loopback RTSP)
- iOS (`ios/Runner/Info.plist`): `NSLocalNetworkUsageDescription`, `NSMicrophoneUsageDescription`

---

## Setup, Environment, Test, & Build

Pastikan HP/emulator berada di subnet Wi-Fi yang sama dengan kamera V380.

```bash
# 1. Salin template env lalu isi IP/ID/password kamera (atau biarkan kosong)
cp .env.example .env

# 2. Clean, install dependencies, & jalankan langsung
flutter clean && flutter pub get && flutter run

# Static analysis & unit test
flutter analyze
flutter test

# Build APK debug
flutter build apk --debug
```

> **Catatan Build Windows**: `android/gradle.properties` menonaktifkan incremental Kotlin (`kotlin.incremental=false`), paralelisme Gradle (`org.gradle.parallel=false`), dan membatasi worker (`org.gradle.workers.max=2`) untuk mencegah konflik file lock serta masalah path cache lintas-drive di Windows.

---

## Konfigurasi Environment (`.env`)

- File `.env` sudah masuk `.gitignore` agar IP lokal, MAC, Device ID, dan password kamera tidak ikut ter-commit ke GitHub.
- Karena `.env` terdaftar di `assets:` pada `pubspec.yaml`, wajib salin [`.env.example`](.env.example) menjadi `.env` sebelum build/run (`cp .env.example .env`).
- `.env` otomatis diload saat startup oleh `EnvConfig.load()` (mendukung slot `CCTV_1_*` sampai `CCTV_4_*`), sehingga cukup `flutter clean && flutter pub get && flutter run` tanpa flag tambahan (`--dart-define-from-file` tetap opsional untuk override).
- Jika nilai di `.env` dibiarkan kosong, `EnvConfig.defaultCameras()` mengembalikan list kosong sehingga kamera bisa langsung ditambahkan dari UI lewat tombol **+** atau **Scan LAN**.
