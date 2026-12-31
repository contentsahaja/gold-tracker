# Gold tracker (XAUUSD)

MT4 (EA) → GitHub (branch `data`) → page tracker (GitHub Pages)

| Fail | Fungsi |
|---|---|
| `index.html` | Page tracker |
| `GoldTrackerEA.mq4` | Robot MT4: signal, auto trading, hantar data |

## 1. GitHub

1. Cipta repo **public**, contohnya `gold-tracker`. Sesiapa boleh lihat signal, entry, SL dan TP. Nombor akaun, baki dan lot tidak dihantar.
2. Muat naik `index.html`, `GoldTrackerEA.mq4` dan `README.md` ke branch `main`.
3. **Settings > Pages**: pilih *Deploy from a branch*, `main`, `/ (root)`.
4. Page anda: `https://NAMA-ANDA.github.io/gold-tracker/`

## 2. Token

1. GitHub: **Settings > Developer settings > Personal access tokens > Fine-grained tokens**.
2. *Repository access*: pilih repo ini **sahaja**.
3. *Permissions*: **Contents = Read and write**. Biarkan yang lain.
4. Token hanya dimasukkan dalam setting EA. Jangan letak dalam repo, page, chat atau fail `.set` yang dikongsi.

## 3. MT4

1. **File > Open Data Folder > MQL4 > Experts**: letak `GoldTrackerEA.mq4`.
2. Buka fail itu dalam MetaEditor dan tekan **F7**. Pastikan 0 errors.
3. **Tools > Options > Expert Advisors**: tandakan *Allow WebRequest for listed URL* dan tambah `https://api.github.com`.
4. Buka chart gold D1, H4, H1, M30, M15 dan M5 sekali supaya sejarah harga dimuat turun.
5. Pasang EA pada **satu** chart gold. Isi `GitHubRepo` (`nama-anda/gold-tracker`) dan `GitHubToken`.
6. Panel atas chart patut menunjukkan `GITHUB OK`. Page akan ikut dalam beberapa minit.

## Panel atas chart

- Klik tajuk panel untuk kecilkan atau besarkan.
- Klik baris timeframe untuk tunjuk garisan: emas = entry, merah = SL, hijau = TP. Klik sekali lagi untuk kembali automatik.
- Baris hijau atau merah = setup lulus penapis. Baris kelabu = tidak lulus atau tiada setup.
- `PopupAlert = true`: popup dan bunyi bila ada setup baru.
- `PhoneAlert = true`: amaran ke aplikasi MT4 telefon. Isi MetaQuotes ID dahulu di **Tools > Options > Notifications**.

## 4. Auto trading (demo dahulu)

Bot tidak akan trade sehingga semua ini diisi:

| Setting | Maksud |
|---|---|
| `AutoTrade` | `true` untuk hidupkan |
| `RiskPercent` | Risiko setiap trade, % baki. Melebihi 5 akan dikunci |
| `MaxPositions` | Jumlah order serentak, termasuk limit order |
| `MaxDailyLossPct` | Had rugi harian. Bila dicapai, tiada order baru sampai esok (masa broker) |
| `MaxLot` | Lot paling besar |

Tekan juga butang **AutoTrading** di MT4. Akaun real kekal dikunci selagi `AllowRealAccount = false`.

Perkara yang perlu tahu:

- Had rugi harian menghentikan order baru dan memadam limit order. Posisi yang sudah terbuka kekal dengan SL/TP.
- Had itu dikira dari ekuiti seluruh akaun, jadi trade manual, deposit dan pengeluaran turut memberi kesan.
- Setup dalam beberapa timeframe boleh searah serentak. Jumlah risiko boleh mencapai `RiskPercent x MaxPositions`.
- Gap harga dan slippage boleh menyebabkan rugi melebihi SL.
- Jika lot minimum broker melebihi risiko anda, setup itu dilangkau.
- MT4 perlu sentiasa hidup, di PC atau VPS.
- `MaxSpread` ialah dalam harga. `0.60` bermaksud beza bid dan ask $0.60.

## 5. Uji strategi

Guna **Strategy Tester** MT4 dengan model *Every tick*, kemudian akaun demo. Strategi ini belum dibuktikan untung.

## Masalah biasa

| Mesej | Penyelesaian |
|---|---|
| `Gagal (ref ...)` | Pastikan guna EA versi 1.10 atau lebih baru, kemudian semak tab *Experts* |
| `Gagal (tree 401)` | Token salah atau tamat tempoh |
| `Gagal (tree 403)` atau `404` | Token tiada akses Contents, atau nama repo salah |
| `Gagal (tree 409)` | Repo masih kosong, muat naik `index.html` dahulu |
| `Gagal (tree -1)` | URL belum dibenarkan dalam Options |
| Page tunjuk `DATA LAMA` | MT4 atau internet terputus lebih 15 minit |
| Sejarah trade tidak lengkap | Tab *Account History*, klik kanan, *All History* |
