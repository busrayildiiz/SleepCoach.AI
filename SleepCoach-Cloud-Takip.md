# SleepCoach.AI • Cloud çalışma listesi

Kontrol edilen main `0e3e891` · [GitHub](https://github.com/busrayildiiz/SleepCoach.AI) · 9 tamamlanan branch doğrulandı. Bu aşamalar henüz main'e alınmadı. “Tamamlandı” ilgili geliştirme kapsamını belirtir. Gerçek kullanıcı verilerinin buluta taşınması henüz açılmadı.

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

## Main'e geçiş için önerilen kontrol listesi

- [x] Dokuz branch'in son commit'lerini GitHub'da doğrula.
- [x] Sentetik iki cihaz testini tamamla. Son bildirilen sonuç iki cihazda sürüm 12, 60 dk ve boş kuyruk.
- [ ] A grubundaki ef53b76 commit'inden gerekli geçiş kontrollerini seç. Eski aile demosunu ve alternatif SQL prototipini Supabase ile karıştırma. Main'deki [#64](https://github.com/busrayildiiz/SleepCoach.AI/pull/64) CI ayarlarını koru.
- [ ] Kullanıcı istediğinde güncel main tabanlı tek entegrasyon branch'inde A'dan seçilen değişiklikleri, B'yi ve C'nin son halini hazırla. A ve C'de ortak değişen project.pbxproj, SecureDataStore.swift ve SettingView.swift dosyalarını incele.
- [ ] Yerel testleri ve birleşik farkı kontrol et. Geliştirme veritabanında zaten uygulanan SQL dosyalarını yeniden çalıştırma.
- [ ] PR, CI ve merge zamanlamasını kullanıcı yönetir. Main'e alınan kapsamı sonradan doğrula.
- [ ] Sıradaki geliştirme önerisi olan supabase-profile-management üzerinde çalışılıyor. Uygulamada profil seçimi, ebeveyn daveti, kabul, erişim kaldırma ve profil izolasyonu planlanıyor.
