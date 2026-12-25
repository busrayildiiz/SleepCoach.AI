# SleepCoach.AI • Cloud çalışma listesi

Kontrol edilen main `0e3e891` · [GitHub](https://github.com/busrayildiiz/SleepCoach.AI) · 9 geliştirme aşaması tamamlandı. 10. branch için simülatör testi bekleniyor. Bu aşamalar henüz main'e alınmadı. “Tamamlandı” ilgili geliştirme kapsamını belirtir. Gerçek kullanıcı verilerinin buluta taşınması henüz açılmadı.

## Hangi branch neyi içeriyor?

| Grup | Branch | Son commit | Hazırlanan iş |
|---|---|---|---|
| A | cloud-profile-sync | 916a05f | Yerel geçiş ön incelemesi, aile erişim prototipi. [#60](https://github.com/busrayildiiz/SleepCoach.AI/pull/60) birleştirilmeden kapandı. |
| B | supabase-backend | 634358e | Supabase SQL, profil, davet, erişim, kayıt işlemleri ve silme |
| C | offline-first-sync | 959b79d | Şifreli çevrimdışı kuyruk, uyku ve uyanış kayıtları |
| C | ios-supabase | 7925370 | iOS bağlantısı ve test hesapları |
| C | supabase-session-management | b807889 | Keychain, kalıcı oturum ve yenileme |
| C | supabase-vault-sync | de7bf39 | Ayrı şifreli test kasasının Supabase bağlantısı |
| C | supabase-auto-sync | 68baaa4 | Bağlantı geri geldiğinde otomatik eşitleme |
| C | supabase-family-sync | 928b35a | Ön planda ikinci cihazdaki güncellemeleri alma |
| C | supabase-conflict-resolution | 3124578 | İki farklı süre arasında seçim ve yeniden doğrulama. Önceki altı C branch'ini içeriyor. |
| C | supabase-profile-management | 92052e9 | İkinci sentetik profil, aktif profil seçimi ve ebeveyn erişimi. Önceki yedi C branch’ini içeriyor. |

## Main'e geçiş için önerilen kontrol listesi

- [x] Dokuz branch'in son commit'lerini GitHub'da doğrula.
- [x] Sentetik iki cihaz testini tamamla. Son bildirilen sonuç iki cihazda sürüm 12, 60 dk ve boş kuyruk.
- [ ] A grubundaki ef53b76 commit'inden gerekli geçiş kontrollerini seç. Eski aile demosunu ve alternatif SQL prototipini Supabase ile karıştırma. Main'deki [#64](https://github.com/busrayildiiz/SleepCoach.AI/pull/64) CI ayarlarını koru.
- [ ] Kullanıcı istediğinde güncel main tabanlı tek entegrasyon branch'inde A'dan seçilen değişiklikleri, B'yi ve C'nin son halini hazırla. A ve C'de ortak değişen project.pbxproj, SecureDataStore.swift ve SettingView.swift dosyalarını incele.
- [ ] Yerel testleri ve birleşik farkı kontrol et. Geliştirme veritabanında zaten uygulanan SQL dosyalarını yeniden çalıştırma.
- [ ] PR, CI ve merge zamanlamasını kullanıcı yönetir. Main'e alınan kapsamı sonradan doğrula.
- [x] Profil yönetimi için 819 taşınabilir uygulama testi ve 23 OfflineSync testi geçti. SwiftUI sözdizimi kontrol edildi.
- [ ] Xcode ile iki simülatörde profil yönetimini doğrula. iOS derlemesi ve canlı Supabase çağrıları bu sürüm için henüz denenmedi.

## Profil yönetimi · Sıradaki test

Yalnızca geliştirme projesindeki sentetik hesaplarla çalışın. Mevcut Supabase fonksiyonları kullanılıyor. Yeni SQL gerekmiyor.

1. İki simülatörde Xcode üzerinden kalıcı anne ve baba oturumlarını açın. Settings → Test profilleri ve ebeveynler bölümüne girin.
2. Yalnızca anne cihazında ikinci test profilini oluşturun. İkinci profile dokunun. İlk profildeki 60 dakikalık kaydın ikinci kasada görünmediğini kontrol edin.
3. Baba cihazındaki hesap kimliğini kopyalayın. Anne cihazında ikinci profilin paylaşım alanına yapıştırıp davet edin. Bekleyen davetin iptalini ve yeniden gönderimini deneyin.
4. Baba cihazında listeyi yenileyin. Gönderen kimliğini doğrulayıp daveti kabul edin. İkinci profili seçin. Anne ikinci profile 30 dakika eklediğinde babanın aynı kaydı aldığını, ilk profilin değişmediğini doğrulayın.
5. Anne cihazında listeyi yenileyip ikinci profile verilen erişimi kaldırın. Baba cihazında otomatik eşitlemenin reddedildiğini ve yenilenen listede ikinci profilin kaybolduğunu kontrol edin.

Profil seçimi uygulama açıkken geçerlidir. Yeniden başlatmada ilk test profili açılır. Yalnızca seçili profil eşitlenir. Yetki kaldırıldığında sunucu erişimi kesilir, daha önce indirilen şifreli yerel dosyalar otomatik silinmez. Gerçek kullanıcılar için çevrimdışı erişim ve silme politikası ayrıca ele alınmalıdır.
