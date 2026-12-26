# Bulut kayıtları için veri sözleşmesi taslağı v1

Bu taslak sağlayıcı seçiminden önce sentetik verilerle sınanacak. Yerel ön inceleme yalnızca sayım yapar. Ağ aktarımı için ayrı kullanıcı tercihi, doğrulanmış hesap ve aktif profil üyeliği gerekir.

## Taşınabilir alanlar

| Kayıt | Alanlar | Kural |
|---|---|---|
| Profil | profileID | babyProfileID_v1 değerini koru. UUID ile mevcut profile erişim verme. Profil ayrıntıları ayrı karara kadar cihazda kalır. |
| Uyku ve ara | id, date, duration, kind, parentNapID, isOngoing, createdAt, endDate | Süre dakika cinsinden. Devam eden kayda bitiş ekleme. Ara aynı profildeki bir uykuya bağlanır. |
| Sabah uyanışı | id, day, wakeTime | İki zamanı ayrı sakla. Yeni cihazın saat dilimine göre day alanını yeniden yazma. |
| Kaynak | kayıt türü, kayıt kimliği, doğrulanmış kaynak etiketi, yerel revizyon | İçerikle eşleşmeyen veya eksik kaynağı doğrulanmış sayma. Yerel revizyonu sunucu sırası olarak kullanma. |
| Gece ve uyanış ilişkisi | nightID, wakeID, nightRevision, wakeRevision | İki uç aynı profile ait ve revizyonları uyumlu olmalı. Takvim bilgisi varsa kayıpsız geri dönüşü doğrula. |

UUID değerleri standart tireli metin biçiminde taşınır. Zamanlar için öneri, Swift Date.timeIntervalSinceReferenceDate değerini kayıpsız geri okunabilen JSON sayısı olarak tutmak (2001-01-01 UTC başlangıçlı saniye). Sonlu olmayan değerler reddedilir. Eski kayıtta createdAt eksikse bunu ham veriden ayırt et. Çözücünün date varsayımını gerçek oluşturma anı olarak gönderme.

Ham kasa, ObservationProvenance içeriğinin tamamı, işlem yetkileri, günlük yanıtları, fotoğraflar, planlar ve AI metinleri kapsam dışı. Taşınamayan kaynak veya takvim verisini sessizce atma. Eşdeğer geri yükleme kanıtlanana kadar aktarımı durdur.

## İşlem ve geri yükleme

1. Hesap, profil ve kasa generation değerini işlem başlangıcında sabitle. Değiştiklerinde eski yanıtı uygulama. Kaynak kaydı ve bekleyen işlemi aynı yerel yazmada sakla.
2. Her işlem için schemaVersion, operationID, profileID, recordType, recordID, baseVersion ve işlem türünü taşı. Hesap kimliği doğrulanmış oturumdan alınır. Tekrar denemede aynı işlem kimliği ve aynı içerik kullanılır.
3. Sunucu üyeliği ve beklenen sürümü işlemin içinde kontrol eder. Aynı işlem iki kez uygulanmaz. Farklı içeriğe sahip tekrar reddedilir. Bağlı kayıtlar birlikte işlenir. Çatışmada iki sürüm korunur.
4. Silme işareti eski cihazdaki yazmayla kaldırılamaz. Değişiklik imleci geçersizse tam görüntü indir ve bekleyen işlemleri yeniden doğrula.
5. Geçici kasada kimlik kümeleri, zamanlar, kaynaklar ve ilişkileri karşılaştır. Kopuk ara, yinelenen kimlik, bekleyen gözlem veya veri kaybında geçişi durdur. Özgün kasayı koru.

İlk denemede iki ebeveyn, yetkisiz üçüncü hesap, iki çevrimdışı cihaz, kesilen aktarım, tekrar teslim, üyelik iptali ve silinmiş kaydı geri getirmeye çalışan eski cihaz kullanılacak.
