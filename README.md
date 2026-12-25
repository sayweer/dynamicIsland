<p align="center"><img src="docs/hero.png" alt="Dynamic Island for Mac" width="720"></p>

# Dynamic Island for Mac

**MacBook çentiğini iPhone'daki Dynamic Island gibi yaşayan bir yere dönüştüren ücretsiz ve açık kaynak macOS uygulaması.**

Boşken çentiğin yanında uyuyan küçük bir karakter var. Müzik başlayınca dokunaçları ekolayzır olur, süre işlerken tek tek kısalır, dosya sürükleyince ona uzanır. Reklam yok, abonelik yok, hesap yok.

> A free, open-source Dynamic Island for the Mac notch: live music, timers and meetings, a file
> shelf with AirDrop, searchable clipboard history, notes and a camera mirror. MIT licensed.

## Neler yapar

**Kapalıyken** yalnız bir şey olduğunda büyür:

| | |
|---|---|
| Müzik | Apple Music, Spotify ve tarayıcıda çalan her şey. İzin istemez. Şarkı değişince adı çentiğin yanında birkaç saniye yazar. |
| Süre | Kalan süre çentikte işler; bitince küçük bir kart düşer: +5 dk, molaya geç, odağa başla. |
| Toplantı | 10 dakika kala haber verir, 1 dakika kala katılma kartı çıkarır (Meet, Zoom, Teams, Webex, FaceTime). |
| Şarj | Fiş takılınca ve pil %20, %10, %5'e inince. |

**Açıkken** beş sekme:

| | |
|---|---|
| Şimdi | Çalan parça, sıradaki etkinlik, işleyen süre, son kopyalanan ve uygulama kısayolları. |
| Raf | Dosya, görsel, bağlantı ya da metin bırakın; tek tek veya topluca geri sürükleyin, AirDrop'layın. Raf dosyanın kendisini gösterir, gizli bir kopyasını değil. |
| Pano | Arama, sabitleme, klavyeyle seçme, görsel önizleme. Birlikte kopyalanan dosyalar tek kayıttır. |
| Zaman | Odak turları, geri sayım, kronometre; yanında takvim, anımsatıcılar ve beklenen günler. |
| Notlar | Yazıp ↩. Yalnız bağlantı yapıştırırsanız yer imi olur. Yarım kalan yazı kaybolmaz. |

Ayrıca ayna (yalnız siz açınca çalışan kamera) ve isteğe bağlı modüller: mini tarayıcı, su takibi, sayaç, sistem monitörü.

Çentiği olmayan ekranlarda menü çubuğunun ortasında kısa bir ada çizilir.

## Kurulum

macOS 13 ve üzeri. Xcode gerekmez, Command Line Tools yeterli (`xcode-select --install`).

```bash
git clone https://github.com/sayweer/dynamicIsland.git
cd dynamicIsland
./build-app.sh --run
```

Betik `build/DynamicIsland.app` üretir ve başlatır; çalışan eski bir kopya varsa kapanır. Kalıcı kullanım ve oturum açılışında başlatma için uygulamayı `/Applications` klasörüne taşıyın.

Güncellemek için `git pull && ./build-app.sh --run`. Uygulama geçici (ad-hoc) imzalandığından macOS, verdiğiniz izinleri yeni derlemede yeniden sorabilir.

## Kullanım

| | |
|---|---|
| Aç | İmleci çentikte bekletin, tıklayın, iki parmakla aşağı kaydırın ya da <kbd>⌃⌥I</kbd> |
| Panoyu aç | <kbd>⌃⌥V</kbd>, sonra yazarak ara, oklarla gez, <kbd>↩</kbd> ile kopyala (<kbd>⇧↩</kbd> düz metin, <kbd>⌘P</kbd> sabitle) |
| Kapat | <kbd>esc</kbd>, dışarı tıklama ya da iki parmakla yukarı kaydırma |
| Açık tut | Sağ üstteki iğne |
| Dosya bırak | Çentiğe sürükleyin: solda raf, sağda AirDrop |
| Parça değiştir | Müzik çalarken kapalı adada yana kaydırın |

Kısayollar, boşken görünen içerik, vurgu rengi ve canlı etkinlikler Ayarlar'dan değişir. Tam ekran uygulamalarda ada kendini yalnız çentiğe indirir; isterseniz bütünüyle gizlenir.

## Gizlilik

- Hiçbir veri toplanmaz. Uygulama ağa yalnız mini tarayıcı açıksa ve uyumluluk modunda kapak resmi indirirken çıkar.
- Pano geçmişi `~/Library/Application Support/DynamicIsland` içinde, şifrelenmemiş bir dosyada durur. Parola yöneticilerinin gizli işaretlediği içerik alınmaz; süre sonu, duraklatma ve uygulama hariç tutma vardır. Modül kapalıyken pano hiç okunmaz.
- İzinler (takvim, anımsatıcı, kamera, bildirim) yalnız ilgili özelliği ilk kullandığınızda sorulur ve hepsi isteğe bağlıdır.

## Mimari

Swift, SwiftUI ve AppKit; harici bağımlılık yok.

```
Sources/
├── DynamicIsland/
│   ├── Island/      Hâl makinesi, boyut hesabı, pencere, imleç niyeti, canlı etkinlik seçimi
│   ├── Brand/       Logonun vektör geometrisi ve canlı karakter
│   ├── Managers/    Müzik, zamanlayıcı, ajanda, pano, raf, notlar, güç
│   ├── Views/       Kapalı ada, kartlar, sekmeler, ayarlar
│   └── Support/     Tema, hareket, denetimler, kısayollar, tercihler
└── NowPlayingBridge/  Müzik bilgisini okuyan küçük kitaplık
Tests/               Arayüzden bağımsız mantığın testleri
```

Bilinmesi işe yarayan kararlar:

- Pencere her zaman en büyük hâlin boyutundadır; yalnız içindeki şekil değişir. Çizim, tıklama alanı ve imleç bölgesi aynı hesaptan (`IslandLayout`) okunur.
- Açma niyeti tek kaynaktan, genel `mouseMoved` olaylarından anlaşılır. SwiftUI `.onHover`, başka uygulama öndeyken bu panele olay teslim etmez.
- macOS 15.4'ten beri "şu an çalan" bilgisi sıradan uygulamalara boş döner. `NowPlayingBridge`, Apple imzalı `/usr/bin/perl` sürecine yüklenerek bu bilgiyi okur. Özel bir çatıya dayanır; çalışmazsa Ayarlar'daki uyumluluk modu AppleScript'e geçer.
- `@State` yerine `@ViewState` kullanılır: macOS 27 SDK'sında `State` bir makrodur ve eklentisi yalnız Xcode ile gelir.

```bash
./scripts/test.sh        # birim testleri
./scripts/make-icon.sh   # uygulama ikonunu logodan yeniden üretir
```

## Lisans

[MIT](LICENSE)
