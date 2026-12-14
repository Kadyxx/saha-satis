# TestFlight ile kurulum (Mac gerekmez)

Uygulama GitHub Actions'ta derlenir, imzalanır ve App Store Connect'e yüklenir; telefona **TestFlight** uygulamasından kurulur.

## 1. Bir kerelik hazırlık

Aşağıdakiler bir kez yapılır (zaten yapıldıysa atla):

- Repo → **Settings → Secrets and variables → Actions** altında dört secret: `ASC_KEY_ID`, `ASC_ISSUER_ID`,
  `ASC_KEY_P8` (.p8 dosyasının **metin içeriği**, `-----BEGIN PRIVATE KEY-----` satırları dahil), `APPLE_TEAM_ID`.
  API anahtarının rolü **Admin** veya **App Manager** olmalı (App Store Connect → Users and Access → Integrations).
- Developer portalında `com.kadyxx.sahasatis` ve `com.kadyxx.sahasatis.widget` kayıtlı, ikisinde **App Groups** açık,
  grup `group.com.kadyxx.sahasatis`.
- App Store Connect'te **Saha Satış AB** adlı uygulama kaydı bu bundle ID ile var.

## 2. İş akışını tetikleme

1. GitHub'da repo → **Actions** → soldan **TestFlight** → **Run workflow** → dal olarak `main` → **Run workflow**.
2. İş ~15–25 dk sürer. Adımlar: XcodeGen → Release arşivi (otomatik imzalama) → arşiv doğrulaması → dışa aktarma ve yükleme.
3. Başarılıysa App Store Connect'e yüklenir; Apple'ın işlemesi (**Processing**) 5–30 dk daha sürer. Bitince e-posta gelir.
4. Hata olursa iş sayfasından **testflight-logs** artifact'ini indir (`archive.log`, `export.log`).

Numaralar: **sürüm** `project.yml` içindeki `MARKETING_VERSION` (şu an 0.1.0), **derleme** o koşunun `run_number` değeri.
Her koşu daha büyük bir derleme numarası üretir; Apple aynı sürümde aynı numarayı iki kez kabul etmez. Yeni bir sürüm
numarasına geçmek için yalnızca `MARKETING_VERSION` değiştirilir.

## 3. Kendini Internal Testing grubuna ekleme

1. [App Store Connect](https://appstoreconnect.apple.com) → **Apps → Saha Satış AB → TestFlight**.
2. Sol menüde **Internal Testing** yanındaki **+** → grup adı (ör. "Ben") → **Create**.
3. Grupta **Testers** bölümünde **+** → kendi Apple Hesabın (App Store Connect kullanıcısı olarak zaten listede olmalı) → seç → **Add**.
   Listede yoksa **Users and Access** → **+** ile kendini (veya başka bir kişiyi) kullanıcı olarak ekle.
4. Grupta **Builds** → **+** → yüklenen derlemeyi seç. (Grupta "Enable automatic distribution" açılırsa sonraki
   derlemeler kendiliğinden eklenir.)
5. İlk yüklemede **Export Compliance** sorusu çıkarsa: Info.plist'te `ITSAppUsesNonExemptEncryption = NO` olduğu için
   normalde sorulmaz; sorulursa "None of the algorithms mentioned above".

Internal testlerde Apple incelemesi gerekmez; en fazla 100 kişi, derleme 90 gün geçerli.

## 4. Telefona kurma

1. iPhone'da App Store'dan **TestFlight** uygulamasını indir; **App Store Connect'te kullandığın Apple Hesabı** ile giriş yap.
2. TestFlight'ta **Saha Satış AB** görünür (gruba eklendiğinde e-posta da gelir) → **Yükle / Install**.
3. Yeni derleme yüklendiğinde TestFlight bildirim gönderir → **Güncelle**. Derlemeler 90 gün sonra süresi dolar;
   o zamandan önce yenisini yükle.

## 5. Verini yedekten geri yükleme

Telefonda daha önce **ücretsiz hesapla (FreeDevice) kurulmuş** bir sürüm varsa veya uygulamayı silmen gerekiyorsa:

1. **Önce** eski kurulumda **Ayarlar → Yedekleme → Yedekle** → **Dosyalara Kaydet** (iCloud Drive gibi telefon dışında da
   erişilen bir yere). Dosya `SahaSatis-Yedek-YYYY-AA-GG-SSDD.json`; şifresizdir ve müşteri verisi içerir.
2. TestFlight sürümünü kur. Aynı bundle ID olduğu için kurulum eski uygulamanın üstüne gelebilir; veri yerinde kalırsa
   geri yüklemeye gerek yoktur. Kalmazsa (ya da uygulamayı sildiysen) devam et.
3. Yeni uygulamada **Ayarlar → Yedekleme → Yedekten geri yükle** → kaydettiğin JSON dosyasını seç → özet ekranını
   (müşteri ve ziyaret sayıları) kontrol edip onayla.
4. Geri yükleme **tümünü değiştirir** (birleştirme yok); dosya önce doğrulanır, hata olursa veriler değişmez.

> Uygulamayı yedek almadan silme: veri yalnızca telefondadır (iCloud yedeği henüz yok).

## 6. Sık karşılaşılan sorunlar

| Belirti | Neden / çözüm |
| --- | --- |
| İş "secret tanımlı değil" ile düşüyor | Dört secret'ın adı tam bu yazımla olmalı. |
| `Authentication failed` / 401 | Anahtar kimliği, issuer veya .p8 içeriği yanlış; anahtarın rolü yetersiz. |
| `No profiles for 'com.kadyxx.sahasatis'` | Bundle ID portalda kayıtlı mı, ekip kimliği doğru mu? |
| App Group ile ilgili profil hatası | İki kimlikte de App Groups açık ve `group.com.kadyxx.sahasatis` seçili olmalı. |
| `The bundle version must be higher` | Aynı sürüm ve numara zaten var; iş akışını yeniden çalıştır (numara artar). |
| Derleme TestFlight'ta görünmüyor | Processing bitmemiştir; e-postayı bekle. "Missing Compliance" ise Export Compliance sorusunu yanıtla. |

## 7. Sınırlar

- Yetkiler şimdilik FreeDevice ile aynı: **yalnızca App Groups**. iCloud/CloudKit ve Sign in with Apple yok (uygulamada
  da kullanılmıyor). Eklenirken portalda kimliklere yetki açılmalı ve `Config/SahaSatis.entitlements` kullanılmalı.
- FreeDevice yapılandırması (`docs/MAC_KURULUM.md`) yedek yol olarak değişmeden duruyor.
